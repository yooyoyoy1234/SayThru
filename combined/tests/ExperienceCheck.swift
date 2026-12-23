// Built in the same file as Relay for this executable only. Does not start
// either global shortcut monitor, record audio or use the general pasteboard.
import AppKit

@main enum ExperienceCheck {
  @MainActor static func main() throws {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    app.appearance = NSAppearance(named: .aqua)
    precondition(
      Bundle.main.preferredLocalizations.first
        == URL(fileURLWithPath: CommandLine.arguments[1]).lastPathComponent)
    let defaults = UserDefaults.standard
    precondition(Bundle.main.bundleIdentifier == "local.saythru.tests.experience")
    defaults.register(defaults: [
      "hold": "rightCommand", "spoken": "zh-HK", "speechLocale": "zh-HK",
      "voiceTargetLanguage": "ja", "targetLanguage": "zh-Hant", "voiceWanted": false,
    ])
    let r = Relay()
    try r.checkExperience()
    print(
      "PASS", Bundle.main.preferredLocalizations.first ?? "?",
      "real AppKit onboarding, menu, settings, HUD, recovery")
  }
}

extension Relay {
  @MainActor func checkExperience() throws {
    let folder = URL(fileURLWithPath: CommandLine.arguments[1])
    func render(_ win: NSWindow, _ name: String) throws {
      let view = win.contentView!
      if !(win is NSPanel) {
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
      }
      view.layoutSubtreeIfNeeded()
      win.displayIfNeeded()
      precondition(view.frame.height > 50 && view.frame.width >= 300)
      if let stack = view.subviews.first as? NSStackView {
        precondition(
          stack.frame.minY >= -1 && stack.frame.maxY <= view.bounds.maxY + 1,
          "\(name) \(stack.frame) exceeds \(view.bounds)")
      }
      let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
      view.cacheDisplay(in: view.bounds, to: bitmap)
      try bitmap.representation(using: .png, properties: [:])!.write(
        to: folder.appendingPathComponent(name + ".png"))
    }
    func buttons(_ view: NSView) -> [NSButton] {
      if let b = view as? NSButton { return [b] }
      return view.subviews.flatMap(buttons)
    }
    func tables(_ view:NSView) -> [NSTableView] {
      if let t = view as? NSTableView { return [t] }
      return view.subviews.flatMap(tables)
    }
    buildSettings()
    buildRecovery()
    prepareGuide()
    try render(firstRun.window, "start")
    let root = firstRun.window.contentView!
    for mode in FirstRun.Mode.allCases {
      prepareGuide()
      let button = buttons(root).first { $0.title == RelayUI.text(mode.title) }!
      button.performClick(nil)
      try render(firstRun.window, "mode-\(mode.rawValue)")
      if !mode.needsVoice {
        let list = tables(root).first!
        let row = list.rect(ofRow:list.selectedRow)
        precondition(list.visibleRect.minY <= row.minY && list.visibleRect.maxY >= row.maxY,
                     "Selected language clipped: \(row) in \(list.visibleRect)")
      }
      precondition(
        buttons(root).contains { $0.title == RelayUI.text("Enable voice input") } == mode.needsVoice
      )
      precondition(
        buttons(root).contains { $0.identifier?.rawValue == "Microphone" } == mode.needsVoice)
    }
    precondition(!voiceWanted && !keys.isListening && !lite.dictationKeys.isListening)
    liteReady = true
    precondition(lite.dictationKey == .rightCommand)
    let menu = NSMenu()
    buildMenu(menu, voice: keys.bindings.title(for: 1))
    print(menu.items.map(\.title).joined(separator: " | "))
    precondition(menu.items.contains { $0.title.contains("⌘") && $0.submenu != nil })
    precondition(menu.items.filter { !$0.isSeparatorItem }.count <= 11)
    precondition(
      !menu.items.contains { $0.title.contains("Lite") || $0.title.contains("WhatsApp") })
    showSettings()
    try render(preferences, "settings")
    preferences.orderOut(nil)
    welcome.show(targets)
    RunLoop.current.run(until: Date().addingTimeInterval(0.6))
    try render(welcome.window, "languages")
    welcome.window.close()
    firstRun.trial()
    firstRun.display("今日下晝三點開會。")
    try render(firstRun.window, "trial")
    firstRun.window.orderOut(nil)
    var pressed = 0
    voicePanel.record("廣東話 → 日本語", limit: 60, level: { 0.25 }, cancel: { pressed += 1 })
    RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    try render(voicePanel.panel, "record")
    precondition(!voicePanel.panel.isKeyWindow)
    buttons(voicePanel.panel.contentView!).first!.performClick(nil)
    precondition(pressed == 1 && !voicePanel.panel.isVisible)
    savedResult = "sample"
    offerTranslation()
    try render(voicePanel.panel, "recover")
    precondition(buttons(voicePanel.panel.contentView!).count == 2)
    voicePanel.hide()
  }
}
