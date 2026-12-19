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
    status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    keys.configure(key.binding)
    keys.onExtraOriginal = { [weak self] in self?.begin() ?? false }
    let center = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification]
    {
      center.addObserver(self, selector: #selector(lock), name: name, object: nil)
    }
    configureAccess()
  }
  func applicationWillTerminate(_ notification: Notification) {
    lock()
    keys.stop()
    permissionTimer?.invalidate()
    permissionTask?.cancel()
    NSWorkspace.shared.notificationCenter.removeObserver(self)
  }
  @objc private func lock() {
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
  private func refresh() {
    let icon = state == .listening ? "mic.fill" : state == .working ? "ellipsis.circle" : "mic"
    let stateText = state == .listening ? recordingTitle : state == .working ? "出字中" : paused ? "已暫停" : issue.isEmpty ? notice : issue
    status.button?.image = NSImage(systemSymbolName: icon, accessibilityDescription: "SayThru Lite")
    status.button?.title = stateText.isEmpty ? "" : " " + stateText
    status.button?.toolTip = "SayThru Lite · 長按 " + key.title
    let menu = NSMenu()
    menu.autoenablesItems = false
    func item(
      _ title: String, _ action: Selector?, _ enabled: Bool = true, menu parent: NSMenu? = nil
    ) -> NSMenuItem {
      let row = (parent ?? menu).addItem(withTitle: title, action: action, keyEquivalent: "")
      row.target = self
      row.isEnabled = enabled
      return row
    }
    let idle = state == .idle
    let available = memory.current(now) != nil && idle
    _ = item("SayThru Lite    ·    長按 " + key.title, nil, false)
    if state == .listening { _ = item("取消錄音", #selector(abort)) }
    if idle && !paused && !issue.isEmpty {
      _ = item(issue + " · 系統設定…", #selector(openAccess))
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
    let shortcuts = NSMenu()
    for value in LiteKey.allCases {
      let row = item(value.title, #selector(changeKey(_:)), true, menu: shortcuts)
      row.representedObject = value.rawValue
      row.state = value == key ? .on : .off
    }
    item("聽寫快捷鍵", nil, idle).submenu = shortcuts
    let languages = NSMenu()
    let locales = HoldSpeech.availableLocales
    let name: (Locale) -> String = { lang in
      if lang.identifier.replacingOccurrences(of: "_", with: "-") == "zh-HK" { return "廣東話（香港）" }
      return Locale.current.localizedString(forIdentifier: lang.identifier) ?? lang.identifier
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
    _ = item(paused ? "繼續聽寫" : "暫停聽寫", #selector(toggle), idle)
    menu.addItem(.separator())
    _ = item("退出 SayThru Lite", #selector(quit))
    status.menu = menu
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
  private func begin() -> Bool {
    guard state == .idle, !paused, issue.isEmpty, !IsSecureEventInputEnabled(),
      let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier
    else { return false }
    clearNotice()
    do {
      // Capture first. A missing text anchor can still yield a recoverable
      // transcript, but a secure field, selection or disabled control cannot.
      do {
        destination = try DraftDestination.capture(expectedPID: app.processIdentifier)
      } catch DraftDestination.DeliveryError.focusChanged { destination = nil }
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
      refresh()
      safety = Task { [weak self] in
        do {
          try await Task.sleep(nanoseconds: UInt64((limit - 15) * 1_000_000_000))
          for remaining in (1...15).reversed() {
            guard self?.generation == ticket, self?.state == .listening else { return }
            self?.recordingTitle = "錄音中 · 餘 " + String(remaining) + " 秒"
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
    generation = UUID()
    safety?.cancel()
    speech.cancel()
    destination = nil
    state = .idle
    refresh()
  }
  private func failed(_ error: Error) {
    destination = nil
    safety?.cancel()
    state = .idle
    if error is DraftDestination.DeliveryError { notify("請點入文字框") }
    else if speech.canRecover { notify("錄音已暫存 · 可重新辨識") }
    else { notify((error as? HoldSpeech.NoWords)?.title ?? "未能辨認語音") }
  }
  private func end() {
    guard state == .listening else { return }
    state = .working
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
    guard !paused, state == .idle, speech.canRecover,
          let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier else { return }
    guard let dest = try? DraftDestination.capture(expectedPID: app.processIdentifier) else {
      notify("先點入文字框"); return
    }
    clearNotice()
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
  @objc private func retry() {
    guard !paused, state == .idle, memory.current(now) != nil else { return }
    clearNotice()
    state = .working
    generation = UUID()
    let ticket = generation
    let requestedPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
    job = Task { [weak self] in
      guard let self, generation == ticket else { return }
      guard let app = NSWorkspace.shared.frontmostApplication,
        app.processIdentifier == requestedPID, let id = app.bundleIdentifier,
        let dest = try? DraftDestination.capture(expectedPID: app.processIdentifier)
      else {
        state = .idle
        notify("請點入文字框")
        return
      }
      do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
      await insert(dest, app: id, retry: true, ticket: ticket)
    }
  }
  private func retainedDraft(_ text: String, retry: Bool) {
    // Only for this recording. Never overwrite a newer copy on manual retry.
    if !retry, !IsSecureEventInputEnabled(),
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
  private func insert(_ dest: DraftDestination?, app: String, retry: Bool, ticket: UUID) async {
    defer {
      if generation == ticket {
        state = .idle
        refresh()
      }
    }
    guard let text = memory.current(now)?.text else { return }
    guard let dest else {
      retainedDraft(text, retry: retry)
      return
    }
    let direct = retry && memory.route(for: app, retry: true) == .direct
    do {
      let receipt: DraftDestination.Receipt
      if retry && memory.current(now)?.lastRoute == .direct {
        receipt = try await dest.copyAndPaste(text)
      } else {
        receipt = try await dest.deliverInPlace(text, preferDirect: direct)
      }
      guard generation == ticket else { return }
      // Many editors accept paste but don't expose the inserted text. A second
      // attempt here would duplicate the draft.
      let method = dest.usedPasteCommand ? "App 貼上" : dest.usedDirectInput ? "直接輸入" : "⌘V"
      lastDelivery = method + (receipt == .verified ? " · 已核對" : " · 已執行，未能讀回")
      memory.record(app, direct: dest.usedDirectInput, confirmed: receipt == .verified)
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
    }
  }
}

@main enum Launcher {
  @MainActor static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = Lite()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
}
