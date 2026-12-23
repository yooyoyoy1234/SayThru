import AppKit

// Compile with WelcomeWindow, TargetLanguagePicker, TranslationEngine, SpeechRevision,
// CodexTranslation and HoldSpeech. No user preferences, microphone or account needed.
@main enum LanguageFavouritesTest {
    @MainActor static func main() async throws {
        let suite = "SayThru.favourites.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("zh_HK", forKey: "speechLocale")
        defaults.set("ko-KR", forKey: "spoken")
        defaults.set("local", forKey: "speechRevisionMode")
        defaults.set("polite", forKey: "replyTone")
        defaults.set(true, forKey: "accountFallback")
        let first = TranslationTargets(screen: "繁體中文", voice: "Japanese")
        let alternate = TranslationTargets(screen: "en", voice: "fr")
        let initial = LanguageCombination.current(first, defaults: defaults, fallback: "en-US")
        precondition(initial == .init(spoken: "zh-HK", targets: .init(screen: "zh-Hant", voice: "ja"), tone: .polite))
        precondition(initial != .init(spoken: "zh-HK", targets: first, tone: .professional))
        let standard = LanguageCombination(spoken: "en-GB", targets: alternate, tone: nil)
        standard.applySpeech(to: defaults)
        precondition(!defaults.bool(forKey: "accountFallback"), "Restoring a standard preset must not restore hidden account fallback")
        initial.applySpeech(to: defaults)
        precondition(defaults.string(forKey: "speechRevisionMode") == "local")
        for (name, code) in [("泰語","th"),("越南文","vi"),("印尼文","id"),("馬來文","ms"),
                              ("菲文","fil"),("印地文","hi"),("廣東話","yue-HK"),("泰文 [th]","th")] {
            precondition(LanguageCatalog.target(name).code == code, name)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let window = WelcomeWindow(defaults: defaults, locales: [Locale(identifier: "en-GB"), Locale(identifier: "zh-HK")]) {
            $0.save(to: defaults)
        }
        var cancelled = false
        window.cancelled = { cancelled = true }
        window.load(first, spokenOverride: "en-GB")
        window.window.close()
        precondition(cancelled && defaults.string(forKey: "speechLocale") == "zh-HK")
        window.load(first)
        window.window.layoutIfNeeded()
        let root = window.window.contentView!
        func search(_ id: String, _ view: NSView) -> NSControl? {
            if let control = view as? NSControl, control.accessibilityIdentifier() == id { return control }
            for child in view.subviews {
                if let match = search(id, child) { return match }
            }
            return nil
        }
        func click(_ id: String) {
            let control = search("welcome-" + id, root)!
            precondition(control.isEnabled)
            precondition(control.sendAction(control.action, to: control.target))
        }
        for id in ["star", "favourites", "spoken", "tone", "read-search", "reply-search", "sentence", "save"] {
            let control = search("welcome-" + id, root)!
            let rect = control.convert(control.bounds, to: root)
            precondition(root.bounds.contains(rect) && rect.width > 10 && rect.height > 10, "\(id) \(rect)")
        }
        let tone = search("welcome-tone", root) as! NSPopUpButton
        tone.selectItem(at: tone.indexOfItem(withRepresentedObject: "professional"))
        click("tone"); click("star")
        precondition(window.favouritesItem() == nil, "Pending changes must not persist until Save")
        click("save")
        let list = LanguageCombination.favourites(defaults)
        precondition(list.count == 1 && list[0].tone == .professional && list[0].targets == first)
        let item = window.favouritesItem()!.submenu!.item(at: 0)!
        precondition(item.state == .on)
        alternate.save(to: defaults)
        standard.applySpeech(to: defaults)
        precondition(app.sendAction(item.action!, to: item.target, from: item))
        precondition(TranslationTargets(defaults: defaults) == first)
        precondition(defaults.string(forKey: "speechLocale") == "zh-HK")
        precondition(defaults.string(forKey: "spoken") == "ko-KR")
        precondition(defaults.string(forKey: "replyTone") == "professional")
        precondition(defaults.string(forKey: "speechRevisionMode") == "local")
        window.load(alternate)
        let dropdown = search("welcome-favourites", root) as! NSPopUpButton
        dropdown.selectItem(at: 1)
        click("favourites"); click("star"); click("save")
        precondition(window.favouritesItem() == nil && TranslationTargets(defaults: defaults) == first)
        print("PASS offscreen layout, search aliases, add, save, one-click menu restore, remove, isolated dictation and account preferences")
        for (tone, expected) in [(ReplyTone.casual, "今、電話できる？"), (.polite, "今、お電話しても大丈夫ですか？"),
                                 (.professional, "今、お電話してもよろしいでしょうか？")] {
            let output = try await SpeechRevision.render("而家方便講電話嗎？", target: LanguageCatalog.target("ja"),
                spoken: Locale(identifier:"zh-HK"), previous:nil, mode:.local, allowOrdinaryAccount:false, tone:tone)
            precondition(output.text == expected && !output.usedPlainFallback)
        }
        print("PASS three Japanese registers (local rules)")
        let timing = "聽日我可能遲少少到，你哋唔使等我住。"
        func keepsMessage(_ result: String, _ code: String) -> Bool {
            SpeechRevision.isSuitable(result, original: timing, prepared: timing, code: code, sameLanguage: false)
        }
        precondition(!keepsMessage("You don't need to wait for me.", "en"))
        precondition(!keepsMessage("I will be late tomorrow. Don't wait for me.", "en"))
        precondition(keepsMessage("I might be a bit late tomorrow. No need to wait for me.", "en"))
        precondition(!keepsMessage("無需等待，已確認。", "zh-Hant"))
        precondition(keepsMessage("我明天可能會晚一點到，你們不用等我。", "zh-Hant"))
        precondition(keepsMessage("明日は少し遅れるかもしれませんので、私を待つ必要はありません。", "ja"))
        print("PASS date and uncertainty retained in multi-clause replies")
        guard CommandLine.arguments.contains("--translate") else { return }
        // Only exercise installed models on explicit request.
        let hk = Locale(identifier:"zh-HK")
        var completed = 0
        for code in ["en", "ja", "ko", "th", "vi", "id", "ms", "hi", "fr", "es", "de", "it", "pt", "ar", "fil", "zh-Hans", "zh-Hant", "yue-HK"] {
            let target = LanguageCatalog.target(code)
            let status = await DraftTranslation.pairStatus(spoken: hk, target: target)
            guard status == .installed else { print("SKIP", code, status); continue }
            let sample = "請問最近嘅車站喺邊度？"
            let answer = try await DraftTranslation.local(sample, to: target, spokenLocale: hk)
            precondition(!answer.isEmpty && answer != sample)
            if code == "en" { precondition(["nearest", "closest"].contains(where: answer.lowercased().contains)) }
            if code == "ja" { precondition(!answer.contains("最近の駅")) }
            if code == "fr" { precondition(!answer.contains("récente")) }
            completed += 1
            print("LOCAL zh-HK →", code, answer)
        }
        print("Installed pairs exercised:", completed)
    }
}
