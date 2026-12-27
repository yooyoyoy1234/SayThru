import AppKit
import ApplicationServices
import Carbon

// AppKit requests this flavor when the receiving app reads a Paste. Keep the
// temporary board alive through the read, even in editors with no accessible caret.
private final class PasteText: NSObject, NSPasteboardItemDataProvider {
    private let text: String
    private let lock = NSLock()
    private var supplied = false
    init(_ text: String) { self.text = text }
    var wasRead: Bool { lock.lock(); defer { lock.unlock() }; return supplied }
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .string, item.setString(text, forType: type) else { return }
        lock.lock(); supplied = true; lock.unlock()
    }
}

@MainActor
final class DraftDestination: NSObject {
    enum Receipt {
        case verified, pasted, typed
        case dispatched
    }
    enum DeliveryError: String, LocalizedError {
        case permissions, noEditor, selectedText, focusChanged, clipboardBusy, unconfirmed
        var errorDescription: String? {
            switch self {
            case .permissions: return "請喺系統設定授予裝置控制（輔助使用）權限。"
            case .noEditor: return "請將游標放入要輸入嘅文字框。"
            case .selectedText: return "文字仍在組字或已被選取。請先將游標放喺想插入嘅位置。"
            case .focusChanged: return "輸入位置已改變。你可以複製結果，再貼到想要嘅位置。"
            case .clipboardBusy: return "剪貼簿剛有改動，今次譯文已保留。"
            case .unconfirmed: return "已嘗試輸入，請先睇原本嘅草稿，再決定是否複製。"
            }
        }
    }
    private let application: NSRunningApplication
    private let appElement: AXUIElement
    private let window: AXUIElement?
    private let windowID: CGWindowID?
    private let documentID: Int?
    private var awaitingEditor = false
    private var bindEditor: Task<Void, Never>?
    private var editor: AXUIElement?
    private var caret: Int?
    private var fallbackFocus: AXUIElement?
    private var invalidated = false
    private var used = false
    private let board: NSPasteboard
    private let clipboardAtCapture: Int
    private var menuOnly = false
    private var retryIssued = false
    private var retryBoardCount: Int?
    private(set) var usedPasteCommand = false
    private var inputMonitor: Any?

