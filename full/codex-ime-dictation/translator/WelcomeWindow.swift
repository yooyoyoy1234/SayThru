import AppKit

// A favourite changes translation preferences only. Do not store the account
// policy, dictation locale, previous utterance, or any sample text with it.
struct LanguageCombination: Codable, Equatable {
    let spoken: String
    let read: String
    let reply: String
    let tone: ReplyTone?
    private static let key = "favouriteLanguageCombinations.v1"
    var targets: TranslationTargets { .init(screen: read, voice: reply) }
    var isValid: Bool { targets.isValid && !spoken.isEmpty && spoken.utf8.count <= 128 }

    init(spoken: String, targets: TranslationTargets, tone: ReplyTone?) {
        self.spoken = spoken.replacingOccurrences(of: "_", with: "-")
        read = targets.screen
        reply = targets.voice
        self.tone = tone
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        func canonical(_ name: String) -> String { LanguageCatalog.exact(name)?.code ?? name }
        return lhs.spoken == rhs.spoken && lhs.tone == rhs.tone &&
            canonical(lhs.read) == canonical(rhs.read) && canonical(lhs.reply) == canonical(rhs.reply)
    }

    static func current(_ targets: TranslationTargets, defaults: UserDefaults, fallback: String) -> Self {
        let mode = defaults.string(forKey: "speechRevisionMode").flatMap(RevisionMode.init(rawValue:)) ?? .off
        let tone = defaults.string(forKey: "replyTone").flatMap(ReplyTone.init(rawValue:)) ?? .polite
        return .init(spoken: defaults.string(forKey: "speechLocale") ?? fallback, targets: targets,
                     tone: mode == .off ? nil : tone)
    }

    static func favourites(_ defaults: UserDefaults) -> [Self] {
        guard let data = defaults.data(forKey: key),
              let values = try? JSONDecoder().decode([Self].self, from: data) else { return [] }
        return values.filter(\.isValid)
    }

    static func store(_ values: [Self], in defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(values.filter(\.isValid)) { defaults.set(data, forKey: key) }
    }

    func applySpeech(to defaults: UserDefaults) {
        guard isValid else { return }
        defaults.set(spoken, forKey: "speechLocale")
        let current = defaults.string(forKey: "speechRevisionMode").flatMap(RevisionMode.init(rawValue:)) ?? .off
        if let tone {
            defaults.set(tone.rawValue, forKey: "replyTone")
            if current == .off { defaults.set(RevisionMode.local.rawValue, forKey: "speechRevisionMode") }
        } else if current != .off {
            defaults.set(RevisionMode.off.rawValue, forKey: "speechRevisionMode")
            // A hidden fallback from an earlier Standard session must never
            // silently start sending the current user's speech to an account.
            defaults.set(false, forKey: "accountFallback")
        }
    }

    static func speechName(_ id: String) -> String {
        let language = Locale(identifier:id).language
        if language.minimalIdentifier == "zh-HK" || language.languageCode?.identifier == "yue" {
            return LanguageCatalog.exact("yue-HK")?.displayName ?? id
        }
        return RelayUI.displayLocale.localizedString(forIdentifier: id) ?? id
    }

    var title: String {
        let output = LanguageCatalog.exact(reply)?.displayName ?? reply
        let reading = LanguageCatalog.exact(read)?.displayName ?? read
        return Self.speechName(spoken) + " → " + output + "  ·  " + RelayUI.text(tone?.title ?? "Standard translation") +
            "  ·  " + RelayUI.text("Read in") + " " + reading
    }
}

