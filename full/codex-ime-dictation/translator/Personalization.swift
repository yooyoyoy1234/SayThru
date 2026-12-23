import AppKit

// A correction is literal and single-pass. English words won't match inside
// identifiers. Longest match wins, and replacements cannot trigger other rules.
struct PersonalWords {
    struct Invalid: LocalizedError {
        let line: Int
        var errorDescription: String? { RelayUI.text("Check vocabulary line") + " " + String(line) }
    }
    let hints: [String]
    private let changes: [String:String]
    private let pattern: NSRegularExpression?
    init(_ source: String = "") throws {
        var phrases = [String](), rules = [String:String](), seen = Set<String>()
        for (index, raw) in source.components(separatedBy: .newlines).enumerated() {
            let row = raw.trimmingCharacters(in: .whitespaces)
            if row.isEmpty { continue }
            let pair = row.components(separatedBy: "=>").map { $0.trimmingCharacters(in: .whitespaces) }
            guard phrases.count < 100, pair.count <= 2,
                  pair.allSatisfy({ !$0.isEmpty && $0.count <= 64 && !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }),
                  seen.insert(pair[0]).inserted else { throw Invalid(line:index+1) }
            phrases.append(pair.last!)
            if pair.count == 2 { rules[pair[0]] = pair[1] }
        }
        changes = rules; hints = phrases
        let alternatives = rules.keys.sorted { $0.utf16.count > $1.utf16.count }.map { key -> String in
            let left = key.first!.isASCII && key.first!.isLetter ? "(?<![a-zA-Z0-9_])" : ""
            let right = key.last!.isASCII && key.last!.isLetter ? "(?![a-zA-Z0-9_])" : ""
            return left + NSRegularExpression.escapedPattern(for:key) + right
        }
        pattern = alternatives.isEmpty ? nil : try NSRegularExpression(pattern: alternatives.joined(separator:"|"))
    }
    func correct(_ text: String) -> String {
        guard let pattern else { return text }
        let result = NSMutableString(string:text)
        for match in pattern.matches(in:text,range:NSRange(text.startIndex...,in:text)).reversed() {
            if let fixed = changes[result.substring(with:match.range)] { result.replaceCharacters(in:match.range,with:fixed) }
        }
        return result as String
    }
}

struct AppLanguages {
    let defaults: UserDefaults
    private let key = "appLanguages.v1"
    var entries: [String:[String:String]] { defaults.dictionary(forKey:key) as? [String:[String:String]] ?? [:] }
    func targets(_ id: String?) -> TranslationTargets {
        if let id, let pair = entries[id], let screen = pair["screen"], let voice = pair["voice"] {
            let result = TranslationTargets(screen:screen, voice:voice)
            if result.isValid { return result }
        }
        return TranslationTargets(defaults:defaults)
    }
    func set(_ id: String, _ targets: TranslationTargets?) {
        guard !id.isEmpty, targets?.isValid != false else { return }
        var all = entries
        all[id] = targets.map { ["screen":$0.screen,"voice":$0.voice] }
        defaults.set(all, forKey:key)
    }
    var words: PersonalWords { (try? PersonalWords(defaults.string(forKey:"personalWords") ?? "")) ?? (try! PersonalWords()) }
}