    private init(application: NSRunningApplication, root: AXUIElement, window: AXUIElement?, windowID: CGWindowID?,
                 editor: AXUIElement?, caret: Int?, board: NSPasteboard) {
        self.board = board
        self.clipboardAtCapture = board.changeCount
        self.application = application
        self.appElement = root
        self.window = window
        self.windowID = windowID
        self.documentID = window.flatMap { Self.metadata($0, kAXDocumentAttribute) }
        self.editor = editor
        self.caret = caret
        self.fallbackFocus = editor == nil ? Self.element(root, kAXFocusedUIElementAttribute) : nil
        super.init()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activationChanged(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        watchInput()
    }

    private func watchInput() {
        guard inputMonitor == nil else { return }
        // Collapsed selections are not exposed by every web editor. A click or
        // another typed key still invalidates the destination. Read no key contents.
        inputMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.invalidated = true }
        }
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let inputMonitor { NSEvent.removeMonitor(inputMonitor) }
    }
    private func stopWatchingInput() {
        if let inputMonitor { NSEvent.removeMonitor(inputMonitor); self.inputMonitor = nil }
    }
    @objc private func activationChanged(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        if app.processIdentifier != application.processIdentifier,
           NSWorkspace.shared.frontmostApplication?.processIdentifier != application.processIdentifier { invalidated = true }
    }

    static func capture(expectedPID: pid_t, board: NSPasteboard = .general,
                        manualPaste: Bool = false) throws -> DraftDestination {
        guard AXIsProcessTrusted() else { throw DeliveryError.permissions }
        guard !IsSecureEventInputEnabled(), let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier == expectedPID,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier, !app.isTerminated,
              !["com.apple.loginwindow","com.apple.SecurityAgent","com.apple.ScreenSaver.Engine"].contains(id)
        else { throw DeliveryError.noEditor }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.25)
        let editor = try focusedEditor(root, preparing: app)
        let win = element(root,kAXFocusedWindowAttribute)
        let number = win == nil ? frontWindowID(app.processIdentifier) : nil
        guard win != nil || number != nil || editor != nil else { throw DeliveryError.noEditor }
        let target = DraftDestination(application:app,root:root,window:win,windowID:number,editor:editor,
                                      caret:editor.flatMap { selection($0)?.location }, board:board)
        #if SAYTHRU_LITE || SAYTHRU_COMBINED
        // A web host may need several run-loop turns to publish its AX tree.
        // Keep the original window and interruption monitor, never recapture
        // from whatever application happens to be active when speech ends.
        if editor == nil, (win != nil || number != nil), target.inputMonitor != nil, !target.hasTextAnchor,
           target.fallbackFocus == nil || target.fallbackFocus.map(isPlaceholder) == true {
            // A custom editor may expose only its container. A deliberate
            // retry may invoke the app's enabled Paste command, never send
            // keyboard events to an unidentified field.
            if manualPaste {
                target.menuOnly = true
                try target.verifyDestination()
                return target
            }
            target.awaitingEditor = true
            target.bindEditor = Task { [weak target] in
                guard let target else { return }
                do {try await target.resolveEditor()}
                catch DeliveryError.focusChanged { target.invalidated = true }
                catch {target.invalidated = true}
            }
            return target
        }
        #endif
        try target.verifyDestination()
        return target
    }

    // Some web hosts expose no editor until macOS requests an enhanced AX tree.
    // They can acknowledge the change asynchronously, even when the call times out.
    private static func requestEditorTree(_ root: AXUIElement) {
        guard bool(root,"AXEnhancedUserInterface") != nil else { return }
        _ = AXUIElementSetAttributeValue(root,"AXEnhancedUserInterface" as CFString,kCFBooleanTrue)
    }

    private static func isPlaceholder(_ element: AXUIElement) -> Bool {
        let role = attribute(element,kAXRoleAttribute) as? String ?? ""
        return [kAXGroupRole, kAXWindowRole, kAXScrollAreaRole, "AXUnknown", "AXWebArea"].contains(role) &&
            bool(element,"AXProtectedContent") != true && bool(element,"AXReadOnly") != true &&
            bool(element,"AXEnabled") != false && !hasMarkedText(element) && (selection(element)?.length ?? 0) == 0
    }

    static func focusedEditor(_ root: AXUIElement, preparing app: NSRunningApplication? = nil) throws -> AXUIElement? {
        var focus = element(root,kAXFocusedUIElementAttribute)
        if focus.map(isText) != true, let url = app?.bundleURL,
           FileManager.default.fileExists(atPath:url.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path),
           AXUIElementSetAttributeValue(root,"AXManualAccessibility" as CFString,kCFBooleanTrue) == .success {
            focus = element(root,kAXFocusedUIElementAttribute)
        }
        if app != nil, focus == nil || focus.map(isPlaceholder) == true {
            requestEditorTree(root)
            focus = element(root,kAXFocusedUIElementAttribute)
        }
        return try checkedEditor(focus)
    }

    private static func isText(_ e: AXUIElement) -> Bool {
        let role = attribute(e,kAXRoleAttribute) as? String ?? ""
        if [kAXTextAreaRole,kAXTextFieldRole,kAXComboBoxRole].contains(role) ||
           bool(e,"AXEditable") == true || bool(e,"AXDOMContentEditable") == true { return true }
        // Editors implemented as custom views can expose text editing
        // attributes without a native text role. A container alone is not enough.
        guard [kAXGroupRole,kAXScrollAreaRole,"AXUnknown"].contains(role),
              bool(e,kAXFocusedAttribute) == true, selection(e) != nil else { return false }
        var writable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(e,kAXSelectedTextAttribute as CFString,&writable) == .success && writable.boolValue
    }
    private static func checkedEditor(_ focused: AXUIElement?) throws -> AXUIElement? {
        var current = focused
        for _ in 0..<5 {
            guard let e = current else { break }
            let role = attribute(e,kAXRoleAttribute) as? String ?? ""
            let subrole = (attribute(e,kAXSubroleAttribute) as? String ?? "").lowercased()
            let type = (attribute(e,"AXDOMInputType") as? String ?? "").lowercased()
            guard !subrole.contains("secure"), !subrole.contains("password"), type != "password",
                  bool(e,"AXProtectedContent") != true, bool(e,kAXEnabledAttribute) != false
            else { throw DeliveryError.noEditor }
            if isText(e) {
                guard bool(e,"AXReadOnly") != true, bool(e,"AXEditable") != false else { throw DeliveryError.noEditor }
                guard !hasMarkedText(e), (selection(e)?.length ?? 0) == 0 else { throw DeliveryError.selectedText }
                return e
            }
            // WebKit can expose an unfocused toolbar button as the focused
            // element. Follow its parents only when the web area owns focus.
            if role == kAXButtonRole, bool(e, kAXFocusedAttribute) == false {
                var parent = element(e, kAXParentAttribute)
                for _ in 0..<6 {
                    guard let node = parent, bool(node, "AXProtectedContent") != true,
                          bool(node, kAXEnabledAttribute) != false, bool(node, "AXReadOnly") != true else { break }
                    let kind = attribute(node, kAXRoleAttribute) as? String
                    if kind == "AXWebArea", bool(node, kAXFocusedAttribute) == true {
                        guard !hasMarkedText(node), (selection(node)?.length ?? 0) == 0 else { throw DeliveryError.selectedText }
                        return nil
                    }
                    guard kind == kAXGroupRole || kind == kAXScrollAreaRole else { break }
                    parent = element(node, kAXParentAttribute)
                }
            }
            if [kAXButtonRole,kAXCheckBoxRole,kAXRadioButtonRole,kAXSliderRole,kAXPopUpButtonRole,
                kAXMenuRole,kAXMenuItemRole,"AXLink"].contains(role) { throw DeliveryError.noEditor }
            if role == kAXWindowRole || role == kAXApplicationRole { break }
            current = element(e,kAXParentAttribute)
        }
        // A canvas, web view or custom editor may only expose a container. A
        // targeted Paste uses its real keyboard responder without guessing a caret.
        return nil
    }
    static func frontWindowID(_ pid: pid_t) -> CGWindowID? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID)
                as? [[String:Any]] else { return nil }
        return list.first(where: { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid &&
                                   ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 })?[kCGWindowNumber as String]
                                   .flatMap { ($0 as? NSNumber)?.uint32Value }
    }
    // Non-native editors sometimes expose only their enclosing web view.
    // Do not type into an arbitrary window just because it is frontmost.
    var hasTextAnchor: Bool {
        editor != nil || Self.hasWebAnchor(fallbackFocus)
    }
    private static func hasWebAnchor(_ focus: AXUIElement?) -> Bool {
        var node = focus
        for _ in 0..<9 {
            guard let e = node, Self.bool(e,"AXProtectedContent") != true,
                  Self.bool(e,kAXEnabledAttribute) != false, Self.bool(e,"AXReadOnly") != true,
                  !Self.hasMarkedText(e), (Self.selection(e)?.length ?? 0) == 0 else { return false }
            let role = Self.attribute(e,kAXRoleAttribute) as? String
            if role == "AXWebArea" {
                return Self.bool(e,kAXFocusedAttribute) == true && !Self.hasMarkedText(e)
                    && (Self.selection(e)?.length ?? 0) == 0
            }
            if role == kAXWindowRole { break }
            node = Self.element(e,kAXParentAttribute)
        }
        return false
    }
    #if SAYTHRU_LITE || SAYTHRU_COMBINED
    private(set) var usedDirectInput = false
    #endif
    #if !SAYTHRU_LITE
    var speechWindow: SpeechWindow? {
        guard let number = windowID ?? Self.frontWindowID(application.processIdentifier) else { return nil }
        return SpeechWindow(process: application.processIdentifier, number: number, document: documentID,
                            title: window.flatMap { Self.metadata($0, kAXTitleAttribute) })
    }

    #endif

    private func sameWindow() -> Bool {
        guard !invalidated, !application.isTerminated,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == application.processIdentifier else { return false }
        if let window {
            guard let current = Self.element(appElement,kAXFocusedWindowAttribute), CFEqual(current,window) else { return false }
            if let documentID, Self.metadata(current,kAXDocumentAttribute) != documentID { return false }
        } else if let windowID, Self.frontWindowID(application.processIdentifier) != windowID { return false }
        return true
    }
    private func verifyDestination() throws {
        try Task.checkCancellation()
        guard !IsSecureEventInputEnabled(), sameWindow() else { throw DeliveryError.focusChanged }
        let focus = Self.element(appElement, kAXFocusedUIElementAttribute)
        let now = try Self.checkedEditor(focus)
        if menuOnly {
            guard inputMonitor != nil, now == nil, (fallbackFocus == nil) == (focus == nil),
                  focus == nil || focus.map(Self.isPlaceholder) == true else { throw DeliveryError.focusChanged }
        } else {
            guard hasTextAnchor, (editor == nil) == (now == nil) else { throw DeliveryError.focusChanged }
        }
        if let fallbackFocus {
            guard let focus, CFEqual(fallbackFocus, focus) else { throw DeliveryError.focusChanged }
        }
        if let editor, let now {
            guard CFEqual(editor,now) else { throw DeliveryError.focusChanged }
            if let caret, Self.selection(now)?.location != caret { throw DeliveryError.focusChanged }
        }
    }

    #if SAYTHRU_LITE || SAYTHRU_COMBINED
    // Resume watching after the initial input event has settled. A field
    // without a reported caret can move even within the same conversation.
    func armInPlaceRetry() -> Bool {
        guard used, !retryIssued, sameWindow(), !IsSecureEventInputEnabled() else { return false }
        watchInput()
        retryBoardCount = board.changeCount
        return inputMonitor != nil
    }

    // A panel button belongs to the gesture that produced it. Menu-based
    // “Paste last dictation” can still deliberately target a different editor.
    func retryInPlace() throws -> DraftDestination {
        guard !retryIssued, inputMonitor != nil, let retryBoardCount, sameWindow(),
              !IsSecureEventInputEnabled() else { throw DeliveryError.focusChanged }
        guard board.changeCount == retryBoardCount else { throw DeliveryError.clipboardBusy }
        let next = try Self.capture(expectedPID: application.processIdentifier, board: board, manualPaste: true)
        guard next.clipboardAtCapture == retryBoardCount else { throw DeliveryError.clipboardBusy }
        guard sameWindow(), !next.awaitingEditor,
              (editor == nil) == (next.editor == nil) else { throw DeliveryError.focusChanged }
        if let editor {
            guard let field = next.editor, CFEqual(editor,field),
                  caret == nil || caret == next.caret else { throw DeliveryError.focusChanged }
        } else {
            guard (fallbackFocus == nil) == (next.fallbackFocus == nil) else { throw DeliveryError.focusChanged }
            if let fallbackFocus {
                guard let focus = next.fallbackFocus, CFEqual(fallbackFocus,focus) else { throw DeliveryError.focusChanged }
            }
        }
        retryIssued = true
        stopWatchingInput()
        return next
    }
    #endif

    func deliverInPlace(_ text: String, preferDirect: Bool = false) async throws -> Receipt {
        #if SAYTHRU_LITE || SAYTHRU_COMBINED
        try await deliver(text, preferDirect:preferDirect, forcePaste:false, keepCopy:true)
        #else
        try await deliver(text, preferDirect:preferDirect, forcePaste:false, keepCopy:false)
        #endif
    }

    #if !SAYTHRU_LITE
    func deliverInPlace(_ text: String, keepCopy: Bool, preferDirect: Bool = false) async throws -> Receipt {
        try await deliver(text, preferDirect:preferDirect, forcePaste:false, keepCopy:keepCopy)
    }
    #endif
    func copyAndPaste(_ text: String) async throws -> Receipt {
        try await deliver(text, preferDirect: false, forcePaste: true, keepCopy:true)
    }

    private(set) var copiedDraft = false

    private func resolveEditor() async throws {
        guard awaitingEditor else { return }
        var delays = [0, 50, 100, 150, 250, 350, 400, 500, 500]
        #if SAYTHRU_COMBINED
        if application.bundleIdentifier == "com.tencent.xinWeChat", fallbackFocus != nil {
            delays = [0, 50, 100, 150]
        }
        #endif
        for delay in delays {
            if delay > 0 { try await Task.sleep(nanoseconds:UInt64(delay) * 1_000_000) }
            if try bindCurrentEditor() { return }
        }
        // A long recording can outlast the initial polling interval. Check
        // again on release before falling back to an explicit menu-only retry.
    }
    private func bindCurrentEditor() throws -> Bool {
        try Task.checkCancellation()
        guard sameWindow(), inputMonitor != nil, !IsSecureEventInputEnabled() else {
            throw DeliveryError.focusChanged
        }
        let focus = Self.element(appElement,kAXFocusedUIElementAttribute)
        #if SAYTHRU_COMBINED
        // An existing composer surface is not permission to bind a different
        // field if the original application moves focus without a key or click.
        if application.bundleIdentifier == "com.tencent.xinWeChat", let original = fallbackFocus {
            guard let focus, CFEqual(original, focus) else { throw DeliveryError.focusChanged }
        }
        #endif
        if let field = try Self.checkedEditor(focus) {
            editor = field
            caret = Self.selection(field)?.location
            fallbackFocus = nil
            awaitingEditor = false
            return true
        }
        if Self.hasWebAnchor(focus) {
            fallbackFocus = focus
            awaitingEditor = false
            return true
        }
        if let focus, !Self.isPlaceholder(focus) { throw DeliveryError.focusChanged }
        return false
    }

    @discardableResult
    static func copyDraft(_ text: String, to board: NSPasteboard = .general) throws -> Int {
        guard !text.isEmpty else { throw DeliveryError.unconfirmed }
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string),
              item.setData(Data(), forType: .init("org.nspasteboard.TransientType")) else {
            throw DeliveryError.clipboardBusy
        }
        let token = board.prepareForNewContents(with: .currentHostOnly)
        guard board.changeCount == token, board.writeObjects([item]) else {
            throw DeliveryError.clipboardBusy
        }
        return board.changeCount
    }

    private func deliver(_ text: String, preferDirect: Bool, forcePaste: Bool, keepCopy: Bool) async throws -> Receipt {
        guard !used, !text.isEmpty else { throw DeliveryError.unconfirmed }
        used = true
        if let task = bindEditor {
            await task.value
            bindEditor = nil
            try Task.checkCancellation()
            if awaitingEditor, try !bindCurrentEditor() {
                #if SAYTHRU_COMBINED
                // No insertion has been attempted. A WeChat composer may expose
                // only its container. Keep the original destination, and allow
                // only an enabled Edit > Paste. Never synthesize a second input.
                guard keepCopy, application.bundleIdentifier == "com.tencent.xinWeChat",
                      inputMonitor != nil, sameWindow(), !IsSecureEventInputEnabled(),
                      let original = fallbackFocus, Self.isPlaceholder(original),
                      let focus = Self.element(appElement, kAXFocusedUIElementAttribute),
                      CFEqual(original, focus), Self.isPlaceholder(focus) else {
                    throw DeliveryError.focusChanged
                }
                menuOnly = true
                try verifyDestination()
                awaitingEditor = false
                #else
                throw DeliveryError.focusChanged
                #endif
            }
        }
        // Wait only before the first write. Never change targets, retry a paste,
        // or retry after a click, keystroke, app switch or protected selection.
        for delay in [40, 80, 140, 0] {
            do { try verifyDestination(); break }
            catch DeliveryError.focusChanged {
                guard delay > 0, !invalidated, !IsSecureEventInputEnabled(), sameWindow() else {
                    throw DeliveryError.focusChanged
                }
                if let current = try Self.checkedEditor(Self.element(appElement,kAXFocusedUIElementAttribute)) {
                    guard let editor, CFEqual(current,editor),
                          caret == nil || Self.selection(current)?.location == caret else {
                        throw DeliveryError.focusChanged
                    }
                }
                try await Task.sleep(nanoseconds:UInt64(delay) * 1_000_000)
            }
        }
        if keepCopy {
            // One local copy, then exactly one insertion. Native controls may
            // support text replacement without a Paste menu. Never read the old
            // clipboard or require the user to confirm a clipboard read.
            guard board.changeCount == clipboardAtCapture else { throw DeliveryError.clipboardBusy }
            let owned = try Self.copyDraft(text, to: board)
            copiedDraft = true
            try verifyDestination()
            guard board.changeCount == owned else { throw DeliveryError.clipboardBusy }
            // A single web composer can alternate between AXWebArea and
            // writable AXTextArea. The latter can acknowledge AXSelectedText
            // without updating the document. Prefer Edit > Paste for both.
            let command = preferDirect && !menuOnly ? nil : pasteCommand()
            if menuOnly && command == nil { throw DeliveryError.noEditor }
            try verifyDestination()
            guard board.changeCount == owned else { throw DeliveryError.clipboardBusy }
            if let command {
                let action = AXUIElementPerformAction(command,kAXPressAction as CFString)
                switch action {
                case .success, .cannotComplete:
                    usedPasteCommand = true
                    stopWatchingInput()
                case .actionUnsupported, .notImplemented, .invalidUIElement:
                    guard !menuOnly else { throw DeliveryError.unconfirmed }
                    try verifyDestination()
                    guard board.changeCount == owned else { throw DeliveryError.clipboardBusy }
                    try postPaste()
                default: throw DeliveryError.unconfirmed
                }
            } else if !forcePaste && (preferDirect || editor.map(supportsNativeInsertion) == true) {
                return try await typeWithoutClipboard(text)
            } else {
                try postPaste()
            }
            for _ in 0..<6 {
                if sameWindow(), canVerify(text) { return .verified }
                try await Task.sleep(nanoseconds:40_000_000)
            }
            return .dispatched
        }
        guard !menuOnly else { throw DeliveryError.noEditor }
        if preferDirect { return try await typeWithoutClipboard(text) }
        if #available(macOS 15.4, *), board.accessBehavior != .alwaysAllow {
            // A programmatic read can show a privacy sheet and move the focus.
            // Preserve the clipboard and type directly under that access setting.
            return try await typeWithoutClipboard(text)
        }
        let previous: ClipboardSnapshot
        do { previous = try ClipboardSnapshot(board) }
        catch {
            // Keep large, promised or protected clipboard items untouched.
            return try await typeWithoutClipboard(text)
        }
        try verifyDestination()
        guard board.changeCount == previous.count else { throw DeliveryError.clipboardBusy }
        let marker = NSPasteboard.PasteboardType("local.codex-dictation.paste-owner")
        let token = UUID().uuidString
        let item = NSPasteboardItem(), provider = PasteText(text)
        guard item.setDataProvider(provider, forTypes:[.string]), item.setString(token,forType:marker),
              item.setData(Data(),forType:.init("org.nspasteboard.TransientType")) else {
            return try await typeWithoutClipboard(text)
        }
        let empty = board.prepareForNewContents(with:.currentHostOnly)
        guard board.changeCount == empty else { throw DeliveryError.clipboardBusy }
        guard board.writeObjects([item]) else {
            previous.restore(board,ifOwned:empty)
            return try await typeWithoutClipboard(text)
        }
        let owned = board.changeCount
        defer {
            if board.changeCount == owned, board.string(forType:marker) == token { previous.restore(board,ifOwned:owned) }
            withExtendedLifetime(provider) {}
        }
        try verifyDestination()
        guard board.changeCount == owned else { throw DeliveryError.clipboardBusy }
        try postPaste()
        var firstRead: TimeInterval?
        for _ in 0..<42 {
            if sameWindow(), canVerify(text) { return .verified }
            if provider.wasRead {
                let now = ProcessInfo.processInfo.systemUptime
                if let firstRead, now - firstRead >= 0.30 { return .pasted }
                if firstRead == nil { firstRead = now }
            }
            try await Task.sleep(nanoseconds:50_000_000)
        }
        // Do not post a second copy after an ambiguous first attempt.
        if provider.wasRead { return .pasted }
        throw DeliveryError.unconfirmed
    }

    // Resolve the standard Edit menu by its unmodified Command shortcuts,
    // independent of the app's language. Never open the menu or move the mouse.
    // A nil result means no standard menu was available, not an attempted paste.
    private func pasteCommand() -> AXUIElement? {
        func children(_ e: AXUIElement) -> [AXUIElement] {
            Self.attribute(e,kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        guard let bar = Self.element(appElement,kAXMenuBarAttribute) else { return nil }
        let start = ProcessInfo.processInfo.systemUptime
        for root in children(bar).prefix(12) {
            guard ProcessInfo.processInfo.systemUptime - start < 0.20 else { return nil }
            guard let menu = children(root).first else { continue }
            var copy = false, paste: AXUIElement?
            for item in children(menu).prefix(48) {
                guard ProcessInfo.processInfo.systemUptime - start < 0.20 else { return nil }
                guard let c = Self.attribute(item,kAXMenuItemCmdCharAttribute) as? String,
                      ["c","v"].contains(c.lowercased()),
                      (Self.attribute(item,kAXMenuItemCmdModifiersAttribute) as? NSNumber)?.intValue == 0 else { continue }
                if c.lowercased() == "c" { copy = true }
                else if Self.bool(item,kAXEnabledAttribute) == true { paste = item }
                if copy, let paste { return paste }
            }
        }
        return nil
    }

    private func postPaste() throws {
        guard !menuOnly else { throw DeliveryError.noEditor }
        let source = CGEventSource(stateID:.privateState)
        guard let down = CGEvent(keyboardEventSource:source,virtualKey:CGKeyCode(kVK_ANSI_V),keyDown:true),
              let up = CGEvent(keyboardEventSource:source,virtualKey:CGKeyCode(kVK_ANSI_V),keyDown:false) else {
            throw DeliveryError.unconfirmed
        }
        down.flags = .maskCommand; up.flags = .maskCommand
        stopWatchingInput()
        down.postToPid(application.processIdentifier); up.postToPid(application.processIdentifier)
    }

    private func canVerify(_ text: String) -> Bool {
        guard let editor, let caret,
              let focused = Self.element(appElement,kAXFocusedUIElementAttribute), CFEqual(focused,editor),
              let selected = Self.selection(editor), selected.length == 0 else { return false }
        let n = (text as NSString).length
        let end = caret.addingReportingOverflow(n)
        guard !end.overflow, selected.location == end.partialValue else { return false }
        var span = CFRange(location:caret,length:n)
        var returned: CFTypeRef?
        guard let value = AXValueCreate(.cfRange,&span),
              AXUIElementCopyParameterizedAttributeValue(editor,kAXStringForRangeParameterizedAttribute as CFString,value,&returned) == .success
        else { return false }
        return (returned as? String) == text
    }

    private func supportsNativeInsertion(_ field: AXUIElement) -> Bool {
        guard caret != nil, let role = Self.attribute(field,kAXRoleAttribute) as? String else { return false }
        guard [kAXTextAreaRole,kAXTextFieldRole,kAXGroupRole,kAXScrollAreaRole,"AXUnknown"].contains(role),
              Self.bool(field,"AXDOMContentEditable") != true else { return false }

        var node: AXUIElement? = field
        for _ in 0..<16 {
            guard let e = node else { break }
            if Self.attribute(e,kAXRoleAttribute) as? String == "AXWebArea" { return false }
            node = Self.element(e,kAXParentAttribute)
        }
        var writable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(field,kAXSelectedTextAttribute as CFString,&writable) == .success && writable.boolValue
    }

    private func typeWithoutClipboard(_ text: String) async throws -> Receipt {
        guard !menuOnly else { throw DeliveryError.noEditor }
        try verifyDestination()
        #if SAYTHRU_LITE || SAYTHRU_COMBINED
        usedDirectInput = true
        #endif
        if let editor, supportsNativeInsertion(editor) {
            try verifyDestination()
            let write = AXUIElementSetAttributeValue(editor,kAXSelectedTextAttribute as CFString,text as CFString)
            // An unresponsive editor can apply a write after the AX timeout.
            // Fall back to key events only after a definitive refusal.
            switch write {
            case .attributeUnsupported, .notImplemented:
                break
            case .success, .cannotComplete:
                stopWatchingInput()
                for _ in 0..<6 {
                    if sameWindow(), canVerify(text) { return .verified }
                    try await Task.sleep(nanoseconds:40_000_000)
                }
                if write == .cannotComplete { throw DeliveryError.unconfirmed }
                return .typed
            default:
                throw DeliveryError.unconfirmed
            }
        }
        // Post Unicode text only. The events never use a Return key or send command.
        let source = CGEventSource(stateID:.privateState)
        var units: [UniChar] = []
        var packets: [(CGEvent, CGEvent)] = []
        func pack() throws {
            guard !units.isEmpty else { return }
            guard let down = CGEvent(keyboardEventSource:source,virtualKey:0,keyDown:true),
                  let up = CGEvent(keyboardEventSource:source,virtualKey:0,keyDown:false) else { throw DeliveryError.unconfirmed }
            down.flags = []; up.flags = []
            units.withUnsafeBufferPointer { p in
                down.keyboardSetUnicodeString(stringLength:p.count,unicodeString:p.baseAddress!)
                up.keyboardSetUnicodeString(stringLength:p.count,unicodeString:p.baseAddress!)
            }
            packets.append((down,up)); units.removeAll(keepingCapacity:true)
        }
        for scalar in text.unicodeScalars {
            let encoded = String(scalar).utf16
            if units.count + encoded.count > 16 { try pack() }
            units.append(contentsOf:encoded)
        }
        try pack()
        try verifyDestination()
        stopWatchingInput()
        for (index, packet) in packets.enumerated() {
            let (down, up) = packet
            // A field can auto-advance inside the same window. Don't leak
            // the remaining chunks into the new field (including passwords).
            if index > 0 {
                try await Task.sleep(nanoseconds: 5_000_000)
                let focus = Self.element(appElement, kAXFocusedUIElementAttribute)
                let current = try Self.checkedEditor(focus)
                if let editor {
                    guard let current, CFEqual(editor, current) else { throw DeliveryError.unconfirmed }
                } else {
                    guard let fallbackFocus, let focus, CFEqual(fallbackFocus, focus),
                          current == nil, hasTextAnchor else { throw DeliveryError.unconfirmed }
                }
            }
            guard sameWindow(), !IsSecureEventInputEnabled() else { throw DeliveryError.unconfirmed }
            down.postToPid(application.processIdentifier); up.postToPid(application.processIdentifier)
        }
        for _ in 0..<6 {
            if sameWindow(), canVerify(text) { return .verified }
            try await Task.sleep(nanoseconds:40_000_000)
        }
        return .typed
    }

    private static func attribute(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &value) == .success ? value : nil
    }

    private static func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(e, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func metadata(_ e: AXUIElement, _ name: String) -> Int? {
        if let text = attribute(e, name) as? String, !text.isEmpty { return text.hashValue }
        return nil
    }

    private static func bool(_ e: AXUIElement, _ name: String) -> Bool? { attribute(e, name) as? Bool }

    private static func selection(_ e: AXUIElement) -> CFRange? {
        textRange(e, kAXSelectedTextRangeAttribute)
    }

    private static func hasMarkedText(_ e: AXUIElement) -> Bool {
        (textRange(e, "AXMarkedTextRange")?.length ?? 0) > 0
    }

    private static func textRange(_ e: AXUIElement, _ name: String) -> CFRange? {
        guard let value = attribute(e, name), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let ax = value as! AXValue
        var range = CFRange()
        return AXValueGetType(ax) == .cfRange && AXValueGetValue(ax, .cfRange, &range) && range.location >= 0 && range.location != NSNotFound && range.length >= 0 ? range : nil
    }

    // Snapshot complete items (including rich formats), or leave the clipboard alone.
    private struct ClipboardSnapshot {
        let count: Int
        let items: [NSPasteboardItem]
        init(_ board: NSPasteboard) throws {
            count = board.changeCount
            var copies: [NSPasteboardItem] = []
            var remaining = 8 * 1024 * 1024
            let originals = board.pasteboardItems ?? []
            guard !(originals.isEmpty && !(board.types ?? []).isEmpty), originals.count <= 32 else { throw DeliveryError.clipboardBusy }
            for original in originals {
                let types = original.types
                guard types.count <= 40, !types.contains(where: {
                    let type = $0.rawValue.lowercased()
                    return type.contains("concealed") || type.contains("transienttype") || type.contains("promised")
                }) else { throw DeliveryError.clipboardBusy }
                let copy = NSPasteboardItem()
                for type in types {
                    guard let data = original.data(forType: type), data.count <= remaining,
                          copy.setData(data, forType: type) else { throw DeliveryError.clipboardBusy }
                    remaining -= data.count
                }
                copies.append(copy)
            }
            guard board.changeCount == count else { throw DeliveryError.clipboardBusy }
            items = copies
        }
        func restore(_ board: NSPasteboard, ifOwned owner: Int) {
            guard board.changeCount == owner else { return }
            let emptyCount = board.prepareForNewContents(with: .currentHostOnly)
            if !items.isEmpty && board.changeCount == emptyCount { board.writeObjects(items) }
        }
    }
}