@MainActor
final class WelcomeWindow: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    let window: NSWindow
    private let read = TargetLanguagePicker(title: RelayUI.text("Read in"), identifier: "welcome-read")
    private let reply = TargetLanguagePicker(title: RelayUI.text("Reply in"), identifier: "welcome-reply")
    private let sentence = NSTextField(string: RelayUI.text("Where is the station?"))
    private let result = NSTextField(wrappingLabelWithString: "")
    private let progress = NSProgressIndicator()
    private let favourites = NSPopUpButton()
    private let star = NSButton()
    private let spoken = NSPopUpButton()
    private let tone = NSPopUpButton()
    private let availability = NSTextField(labelWithString: "")
    private var check: Task<Void, Never>?
    private let defaults: UserDefaults
    private let fallback: String
    private var pending: [LanguageCombination] = []
    private var resetting = false
    private var preview: Task<Void, Never>?
    private var attempt = UUID()
    private let saved: (TranslationTargets) -> Void
    private var lastExample = ""
    var cancelled: (() -> Void)?

    init(defaults: UserDefaults = .standard, locales offered: [Locale]? = nil, saved: @escaping (TranslationTargets) -> Void) {
        let locales = offered ?? HoldSpeech.availableLocales
        self.saved = saved
        self.defaults = defaults
        fallback = RelayUI.spokenIdentifier(preferred: Locale.preferredLanguages, available: locales)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 454),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = RelayUI.text("Translation languages")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        let choices = NSStackView(views: [read, reply])
        choices.distribution = .fillEqually
        choices.alignment = .top
        choices.spacing = 18
        read.onChange = { [weak self] in self?.refreshStar() }
        reply.onChange = { [weak self] in self?.changed() }
        sentence.delegate = self
        sentence.setAccessibilityLabel(RelayUI.text("Try a sentence"))
        sentence.setAccessibilityIdentifier("welcome-sentence")
        sentence.lineBreakMode = .byTruncatingTail
        let tryButton = NSButton(title: RelayUI.text("Try a sentence"), target: self, action: #selector(trySentence))
        let saveButton = NSButton(title: RelayUI.text("Save"), target: self, action: #selector(save))
        saveButton.setAccessibilityIdentifier("welcome-save")
        saveButton.keyEquivalent = "\r"
        result.font = .systemFont(ofSize: 14)
        result.isSelectable = true
        result.maximumNumberOfLines = 2
        result.setAccessibilityIdentifier("welcome-result")
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        let sample = NSStackView(views: [sentence, tryButton])
        let actions = NSStackView(views: [progress, result, saveButton])
        saveButton.trailingAnchor.constraint(equalTo: actions.trailingAnchor).isActive = true
        result.setContentHuggingPriority(.defaultLow, for: .horizontal)
        result.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        sentence.setContentHuggingPriority(.defaultLow, for: .horizontal)
        func bind(_ control: NSPopUpButton, _ title: String, _ id: String, _ action: Selector) {
            control.setAccessibilityLabel(RelayUI.text(title))
            control.setAccessibilityIdentifier(id)
            control.lineBreakMode = .byTruncatingTail
            control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            control.setContentHuggingPriority(.defaultLow, for: .horizontal)
            control.target = self; control.action = action
        }
        bind(favourites, "Favourite combinations", "welcome-favourites", #selector(loadFavourite))
        bind(spoken, "I speak", "welcome-spoken", #selector(changed))
        bind(tone, "Reply tone", "welcome-tone", #selector(changed))
        for locale in locales.sorted(by: { LanguageCombination.speechName($0.identifier)
            .localizedStandardCompare(LanguageCombination.speechName($1.identifier)) == .orderedAscending }) {
            addLocale(locale.identifier.replacingOccurrences(of: "_", with: "-"))
        }
        tone.addItem(withTitle: RelayUI.text("Standard translation"))
        for option in ReplyTone.allCases {
            tone.addItem(withTitle: RelayUI.text(option.title))
            tone.lastItem?.representedObject = option.rawValue
        }
        star.setAccessibilityIdentifier("welcome-star")
        star.target = self; star.action = #selector(toggleFavourite); star.bezelStyle = .rounded
        let quick = NSStackView(views: [favourites, star])
        let speakers = NSStackView(views: [NSTextField(labelWithString: RelayUI.text("I speak")), spoken,
                                           NSTextField(labelWithString: RelayUI.text("Reply tone")), tone])
        spoken.widthAnchor.constraint(equalTo: tone.widthAnchor).isActive = true
        availability.setAccessibilityIdentifier("welcome-pair-status")
        let hint = NSTextField(wrappingLabelWithString: RelayUI.text("Switching changes your default languages. App-specific choices take priority."))
        for field in [hint, availability] {
            field.font = .systemFont(ofSize:12); field.textColor = .secondaryLabelColor
        }
        let line = NSBox(); line.boxType = .separator
        let content = window.contentView!
        let rows = [quick, hint, speakers, choices, availability, line, sample, actions] as [NSView]
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -12)
        ] + rows.map { $0.widthAnchor.constraint(equalTo: stack.widthAnchor) })
    }

    func load(_ current: TranslationTargets, spokenOverride: String? = nil) {
        pending = LanguageCombination.favourites(defaults)
        lastExample = ""; sentence.stringValue = ""
        let item = LanguageCombination.current(current, defaults: defaults, fallback: fallback)
        fill(.init(spoken: spokenOverride ?? item.spoken, targets: item.targets, tone: item.tone))
    }

    func show(_ current: TranslationTargets, spokenOverride: String? = nil) {
        load(current, spokenOverride: spokenOverride)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(read.search)
    }

    private func addLocale(_ id: String) {
        spoken.addItem(withTitle: LanguageCombination.speechName(id) + "  ·  " + id)
        spoken.lastItem?.representedObject = id
    }

    // Populate the sample in the selected *source* language. Do not overwrite
    // the user's own text or pretend the UI language tests a different pair.
    private func updateExample(_ id: String) {
        guard sentence.stringValue == lastExample else { return }
        let locale = Locale(identifier: id).language
        let name = Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: [id]).first
        let key = "Where is the station?"
        if let name, Locale(identifier: name).language.languageCode == locale.languageCode,
           let url = Bundle.main.url(forResource: name, withExtension: "lproj"), let bundle = Bundle(url: url) {
            lastExample = bundle.localizedString(forKey: key, value: "", table: "Localizable")
        } else {
            lastExample = locale.languageCode?.identifier == "en" ? key : ""
        }
        sentence.stringValue = lastExample
        sentence.placeholderString = RelayUI.text("Try a sentence") + " · " + LanguageCombination.speechName(id)
    }

    private var selection: LanguageCombination {
        LanguageCombination(spoken: spoken.selectedItem?.representedObject as? String ?? fallback,
            targets: .init(screen: read.valueForSaving, voice: reply.valueForSaving),
            tone: (tone.selectedItem?.representedObject as? String).flatMap(ReplyTone.init(rawValue:)))
    }

    private func fill(_ item: LanguageCombination) {
        resetting = true
        if spoken.indexOfItem(withRepresentedObject: item.spoken) < 0 { addLocale(item.spoken) }
        spoken.selectItem(at: spoken.indexOfItem(withRepresentedObject: item.spoken))
        tone.selectItem(at: item.tone.map { tone.indexOfItem(withRepresentedObject: $0.rawValue) } ?? 0)
        read.reset(to: item.read); reply.reset(to: item.reply)
        resetting = false
        reloadFavourites(); changed()
    }

    private func reloadFavourites() {
        favourites.removeAllItems()
        favourites.addItem(withTitle: RelayUI.text("Favourite combinations"))
        favourites.isEnabled = !pending.isEmpty
        for item in pending {
            favourites.menu?.addItem(withTitle: item.title, action: nil, keyEquivalent: "")
        }
        refreshStar()
    }

    private func refreshStar() {
        guard !resetting else { return }
        let item = selection
        let index = pending.firstIndex(of: item)
        favourites.selectItem(at: (index ?? -1) + 1)
        star.isEnabled = item.isValid
        star.title = index == nil ? "☆  " + RelayUI.text("Add to favourites") : "★  " + RelayUI.text("Remove from favourites")
    }

    @objc private func loadFavourite() {
        let index = favourites.indexOfSelectedItem - 1
        if pending.indices.contains(index) { fill(pending[index]) } else { refreshStar() }
    }

    @objc private func toggleFavourite() {
        let item = selection
        guard item.isValid else { return }
        if let index = pending.firstIndex(of: item) { pending.remove(at: index) }
        else { pending.insert(item, at: 0) }
        reloadFavourites()
    }

    func favouritesItem() -> NSMenuItem? {
        let list = LanguageCombination.favourites(defaults)
        guard !list.isEmpty else { return nil }
        let current = LanguageCombination.current(.init(defaults: defaults), defaults: defaults, fallback: fallback)
        let parent = NSMenuItem(title: RelayUI.text("Favourite combinations"), action: nil, keyEquivalent: "")
        let menu = NSMenu()
        for item in list {
            let row = menu.addItem(withTitle: item.title, action: #selector(switchFavourite(_:)), keyEquivalent: "")
            row.representedObject = item; row.target = self
            row.state = item == current ? .on : .off
        }
        parent.submenu = menu
        return parent
    }

    @objc private func switchFavourite(_ row: NSMenuItem) {
        guard let item = row.representedObject as? LanguageCombination, item.isValid else { return }
        if window.isVisible { fill(item); return }
        item.applySpeech(to: defaults)
        saved(item.targets)
    }

    @objc private func changed() {
        guard !resetting else { return }
        resetPreview(); refreshStar()
        check?.cancel()
        let item = selection
        updateExample(item.spoken)
        availability.stringValue = ""
        check = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            let status = await DraftTranslation.pairStatus(spoken: Locale(identifier: item.spoken),
                                                          target: LanguageCatalog.target(item.reply))
            guard let self, !Task.isCancelled else { return }
            let message: String
            switch status {
            case .installed: message = "On-device translation available"
            case .needsDownload: message = "Download languages in System Settings"
            case .unavailable: message = "No on-device translation for this pair"
            case .sameLanguage: message = "Dictation"
            }
            self.availability.stringValue = RelayUI.text("Reply in") + "  ·  " + RelayUI.text(message)
        }
    }

    func controlTextDidChange(_ notification: Notification) { resetPreview() }

    private func resetPreview() {
        attempt = UUID(); preview?.cancel(); preview = nil
        result.stringValue = ""; progress.stopAnimation(nil)
    }

    @objc private func trySentence() {
        resetPreview()
        let input = sentence.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { window.makeFirstResponder(sentence); return }
        let target = LanguageCatalog.target(reply.valueForSaving)
        let item = selection
        let locale = Locale(identifier: item.spoken)
        let id = attempt
        progress.startAnimation(nil)
        preview = Task { [weak self] in
            let value: String
            do {
                let answer = try await SpeechRevision.render(input, target: target, spoken: locale, previous: nil,
                    mode: item.tone == nil ? .off : .local, allowOrdinaryAccount: false, tone: item.tone ?? .polite)
                value = answer.usedPlainFallback ? RelayUI.text("Standard translation") + " · " + answer.text : answer.text
            }
            catch { value = RelayUI.text("This preview needs a supported, installed language pair.") }
            guard let self, !Task.isCancelled, self.attempt == id else { return }
            self.progress.stopAnimation(nil)
            if self.reply.valueForSaving == target.name && self.sentence.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) == input {
                self.result.stringValue = value
            }
        }
    }

    @objc private func save() {
        let next = selection
        guard next.isValid else { NSSound.beep(); return }
        LanguageCombination.store(pending, in: defaults)
        next.applySpeech(to: defaults)
        check?.cancel(); resetPreview(); window.orderOut(nil); saved(next.targets)
    }

    func windowWillClose(_ notification: Notification) { check?.cancel(); resetPreview(); cancelled?() }
}