@MainActor final class PersonalSettings: NSObject {
    private let settings = AppLanguages(defaults:.standard)
    private let picker = NSPopUpButton()
    private let enabled = NSButton(checkboxWithTitle:RelayUI.text("Use separate languages for this app"),target:nil,action:nil)
    private let screen = TargetLanguagePicker(title: RelayUI.text("Read in"), identifier:"app-read")
    private let voice = TargetLanguagePicker(title: RelayUI.text("Reply in"), identifier:"app-reply")
    private let editor = NSTextView()
    private let hint = NSTextField(labelWithString:"")
    private let panel = NSWindow(contentRect:NSRect(x:0,y:0,width:660,height:590),
        styleMask:[.titled,.closable],backing:.buffered,defer:false)
    private var pending = [String:TranslationTargets]()
    private var selected = ""
    private var changed: () -> Void = {}
    override init() {
        super.init()
        panel.isReleasedWhenClosed = false
        panel.title = RelayUI.text("App languages & vocabulary")
        let root = NSStackView()
        root.orientation = .vertical; root.alignment = .leading; root.spacing = 12
        panel.contentView!.addSubview(root)
        root.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([root.leadingAnchor.constraint(equalTo:panel.contentView!.leadingAnchor,constant:20),
            root.trailingAnchor.constraint(equalTo:panel.contentView!.trailingAnchor,constant:-20),
            root.topAnchor.constraint(equalTo:panel.contentView!.topAnchor,constant:20)])
        picker.target = self; picker.action = #selector(select)
        enabled.target = self; enabled.action = #selector(toggle)
        let row = NSStackView(views:[picker,enabled])
        picker.widthAnchor.constraint(equalToConstant:270).isActive = true
        let lists = NSStackView(views:[screen,voice]); lists.distribution = .fillEqually
        let label = NSTextField(wrappingLabelWithString:RelayUI.text("Vocabulary for all apps. One name or correction per line, up to 100 lines. Local speech hints only."))
        let sample = NSTextField(labelWithString: "SayThru      ·      Say Through => SayThru")
        sample.textColor = .secondaryLabelColor
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true; scroll.borderType = .bezelBorder
        scroll.heightAnchor.constraint(equalToConstant:124).isActive = true
        editor.isRichText = false; editor.font = .systemFont(ofSize:14)
        editor.isAutomaticQuoteSubstitutionEnabled = false; editor.isAutomaticTextReplacementEnabled = false
        editor.textContainerInset = NSSize(width:6,height:5)
        editor.autoresizingMask = [.width]; editor.textContainer?.widthTracksTextView = true
        editor.isVerticallyResizable = true
        scroll.documentView = editor
        hint.textColor = .systemRed
        let save = NSButton(title:RelayUI.text("Save"),target:self,action:#selector(commit))
        let actions = NSStackView(views:[hint,NSView(),save])
        for view in [row,lists,label,sample,scroll,actions] as [NSView] {
            root.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo:root.widthAnchor).isActive = true
        }
    }
    func show(_ changed: @escaping () -> Void) {
        defer { NSApp.activate(ignoringOtherApps:true); panel.makeKeyAndOrderFront(nil) }
        guard !panel.isVisible else { return }
        self.changed = changed
        selected = ""; picker.removeAllItems(); pending.removeAll()
        var names = [String:String]()
        for id in settings.entries.keys { names[id] = id; pending[id] = settings.targets(id) }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier { names[id] = app.localizedName ?? id }
        }
        for (id,name) in names.sorted(by: { $0.value.localizedStandardCompare($1.value) == .orderedAscending }) {
            let item = NSMenuItem(title:name,action:nil,keyEquivalent:"")
            item.representedObject = id; item.toolTip = id; picker.menu?.addItem(item)
            if id == NSWorkspace.shared.frontmostApplication?.bundleIdentifier { picker.select(item) }
        }
        hint.stringValue = ""
        editor.string = settings.defaults.string(forKey:"personalWords") ?? ""
        select(); panel.center()
    }
    private func snapshot() -> Bool {
        guard !selected.isEmpty else { return true }
        let pair = TranslationTargets(screen:screen.valueForSaving,voice:voice.valueForSaving)
        guard enabled.state != .on || pair.isValid else {
            hint.stringValue = RelayUI.text("Choose a reading language and a reply language.")
            picker.selectItem(at:picker.indexOfItem(withRepresentedObject:selected)); return false
        }
        pending[selected] = enabled.state == .on ? pair : nil
        return true
    }
    @objc private func select() {
        guard snapshot() else { return }
        selected = picker.selectedItem?.representedObject as? String ?? ""
        let pair = pending[selected] ?? settings.targets(nil)
        screen.reset(to:pair.screen); voice.reset(to:pair.voice)
        enabled.isEnabled = !selected.isEmpty
        enabled.state = pending[selected] == nil ? .off : .on
        toggle()
    }
    @objc private func toggle() {
        for view in [screen,voice] { view.alphaValue = enabled.state == .on ? 1 : 0.5; view.isHidden = enabled.state != .on }
    }
    @objc private func commit() {
        guard snapshot() else { return }
        do { _ = try PersonalWords(editor.string) } catch { hint.stringValue = error.localizedDescription; return }
        settings.defaults.set(editor.string,forKey:"personalWords")
        for id in Set(settings.entries.keys).union(pending.keys) { settings.set(id,pending[id]) }
        panel.orderOut(nil); changed()
    }
}
