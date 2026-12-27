import AVFoundation
import AppKit
import Carbon
import Speech

@MainActor final class Lite: NSObject, NSApplicationDelegate {
  private enum State { case idle, listening, working }
  private var state = State.idle
  private var key =
    LiteKey(rawValue: UserDefaults.standard.string(forKey: "hold") ?? "") ?? .leftOption
  private var locale = Locale(identifier: UserDefaults.standard.string(forKey: "spoken") ?? "zh-HK")
  private var status: NSStatusItem!
#if SAYTHRU_COMBINED
  private(set) var combinedMenu = NSMenu()
  private(set) var combinedTitle = ""
  var updated: (() -> Void)?
  var allowed: (() -> Bool)?
  var busy: Bool { state != .idle }
  var shortcutTitle: String { key.shortcutLabel }
  var dictationKeys: RightHandShortcut { keys }
  var dictationKey: LiteKey { key }
  var spokenName: String { FirstRun.name(locale) }
  var spokenID: String { locale.identifier }
  var ready: Bool { !paused && issue.isEmpty && keys.isListening }
  var trialActive: (() -> Bool)?
  var trialResult: ((String) -> Void)?
  private var isTrial = false
  private let panel = VoicePanel()
  func acceptShortcut(_ next: LiteKey) {
    key = next
    UserDefaults.standard.set(next.rawValue, forKey: "hold")
    if keys.isListening && keys.unavailableRows.isEmpty { issue = "" }
    refresh()
  }
  func setLanguage(_ id: String) {
    locale = Locale(identifier:id)
    UserDefaults.standard.set(id, forKey:"spoken")
    refresh()
  }
  func pauseItem(enabled:Bool) -> NSMenuItem {
    let item = NSMenuItem(title:RelayUI.text(paused ? "Resume dictation" : "Pause dictation"),action:#selector(toggle),keyEquivalent:"")
    item.target = self
    item.isEnabled = enabled
    return item
  }
  func retryItem() -> NSMenuItem? {
    guard memory.current(now) != nil, !busy, !paused else { return nil }
    let row = NSMenuItem(title: RelayUI.text("Paste last dictation"), action:#selector(retry),keyEquivalent:"")
    row.target = self
    return row
  }
  private func offerDraft(at target: DraftDestination? = nil, note: String = "Check the text field before retrying.") {
    var buttons: [(String, () -> Void)] = []
    if let target, target.armInPlaceRetry() {
      buttons.append(("Retry here", { [weak self] in self?.retryDraft(from: target) }))
    }
    buttons.append(("Copy", { [weak self] in self?.copyLast() }))
    panel.present(RelayUI.text("Draft kept"), note:RelayUI.text(note), buttons:buttons, seconds:9)
  }
  @objc private func copyLast() {
    guard !busy, let text = memory.current(now)?.text else { return }
    do {
      try DraftDestination.copyDraft(text)
      panel.present(RelayUI.text("Copied"), seconds:1.5)
    } catch { offerDraft() }
  }
#endif
  private var issue = ""
  private var permissionTimer: Timer?
  private var permissionTask: Task<Void, Never>?
  private var requestedAX = false, requestedInput = false
  private var memory = LiteMemory()
  private var expiry: Task<Void, Never>?
  private var lastDelivery = ""
  private var notice = ""
  private var noticeTask: Task<Void, Never>?
  private let speech = HoldSpeech()
  private var destination: DraftDestination?
  private var originalID = ""
  private var boardAtStart = -1
  private var pidAtStart: pid_t = -1
  private var recordingTitle = "錄音中"
  private var safety: Task<Void, Never>?
  private var generation = UUID()
  private var job: Task<Void, Never>?
  private var paused = false
  private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
  private lazy var keys = RightHandShortcut(
    onDown: {}, onUp: { [weak self] in self?.end() },
    onCancel: { [weak self] in self?.abort() })

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
#if !SAYTHRU_COMBINED
    status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
#endif
    keys.configure(key.binding)
    keys.onExtraOriginal = { [weak self] in self?.begin() ?? false }
    let center = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification]
    {
      center.addObserver(self, selector: #selector(lock), name: name, object: nil)
    }
#if SAYTHRU_COMBINED
    // Relay has already requested and verified all four grants and prepared
    // the local models. Start synchronously so the practice key works at once.
    pollPermissions()
    refresh()
#else
    configureAccess()
#endif
  }
  func applicationWillTerminate(_ notification: Notification) {
    lock()
    keys.stop()
    permissionTimer?.invalidate()
    permissionTask?.cancel()
    NSWorkspace.shared.notificationCenter.removeObserver(self)
  }
  @objc private func lock() {
#if SAYTHRU_COMBINED
    panel.hide()
#endif
    generation = UUID()
    job?.cancel()
    safety?.cancel()
    speech.cancel()
    destination = nil
    state = .idle
    forget()
  }
  @objc private func configureAccess() {
    guard permissionTask == nil, !paused, state == .idle else { return }
    issue = "準備聽寫"
    refresh()
    permissionTask = Task { [weak self] in
      guard let self else { return }
      defer { permissionTask = nil }
      do { try await HoldSpeech.requestPermissions() } catch {
        issue = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized ? "請開語音辨識" : "請開咪高峰"
        refresh()
        return
      }
      pollPermissions()
      if !issue.isEmpty, permissionTimer == nil {
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
          MainActor.assumeIsolated { self?.pollPermissions() }
        }
        permissionTimer = t
        RunLoop.main.add(t, forMode: .common)
      }
    }
  }
  private func pollPermissions() {
    guard !paused, state == .idle else { return }
    let was = issue
    if !AXIsProcessTrusted() {
      issue = "請開輔助使用"
      if !requestedAX {
        requestedAX = true
        let opt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([opt: true] as CFDictionary)
      }
    } else if !CGPreflightListenEventAccess() {
      issue = "請開輸入監察"
      if !requestedInput {
        requestedInput = true
        _ = CGRequestListenEventAccess()
      }
    } else if !keys.start() {
      issue = "請重開 Lite"
    } else {
      issue = keys.unavailableRows.isEmpty ? "" : "請換快捷鍵"
      permissionTimer?.invalidate()
      permissionTimer = nil
    }
    if was != issue { refresh() }
  }
  private func localized(_ text:String) -> String {
#if SAYTHRU_COMBINED
    if text.isEmpty { return "" }
    if text.hasPrefix("我講 · ") { return RelayUI.text("I speak") + " · " + spokenName }
    if text == "請重開 Lite" { return RelayUI.text("Restart SayThru") }
    return RelayUI.text(text)
#else
    return text
#endif
  }
  private func refresh() {
    let icon = state == .listening ? "mic.fill" : state == .working ? "ellipsis.circle" : "mic"
    let stateText = state == .listening ? recordingTitle : state == .working ? "出字中" : paused ? "已暫停" : issue.isEmpty ? notice : issue
#if !SAYTHRU_COMBINED
    status.button?.image = NSImage(systemSymbolName: icon, accessibilityDescription: "SayThru Lite")
    status.button?.title = stateText.isEmpty ? "" : " " + stateText
    status.button?.toolTip = "SayThru Lite · 長按 " + key.title
#endif
    let menu = NSMenu()
    menu.autoenablesItems = false
    func item(
      _ title: String, _ action: Selector?, _ enabled: Bool = true, menu parent: NSMenu? = nil
    ) -> NSMenuItem {
      let row = (parent ?? menu).addItem(withTitle: localized(title), action: action, keyEquivalent: "")
      row.target = self
      row.isEnabled = enabled
      return row
    }
    let idle = state == .idle
    let available = memory.current(now) != nil && idle
#if SAYTHRU_COMBINED
    _ = item("SayThru    ·    " + shortcutTitle, nil, false)
    if available { _ = item(RelayUI.text("Copy last result"), #selector(copyLast)) }
#else
    _ = item("SayThru Lite    ·    長按 " + key.title, nil, false)
#endif
    if state == .listening { _ = item("取消錄音", #selector(abort)) }
    if idle && !paused && !issue.isEmpty {
#if SAYTHRU_COMBINED
      _ = item(localized(issue) + " · " + RelayUI.text("System Settings…"), #selector(openAccess))
#else
      _ = item(issue + " · 系統設定…", #selector(openAccess))
#endif
      _ = item("重新檢查權限", #selector(configureAccess))
    }
    menu.addItem(.separator())
    if available && !lastDelivery.isEmpty { _ = item(lastDelivery, nil, false) }
    _ = item("貼上上一句", #selector(retry), available && !paused)
    let hasAudio = speech.canRecover
    if hasAudio {
      _ = item("重新辨識上一段並貼上", #selector(recoverAudio), idle && !paused)
    }
    _ = item("清除上一段", #selector(forget), idle && (available || hasAudio))
    menu.addItem(.separator())
#if !SAYTHRU_COMBINED
    let shortcuts = NSMenu()
    for value in LiteKey.allCases {
      let row = item(value.title, #selector(changeKey(_:)), true, menu: shortcuts)
      row.representedObject = value.rawValue
      row.state = value == key ? .on : .off
    }
    item("聽寫快捷鍵", nil, idle).submenu = shortcuts
#endif
    let languages = NSMenu()
    let locales = HoldSpeech.availableLocales
    let name: (Locale) -> String = { lang in
#if SAYTHRU_COMBINED
      return FirstRun.name(lang)
#else
      if lang.identifier.replacingOccurrences(of: "_", with: "-") == "zh-HK" { return "廣東話（香港）" }
      return Locale.current.localizedString(forIdentifier: lang.identifier) ?? lang.identifier
#endif
    }
    for l in locales.sorted(by: { name($0) < name($1) }) {
      let row = item(name(l), #selector(changeLanguage(_:)), true, menu: languages)
      row.representedObject = l.identifier
      row.state =
        l.identifier.replacingOccurrences(of: "_", with: "-")
          == locale.identifier.replacingOccurrences(of: "_", with: "-") ? .on : .off
    }
    item("我講 · " + name(locale), nil, idle).submenu = languages
    _ = item(HoldSpeech.usesOnDevice(locale: locale) ? "本機辨認" : "可使用 Apple 網上語音服務", nil, false)
#if !SAYTHRU_COMBINED
    _ = item(paused ? "繼續聽寫" : "暫停聽寫", #selector(toggle), idle)
#endif
#if SAYTHRU_COMBINED
    combinedMenu = menu
    combinedTitle = localized(stateText)
    updated?()
#else
    menu.addItem(.separator())
    _ = item("退出 SayThru Lite", #selector(quit))
    status.menu = menu
#endif
  }
  @objc private func changeKey(_ sender: NSMenuItem) {
    guard state == .idle, let id = sender.representedObject as? String,
      let k = LiteKey(rawValue: id)
    else { return }
    guard keys.apply(k.binding).isEmpty else {
      notify("快捷鍵已被佔用")
      return
    }
    key = k
    UserDefaults.standard.set(id, forKey: "hold")
    if keys.isListening { issue = "" }
    refresh()
  }
  @objc private func changeLanguage(_ sender: NSMenuItem) {
    guard state == .idle, let id = sender.representedObject as? String else { return }
    locale = Locale(identifier: id)
    UserDefaults.standard.set(id, forKey: "spoken")
    refresh()
  }
  @objc private func openAccess() {
    let pane =
      ["請開咪高峰": "Microphone", "請開語音辨識": "SpeechRecognition", "請開輸入監察": "ListenEvent"][issue]
      ?? "Accessibility"
    if let url = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane)
    {
      NSWorkspace.shared.open(url)
    }
  }
  @objc private func toggle() {
    guard state == .idle else { return }
    paused.toggle()
    if paused {
      keys.stop()
      refresh()
    } else {
      configureAccess()
    }
  }
  @objc private func quit() { NSApp.terminate(nil) }
  @objc private func forget() {
    expiry?.cancel()
    memory.clear()
    speech.forgetRecording()
    lastDelivery = ""
    clearNotice()
    refresh()
  }
  // Never present a panel or steal focus from the editor on release.
  private func notify(_ text: String) {
    clearNotice()
    notice = text
    refresh()
    noticeTask = Task { [weak self] in
      do { try await Task.sleep(nanoseconds: 4_000_000_000) } catch { return }
      self?.notice = ""
      self?.refresh()
    }
  }
  private func clearNotice() {
    noticeTask?.cancel()
    notice = ""
  }
  private func capture(_ pid:pid_t) throws {
    do { destination = try DraftDestination.capture(expectedPID:pid) }
    catch DraftDestination.DeliveryError.focusChanged { destination = nil }
  }
  private func begin() -> Bool {
#if SAYTHRU_COMBINED
    guard allowed?() != false else { return false }
#endif
    guard state == .idle, !paused, issue.isEmpty, !IsSecureEventInputEnabled(),
      let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier
    else { return false }
    clearNotice()
    do {
      // Capture first. A missing text anchor can still yield a recoverable
      // transcript, but a secure field, selection or disabled control cannot.
#if SAYTHRU_COMBINED
      isTrial = app.processIdentifier == ProcessInfo.processInfo.processIdentifier && trialActive?() == true
      if app.processIdentifier == ProcessInfo.processInfo.processIdentifier && !isTrial { return false }
      if isTrial { destination = nil }
      else { try capture(app.processIdentifier) }
#else
      try capture(app.processIdentifier)
#endif
      originalID = id
      boardAtStart = NSPasteboard.general.changeCount
      pidAtStart = app.processIdentifier
      generation = UUID()
      let ticket = generation
      try speech.begin(locale: locale) { [weak self] error in
        guard let self, self.generation == ticket else { return }
        self.failed(error)
      }
      // Do not let the previous draft's expiry discard a newer capture.
      expiry?.cancel()
      memory.clear()
      lastDelivery = ""
      let limit = speech.durationLimit
      recordingTitle = "錄音中"
      state = .listening
#if SAYTHRU_COMBINED
      panel.record(spokenName,limit:Int(limit),level:{ [weak self] in self?.speech.inputLevel ?? 0 },
        cancel:{ [weak self] in self?.abort() })
#endif
      refresh()
      safety = Task { [weak self] in
        do {
          try await Task.sleep(nanoseconds: UInt64((limit - 15) * 1_000_000_000))
          for remaining in (1...15).reversed() {
            guard self?.generation == ticket, self?.state == .listening else { return }
#if SAYTHRU_COMBINED
            self?.recordingTitle = String(format:RelayUI.text("Recording · %d s left"), remaining)
#else
            self?.recordingTitle = "錄音中 · 餘 " + String(remaining) + " 秒"
#endif
            self?.refresh()
            try await Task.sleep(nanoseconds: 1_000_000_000)
          }
        } catch { return }
        if self?.generation == ticket { self?.end() }
      }
      return true
    } catch {
      failed(error)
      return false
    }
  }
  @objc private func abort() {
    guard state == .listening else { return }
#if SAYTHRU_COMBINED
    isTrial = false
#endif
    generation = UUID()
    safety?.cancel()
    speech.cancel()
    destination = nil
    state = .idle
#if SAYTHRU_COMBINED
    panel.hide()
#endif
    refresh()
  }
  private func failed(_ error: Error) {
    destination = nil
    safety?.cancel()
    state = .idle
#if SAYTHRU_COMBINED
    if isTrial {
      speech.forgetRecording()
      isTrial = false
    }
    if speech.canRecover {
      panel.present(RelayUI.text("錄音已暫存 · 可重新辨識"),
        buttons:[("Try again",{ [weak self] in self?.recoverAudio() })],seconds:8)
    } else {
      panel.present(localized(error is DraftDestination.DeliveryError ? "請點入文字框" :
        (error as? HoldSpeech.NoWords)?.title ?? "未能辨認語音"),seconds:4)
    }
#endif
    if error is DraftDestination.DeliveryError { notify("請點入文字框") }
    else if speech.canRecover { notify("錄音已暫存 · 可重新辨識") }
    else { notify((error as? HoldSpeech.NoWords)?.title ?? "未能辨認語音") }
  }
  private func end() {
    guard state == .listening else { return }
    state = .working
#if SAYTHRU_COMBINED
    panel.present(RelayUI.text("Transcribing…"))
#endif
    safety?.cancel()
    refresh()
    let target = destination
    let app = originalID
    let ticket = generation
    destination = nil
    job = Task { [weak self] in
      guard let self else { return }
      do {
        let text = try await speech.end()
        guard generation == ticket, !Task.isCancelled else { return }
#if SAYTHRU_COMBINED
        if isTrial {
          isTrial = false
          speech.forgetRecording()
          state = .idle
          panel.hide()
          trialResult?(text)
          refresh()
          return
        }
#endif
        remember(text)
        await insert(target, app: app, retry: false, ticket: ticket)
      } catch { if generation == ticket { failed(error) } }
    }
  }
  private func remember(_ text: String) {
    memory.store(text, now: now)
    lastDelivery = "未能確認輸入位置"
    expiry?.cancel()
    expiry = Task { [weak self] in
      do { try await Task.sleep(nanoseconds: 300_000_000_000) } catch { return }
      self?.forget()
    }
  }
  // An explicit retry is the only way to insert a second time. Bind it
  // to the current editor, never to the app used for the previous recording.
  @objc private func recoverAudio() {
#if SAYTHRU_COMBINED
    guard allowed?() != false else { return }
#endif
    guard !paused, state == .idle, speech.canRecover,
          let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier else { return }
    guard let dest = try? DraftDestination.capture(expectedPID: app.processIdentifier) else {
      notify("先點入文字框"); return
    }
    clearNotice()
    pidAtStart = app.processIdentifier
    boardAtStart = NSPasteboard.general.changeCount
#if SAYTHRU_COMBINED
    panel.present(RelayUI.text("Transcribing…"))
#endif
    state = .working
    generation = UUID()
    let ticket = generation
    refresh()
    safety = Task { [weak self] in
      do { try await Task.sleep(nanoseconds:45_000_000_000) } catch { return }
      guard let self, generation == ticket, state == .working else { return }
      generation = UUID()
      job?.cancel()
      failed(HoldSpeech.NoWords.notRecognized)
    }
    job = Task { [weak self] in
      guard let self else { return }
      do {
        let text = try await speech.recover()
        guard generation == ticket, !Task.isCancelled else { return }
        safety?.cancel()
        remember(text)
        await insert(dest, app:id, retry:false, ticket:ticket)
      } catch { if generation == ticket { failed(error) } }
    }
  }
  @objc private func retry() { retryDraft(from: nil) }
  private func retryDraft(from original: DraftDestination?) {
    guard !paused, state == .idle, memory.current(now) != nil else { return }
#if SAYTHRU_COMBINED
    guard allowed?() != false else { return }
    panel.hide()
#endif
    clearNotice()
    state = .working
    generation = UUID()
    let ticket = generation
    let requestedPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
    job = Task { [weak self] in
      guard let self, generation == ticket else { return }
      guard let app = NSWorkspace.shared.frontmostApplication,
        app.processIdentifier == requestedPID, let id = app.bundleIdentifier,
        let dest = try? original?.retryInPlace() ?? DraftDestination.capture(expectedPID: app.processIdentifier, manualPaste: true)
      else {
        state = .idle
#if SAYTHRU_COMBINED
        offerDraft(note: "Input position changed. Copy the draft instead.")
#endif
        notify("請點入文字框")
        return
      }
      do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
      await insert(dest, app: id, retry: true, ticket: ticket, inPlaceRetry: original != nil)
    }
  }
  private var keepCopy: Bool {
#if SAYTHRU_COMBINED
    UserDefaults.standard.object(forKey:"copyDraft") as? Bool ?? true
#else
    true
#endif
  }
  private func retainedDraft(_ text: String, retry: Bool) {
    // Only for this recording. Never overwrite a newer copy on manual retry.
    if keepCopy, !retry, !IsSecureEventInputEnabled(),
       NSWorkspace.shared.frontmostApplication?.processIdentifier == pidAtStart,
       NSPasteboard.general.changeCount == boardAtStart,
       (try? DraftDestination.copyDraft(text)) != nil {
      lastDelivery = "未能確認輸入位置 · 已複製"
      notify("已複製 · 按 ⌘V 貼上")
    } else {
      lastDelivery = "未能確認輸入位置"
      notify("上一句已保留")
    }
  }
  private func insert(_ dest: DraftDestination?, app: String, retry: Bool, ticket: UUID, inPlaceRetry: Bool = false) async {
    defer {
      if generation == ticket {
        state = .idle
        refresh()
      }
    }
    guard let text = memory.current(now)?.text else { return }
    guard let dest else {
      retainedDraft(text, retry: retry)
#if SAYTHRU_COMBINED
      offerDraft(note: "Input position changed. Copy the draft instead.")
#endif
      return
    }
    let direct = memory.route(for: app, retry: retry) == .direct
    let previous = memory.current(now)
    let forcePaste = retry && previous?.lastApp == app && previous?.lastRoute == .direct
    do {
      let receipt: DraftDestination.Receipt
#if SAYTHRU_COMBINED
      if !keepCopy {
        receipt = try await dest.deliverInPlace(text, keepCopy: false, preferDirect: direct)
      } else if forcePaste {
        receipt = try await dest.copyAndPaste(text)
      } else {
        receipt = try await dest.deliverInPlace(text,preferDirect:direct)
      }
#else
      if forcePaste {
        receipt = try await dest.copyAndPaste(text)
      } else {
        receipt = try await dest.deliverInPlace(text, preferDirect: direct)
      }
#endif
      guard generation == ticket else { return }
      // Many editors accept paste but don't expose the inserted text. A second
      // attempt here would duplicate the draft.
      let method = dest.usedPasteCommand ? "App 貼上" : dest.usedDirectInput ? "直接輸入" : "⌘V"
      lastDelivery = method + (receipt == .verified ? " · 已核對" : " · 已執行，未能讀回")
#if SAYTHRU_COMBINED
      lastDelivery = RelayUI.text(receipt == .verified ? "Inserted" : "Check the text field before retrying.")
      if receipt == .verified { panel.present(lastDelivery,seconds:1.4) }
      else { offerDraft(at: retry ? nil : dest) }
#endif
      memory.record(app, direct: dest.usedDirectInput, confirmed: receipt == .verified, inPlaceRetry: inPlaceRetry)
    } catch {
      guard generation == ticket else { return }
      switch error as? DraftDestination.DeliveryError {
      case .focusChanged where !dest.copiedDraft:
        retainedDraft(text, retry: retry)
      case .clipboardBusy:
        lastDelivery = "剪貼簿有變動"
        notify("剪貼簿有變動 · 上一句已保留")
      default:
        lastDelivery = "未能確認輸入位置"
        notify("上一句已保留")
      }
#if SAYTHRU_COMBINED
      let issue = error as? DraftDestination.DeliveryError
      let canRetry = !retry && issue != .clipboardBusy && issue != .noEditor && issue != .selectedText
      offerDraft(at: canRetry ? dest : nil, note: issue == .clipboardBusy ?
        "Clipboard changed. Your draft is safe." : "Check the text field before retrying.")
#endif
    }
  }
}

#if !SAYTHRU_COMBINED
@main enum Launcher {
  @MainActor static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = Lite()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
}
#endif
