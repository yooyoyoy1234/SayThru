import AVFoundation
import AppKit
import Speech

@MainActor
final class FirstRun: NSObject {
  enum Mode: Int, CaseIterable {
    case dictate, translate, screen, audio
    var title: String {
      ["Dictation", "Voice translation", "Screen translation", "Voice message translation"][
        rawValue]
    }
    var symbol: String { ["mic", "globe", "viewfinder", "waveform"][rawValue] }
    var needsVoice: Bool { self == .dictate || self == .translate }
  }

  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 514, height: 436), styleMask: [.titled, .closable],
    backing: .buffered, defer: false)
  private let stack = NSStackView()
  private let language = NSPopUpButton()
  private let reading = TargetLanguagePicker(
    title: RelayUI.text("Read in"), identifier: "first-read")
  private let readWidth: CGFloat = 454
  private let result = NSTextField(wrappingLabelWithString: "")
  private let key = NSButton()
  private var selection: Mode?
  private var start: ((Mode, String?) -> Void)?
  private var edit: (() -> Void)?
  private var shortcut: ((Mode) -> String)?
  var testing: Bool { window.isKeyWindow && result.window === window && selection == .dictate }
  private let t = RelayUI.text

  override init() {
    super.init()
    window.title = "SayThru"
    window.isReleasedWhenClosed = false
    window.center()
    language.widthAnchor.constraint(lessThanOrEqualToConstant: 330).isActive = true
    reading.widthAnchor.constraint(equalToConstant: readWidth).isActive = true
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 14
    stack.translatesAutoresizingMaskIntoConstraints = false
    let root = window.contentView!
    root.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 27),
      stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 30),
      stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -30),
    ])
  }

  private func reset(_ symbol: String, _ title: String) {
    for v in stack.arrangedSubviews {
      stack.removeArrangedSubview(v)
      v.removeFromSuperview()
    }
    let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!)
    icon.symbolConfiguration = .init(pointSize: 24, weight: .medium)
    icon.contentTintColor = .controlAccentColor
    let label = NSTextField(wrappingLabelWithString: t(title))
    label.font = .systemFont(ofSize: 22, weight: .semibold)
    stack.addArrangedSubview(NSStackView(views: [icon, label]))
  }
  private func detail(_ text: String) {
    let view = NSTextField(wrappingLabelWithString: t(text))
    view.textColor = .secondaryLabelColor
    view.preferredMaxLayoutWidth = 454
    stack.addArrangedSubview(view)
  }
  private func fit() {
    window.setContentSize(NSSize(width: 514, height: max(205, stack.fittingSize.height + 56)))
    if let area = window.screen?.visibleFrame, window.frame.maxY > area.maxY { window.center() }
  }
  func prepare(
    dictation: String, spoken: String, shortcut: @escaping (Mode) -> String,
    edit: @escaping () -> Void, start: @escaping (Mode, String?) -> Void
  ) {
    self.start = start
    self.edit = edit
    self.shortcut = shortcut
    self.dictation = dictation
    self.spoken = spoken
    home()
  }
  private var dictation = "", spoken = ""
  @objc private func home() {
    selection = nil
    result.stringValue = ""
    reset("waveform", "Welcome to SayThru")
    detail("What would you like to try first?")
    for mode in Mode.allCases {
      let button = NSButton(
        title: t(mode.title),
        image: NSImage(systemSymbolName: mode.symbol, accessibilityDescription: nil)!, target: self,
        action: #selector(choose(_:)))
      button.tag = mode.rawValue
      button.imagePosition = .imageLeading
      button.bezelStyle = .regularSquare
      button.font = .systemFont(ofSize: 15, weight: .medium)
      button.heightAnchor.constraint(equalToConstant: 48).isActive = true
      button.widthAnchor.constraint(equalToConstant: 454).isActive = true
      stack.addArrangedSubview(button)
    }
    detail("You can return here from the waveform menu.")
    fit()
  }
  func show() {
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }
  @objc private func choose(_ sender: NSButton) {
    guard let mode = Mode(rawValue: sender.tag) else { return }
    setup(mode)
  }
  func setup(_ mode: Mode) {
    selection = mode
    reset(mode.symbol, mode.title)
    if mode.needsVoice {
      language.removeAllItems()
      let preferred = mode == .dictate ? dictation : spoken
      for locale in HoldSpeech.availableLocales.sorted(by: { Self.name($0) < Self.name($1) }) {
        language.addItem(withTitle: Self.name(locale) + " · " + locale.identifier)
        language.lastItem?.representedObject = locale.identifier
        if locale.identifier.replacingOccurrences(of: "_", with: "-")
          == preferred.replacingOccurrences(of: "_", with: "-")
        {
          language.select(language.lastItem)
        }
      }
      stack.addArrangedSubview(
        NSStackView(views: [NSTextField(labelWithString: t("I speak")), language]))
      key.target = self
      key.action = #selector(changeKey)
      key.bezelStyle = .rounded
      refreshKey()
      stack.addArrangedSubview(key)
      detail(
        "Microphone records while you hold the shortcut. Speech recognition converts speech to text and may use Apple online services."
      )
      detail(
        "Input monitoring detects shortcuts. Accessibility inserts your draft into the active text field. SayThru never presses Send."
      )
      for (label, pane, ready) in [
        (
          "Microphone", "Microphone",
          AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        ),
        (
          "Speech recognition", "SpeechRecognition",
          SFSpeechRecognizer.authorizationStatus() == .authorized
        ),
        ("Accessibility", "Accessibility", AXIsProcessTrusted()),
        ("Input monitoring", "ListenEvent", CGPreflightListenEventAccess()),
      ] {
        let row = NSButton(
          title: t(label) + "   ·   " + t(ready ? "Allowed" : "Check access"),
          target: self, action: #selector(openAccess(_:)))
        row.identifier = .init(pane)
        row.isBordered = false
        row.contentTintColor = ready ? .secondaryLabelColor : .linkColor
        stack.addArrangedSubview(row)
      }
    } else {
      stack.addArrangedSubview(reading)
      // Scroll only once AppKit has sized the clip view. On first use a zero-height
      // viewport would otherwise leave half of the selected language hidden.
      window.contentView?.layoutSubtreeIfNeeded()
      reading.reset(to: TranslationTargets(defaults: .standard).screen)
      detail(
        mode == .screen
          ? "Select an area to translate. Screen recording is requested when you start a capture."
          : "Open an audio file or select a WhatsApp message. Selecting messages requires Accessibility."
      )
      if mode == .audio { detail("Speech recognition is needed to transcribe audio files.") }
    }
    let back = NSButton(title: t("Back"), target: self, action: #selector(home))
    let next = NSButton(
      title: t(
        mode.needsVoice
          ? "Enable voice input" : mode == .audio ? "Open audio file…" : "Select screen region…"),
      target: self, action: #selector(proceed))
    next.isEnabled = !mode.needsVoice || language.selectedItem != nil
    next.bezelColor = .controlAccentColor
    next.keyEquivalent = "\r"
    stack.addArrangedSubview(NSStackView(views: [back, next]))
    fit()
  }
  static func name(_ loc: Locale) -> String {
    let id = loc.identifier.replacingOccurrences(of: "_", with: "-")
    return id == "zh-HK"
      ? RelayUI.text("Cantonese (Hong Kong)")
      : RelayUI.displayLocale.localizedString(forIdentifier: id) ?? id
  }
  @objc private func openAccess(_ sender: NSButton) {
    if let pane = sender.identifier?.rawValue,
      let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane)
    {
      NSWorkspace.shared.open(url)
    }
  }
  @objc private func changeKey() { edit?() }
  func refreshKey() {
    if let mode = selection {
      key.title = t("Keyboard shortcuts") + "   ·   " + (shortcut?(mode) ?? "") + "…"
    }
  }
  @objc private func proceed() {
    guard let mode = selection else { return }
    let choice =
      mode.needsVoice ? language.selectedItem?.representedObject as? String : reading.valueForSaving
    guard let choice, TranslationTargets(screen: choice, voice: choice).isValid else {
      NSSound.beep()
      return
    }
    window.orderOut(nil)
    start?(mode, choice)
  }
  func trial() {
    selection = .dictate
    reset("mic", "Try dictation")
    detail(t("Hold the shortcut, speak, then release.") + "   " + (shortcut?(.dictate) ?? ""))
    result.stringValue = t("Your words will appear here. Nothing will be pasted.")
    result.font = .systemFont(ofSize: 16)
    result.maximumNumberOfLines = 4
    result.preferredMaxLayoutWidth = 454
    stack.addArrangedSubview(result)
    let done = NSButton(title: t("Close"), target: self, action: #selector(closeTrial))
    stack.addArrangedSubview(done)
    fit()
    show()
  }
  func display(_ text: String) {
    guard window.isVisible, result.window === window else { return }
    result.stringValue = text
    fit()
  }
  @objc private func closeTrial() {
    result.stringValue = ""
    window.orderOut(nil)
  }
}

@MainActor
private final class Meter: NSView {
  private var bars = Array(repeating: CGFloat(0), count: 14)
  func sample(_ value: Float) {
    bars.removeFirst()
    bars.append(min(1, sqrt(CGFloat(max(0, value))) * 1.6))
    needsDisplay = true
  }
  override func draw(_ dirtyRect: NSRect) {
    NSColor.controlAccentColor.setFill()
    for (i, v) in bars.enumerated() {
      let h = 3 + v * 24
      NSBezierPath(
        roundedRect: NSRect(x: CGFloat(i * 5), y: (bounds.height - h) / 2, width: 3, height: h),
        xRadius: 1.5, yRadius: 1.5
      ).fill()
    }
  }
}

// Non-activating even when the user presses Retry. Never take focus from the editor.
@MainActor
final class VoicePanel: NSObject {
  let panel = NSPanel(
    contentRect: NSRect(x: 0, y: 0, width: 380, height: 84),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  private let title = NSTextField(labelWithString: "")
  private let detail = NSTextField(labelWithString: "")
  private let actions = NSStackView()
  private var handlers: [() -> Void] = []
  private var timer: Timer?
  private var timeout: Task<Void, Never>?
  override init() {
    super.init()
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    let bg = NSVisualEffectView()
    bg.material = .hudWindow
    bg.state = .active
    bg.wantsLayer = true
    bg.layer?.cornerRadius = 18
    bg.layer?.masksToBounds = true
    panel.contentView = bg
    title.font = .systemFont(ofSize: 15, weight: .semibold)
    detail.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    detail.textColor = .secondaryLabelColor
    for v in [title, detail] { v.lineBreakMode = .byTruncatingTail }
    let labels = NSStackView(views: [title, detail])
    labels.orientation = .vertical
    labels.alignment = .leading
    labels.spacing = 5
    let row = NSStackView(views: [labels, actions])
    row.translatesAutoresizingMaskIntoConstraints = false
    row.spacing = 14
    bg.addSubview(row)
    NSLayoutConstraint.activate([
      row.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 19),
      row.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -19),
      row.centerYAnchor.constraint(equalTo: bg.centerYAnchor),
      title.widthAnchor.constraint(lessThanOrEqualTo: labels.widthAnchor),
      detail.widthAnchor.constraint(lessThanOrEqualTo: labels.widthAnchor),
    ])
  }
  func hide() {
    timer?.invalidate()
    timer = nil
    timeout?.cancel()
    handlers.removeAll()
    panel.orderOut(nil)
  }
  func present(
    _ heading: String, note: String = "", buttons: [(String, () -> Void)] = [], seconds: Double = 0
  ) {
    hide()
    for view in actions.arrangedSubviews {
      actions.removeArrangedSubview(view)
      view.removeFromSuperview()
    }
    title.stringValue = heading
    detail.stringValue = note
    detail.isHidden = note.isEmpty
    for (name, handler) in buttons {
      let b = NSButton(title: RelayUI.text(name), target: self, action: #selector(runAction(_:)))
      b.tag = handlers.count
      handlers.append(handler)
      actions.addArrangedSubview(b)
    }
    let area =
      (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?
      .visibleFrame ?? .zero
    let width = min(
      area.width,
      max(
        380,
        min(
          620,
          actions.fittingSize.width
            + max(title.intrinsicContentSize.width, detail.intrinsicContentSize.width) + 65)))
    panel.setFrame(
      NSRect(x: area.midX - width / 2, y: area.minY + 42, width: width, height: 84), display: true)
    panel.ignoresMouseEvents = buttons.isEmpty
    panel.orderFrontRegardless()
    if seconds > 0 {
      timeout = Task { [weak self] in
        do { try await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) } catch { return }
        self?.hide()
      }
    }
  }
  @objc private func runAction(_ sender: NSButton) {
    guard handlers.indices.contains(sender.tag) else { return }
    let f = handlers[sender.tag]
    hide()
    f()
  }
  func record(
    _ name: String, limit: Int, level: @escaping () -> Float, cancel: @escaping () -> Void
  ) {
    present(name, note: "00:00", buttons: [("Cancel", cancel)])
    let meter = Meter()
    meter.widthAnchor.constraint(equalToConstant: 70).isActive = true
    meter.heightAnchor.constraint(equalToConstant: 30).isActive = true
    actions.insertArrangedSubview(meter, at: 0)
    let start = ProcessInfo.processInfo.systemUptime
    let clock = Timer(timeInterval: 0.075, repeats: true) { [weak self, weak meter] _ in
      MainActor.assumeIsolated {
        guard let self, let meter else { return }
        meter.sample(level())
        let elapsed = Int(ProcessInfo.processInfo.systemUptime - start)
        let remaining = max(0, limit - elapsed)
        self.detail.stringValue =
          String(format: "%02d:%02d", elapsed / 60, elapsed % 60) + "   ·   "
          + (remaining <= 15
            ? String(format: "%02ds", remaining) : RelayUI.text("Release to finish"))
      }
    }
    timer = clock
    RunLoop.main.add(clock, forMode: .common)
  }
}
