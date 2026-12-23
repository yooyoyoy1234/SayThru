import AppKit

enum RelayUI {
    static let displayLocale = Locale(identifier: Locale.preferredLanguages.first ?? Locale.current.identifier)

    static func text(_ english: String) -> String {
        Bundle.main.localizedString(forKey: english, value: english, table: "Localizable")
    }

    static func defaultTarget(for locale: Locale) -> String {
        let lang = locale.language
        guard let code = lang.languageCode?.identifier else { return "en" }
        if code == "zh" { return lang.script?.identifier == "Hant" ? "zh-Hant" : "zh-Hans" }
        if code == "yue", lang.script?.identifier != "Hans" { return "yue-HK" }
        return code
    }

    static func spokenIdentifier(preferred: [String], available: [Locale]) -> String {
        for id in preferred {
            let requested = Locale(identifier: id).language
            let language = requested.languageCode?.identifier
            if language == "yue", let hk = available.first(where: { $0.language.minimalIdentifier == "zh-HK" }) {
                return hk.identifier
            }
            if let best = available.first(where: { $0.language.maximalIdentifier == requested.maximalIdentifier })
                ?? available.first(where: { $0.language.languageCode == requested.languageCode && $0.language.script == requested.script })
                ?? available.first(where: { $0.language.languageCode == requested.languageCode }) {
                return best.identifier
            }
        }
        return available.first(where: { $0.language.minimalIdentifier == "en" })?.identifier ?? available.first?.identifier ?? "en-US"
    }
}

struct TranslationTargets: Equatable {
    var screen: String
    var voice: String

    var isValid: Bool {
        [screen, voice].allSatisfy {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.utf8.count <= 256 &&
            !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        }
    }
}

extension TranslationTargets {
    init(defaults: UserDefaults, locale: Locale = RelayUI.displayLocale) {
        let saved = defaults.string(forKey: "targetLanguage")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        screen = saved.isEmpty ? RelayUI.defaultTarget(for: locale) : saved
        let spoken = defaults.string(forKey: "voiceTargetLanguage")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        voice = spoken.isEmpty ? screen : spoken
    }

    func save(to defaults: UserDefaults) {
        // Pin the voice choice before changing the setting shared by older versions.
        defaults.set(voice, forKey: "voiceTargetLanguage")
        defaults.set(screen, forKey: "targetLanguage")
    }
}

enum LanguageCatalog {
    struct Entry {
        let name: String
        let code: String
        let english: String
        let terms: Set<String>
        let displayName: String

        var title: String {
            let label = displayName
            let display = label.hasSuffix("[\(code)]") ? label : "\(label) [\(code)]"
            return english.isEmpty || display.contains(english) ? display : "\(display)　·　\(english)"
        }

        func rank(for query: String) -> Int? {
            if code.lowercased() == query { return 0 }
            if terms.contains(query) { return 1 }
            if terms.contains(where: { $0.hasPrefix(query) }) { return 2 }
            if terms.contains(where: { $0.contains(query) }) { return 3 }
            return nil
        }
    }

    private static let hongKong = Locale(identifier: "zh-HK")
    private static let mainland = Locale(identifier: "zh-Hans")
    private static let english = Locale(identifier: "en")
    private static let featured: [(String, String, [String])] = [
        ("English（英文）", "en", ["英文", "英語"]),
        ("繁體中文（書面語）", "zh-Hant", ["繁體中文", "繁體", "繁中", "繁体中文", "書面語", "Traditional Chinese"]),
        ("粵語（香港）", "yue-HK", ["粵語", "粤语", "廣東話", "广东话", "Cantonese"]),
        ("简体中文", "zh-Hans", ["簡體中文", "簡體", "簡中", "普通話", "普通话", "Mandarin", "Simplified Chinese"]),
        ("日本語（日文）", "ja", ["日文", "日語", "日语", "日本語"]),
        ("한국어（韓文）", "ko", ["韓文", "韓語", "韩文", "韩语"]),
        ("Français（法文）", "fr", ["法文", "法語", "法语"]),
        ("Español（西班牙文）", "es", ["西班牙文", "西班牙語", "西语"]),
        ("ไทย（泰文）", "th", ["泰語","泰文","泰语"]),
        ("Tiếng Việt（越南文）", "vi", ["越南語","越南文","越南语","越語"]),
        ("Bahasa Indonesia（印尼文）", "id", ["印尼語","印尼文","印尼语","印度尼西亞語"]),
        ("Bahasa Melayu（馬來文）", "ms", ["馬來語","馬來文","马来语","馬拉文"]),
        ("Filipino（菲律賓語）", "fil", ["菲律賓語","菲律賓文","菲律宾语","菲語","菲文"]),
        ("हिन्दी（印地語）", "hi", ["印地語","印地文","印地语"])
    ]

    static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: english)
    }

    private static func entry(name: String, code: String, aliases: [String]) -> Entry {
        let englishName = english.localizedString(forIdentifier: code) ?? ""
        let nativeName = Locale(identifier: code).localizedString(forIdentifier: code) ?? ""
        let chineseNames = [hongKong, mainland].compactMap { $0.localizedString(forIdentifier: code) }
        let localName = RelayUI.displayLocale.localizedString(forIdentifier: code) ?? ""
        var names = [name, code, englishName, nativeName, localName] + chineseNames + aliases
        // Prior versions stored the full generated name. Keep it searchable when a
        // language moves into the featured list.
        names += (chineseNames + [englishName, nativeName]).filter { !$0.isEmpty }.map { "\($0) [\(code)]" }
        for term in chineseNames where term.hasSuffix("文") || term.hasSuffix("語") || term.hasSuffix("语") {
            let stem = String(term.dropLast())
            names += [stem + "文", stem + "語", stem + "语"]
        }
        let language = RelayUI.displayLocale.language
        let hongKongLabels = language.languageCode?.identifier == "zh" && language.region?.identifier == "HK"
        let display = hongKongLabels || localName.isEmpty ? name : localName
        return Entry(name: name, code: code, english: englishName, terms: Set(names.map(normalized).filter { !$0.isEmpty }), displayName: display)
    }

    private static let entries: [Entry] = {
        let first = featured.map { entry(name: $0.0, code: $0.1, aliases: $0.2) }
        let known = Set(first.map(\.code))
        let others = Locale.LanguageCode.isoLanguageCodes.compactMap { language -> Entry? in
            let code = language.identifier
            guard !known.contains(code) else { return nil }
            let name = [hongKong, english, Locale(identifier: code)].lazy
                .compactMap { $0.localizedString(forLanguageCode: code) }
                .first { !$0.isEmpty && $0 != code }
            return entry(name: name.map { "\($0) [\(code)]" } ?? code, code: code, aliases: [])
        }
        return first + others.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }()

    static func matches(_ text: String) -> [Entry] {
        let query = normalized(text)
        guard !query.isEmpty else { return entries }
        var ranked = [[Entry]](repeating: [], count: 4)
        for item in entries {
            if let rank = item.rank(for: query) { ranked[rank].append(item) }
        }
        return ranked.flatMap { $0 }
    }

    private static let aliases: [String: Int] = {
        var index = [String: Int]()
        for (position, entry) in entries.enumerated() {
            for term in entry.terms where index[term] == nil { index[term] = position }
        }
        // Explicit language identifiers always win over a translated alias.
        for (position, entry) in entries.enumerated() { index[entry.code.lowercased()] = position }
        return index
    }()

    static func exact(_ text: String) -> Entry? {
        let query = normalized(text)
        guard !query.isEmpty, let index = aliases[query] else { return nil }
        return entries[index]
    }

    static func target(_ name: String) -> LanguageChoice {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return LanguageChoice(name: value, code: exact(value)?.code)
    }
}

@MainActor
private final class LanguageResultsTable: NSTableView {
    var onClick: ((Int) -> Void)?

    override func mouseDown(with event: NSEvent) {
        let pressedRow = row(at: convert(event.locationInWindow, from: nil))
        super.mouseDown(with: event)
        guard event.clickCount == 1, pressedRow >= 0 else { return }
        if let release = NSApp.currentEvent, release.type == .leftMouseUp,
           row(at: convert(release.locationInWindow, from: nil)) != pressedRow { return }
        onClick?(pressedRow)
    }
}

@MainActor
final class TargetLanguagePicker: NSStackView, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private struct Row {
        let title: String
        let value: String
    }

    let search = NSSearchField()
    private let selection = NSTextField(labelWithString: "")
    private let list = LanguageResultsTable()
    private let scroll = NSScrollView()
    private var rows = [Row]()
    private var chosen = ""
    private let title: String
    var onChange: (() -> Void)?
    private(set) var valueForSaving = "" {
        didSet {
            guard oldValue != valueForSaving else { return }
            selection.stringValue = title + "　" + (LanguageCatalog.exact(valueForSaving)?.displayName ?? valueForSaving)
            selection.toolTip = selection.stringValue
            onChange?()
        }
    }

    init(title: String = "譯做", identifier: String = "target-language") {
        self.title = title
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 6
        selection.lineBreakMode = .byTruncatingTail
        selection.font = .systemFont(ofSize: 13, weight: .semibold)
        selection.setAccessibilityIdentifier(identifier + "-selection")
        search.placeholderString = RelayUI.text("Search languages")
        search.setAccessibilityLabel(title + " · " + RelayUI.text("Search languages"))
        search.setAccessibilityIdentifier(identifier + "-search")
        search.delegate = self

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("language"))
        column.resizingMask = .autoresizingMask
        list.addTableColumn(column)
        list.headerView = nil
        list.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        list.rowSizeStyle = .default
        list.dataSource = self
        list.delegate = self
        list.onClick = { [weak self] row in self?.choose(row) }
        list.setAccessibilityLabel(title)
        scroll.documentView = list
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.scrollerStyle = .legacy
        scroll.autohidesScrollers = false

        for view in [selection, search, scroll] as [NSView] {
            addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
        scroll.heightAnchor.constraint(equalToConstant: 136).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("Use init()") }

    func reset(to value: String) {
        chosen = value
        search.stringValue = ""
        filter()
    }

    func controlTextDidChange(_ notification: Notification) { filter() }
    func searchFieldDidEndSearching(_ sender: NSSearchField) { if sender.stringValue.isEmpty { filter() } }

    private func filter() {
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = LanguageCatalog.matches(query)
        rows = matches.map { Row(title: $0.title, value: $0.name) }
        var selectedIndex = 0
        if query.isEmpty {
            if let entry = LanguageCatalog.exact(chosen),
               let index = matches.firstIndex(where: { $0.code == entry.code }) {
                selectedIndex = index
            } else if !chosen.isEmpty {
                rows.insert(Row(title: chosen, value: chosen), at: 0)
            }
        } else if LanguageCatalog.exact(query) == nil {
            rows.append(Row(title: String(format: RelayUI.text("Use “%@”"), query), value: query))
        }
        list.reloadData()
        if rows.indices.contains(selectedIndex) { select(selectedIndex) }
        valueForSaving = query.isEmpty ? chosen : (rows.first?.value ?? query)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if rows.indices.contains(list.selectedRow) { valueForSaving = rows[list.selectedRow].value }
    }

    private func select(_ row: Int) {
        list.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        list.scrollRowToVisible(row)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("language-label")
        let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTextField
            ?? NSTextField(labelWithString: "")
        cell.identifier = identifier
        let fullTitle = rows[row].title
        let short = fullTitle.components(separatedBy:"　·　").first ?? fullTitle
        let width = (fullTitle as NSString).size(withAttributes:[.font:cell.font ?? NSFont.systemFont(ofSize:13)]).width
        cell.stringValue = width > (tableColumn?.width ?? tableView.bounds.width) - 12 ? short : fullTitle
        cell.toolTip = rows[row].title
        cell.lineBreakMode = .byTruncatingTail
        return cell
    }

    private func choose(_ row: Int) {
        guard rows.indices.contains(row) else { return }
        let name = rows[row].value
        reset(to: name)
        window?.makeFirstResponder(search)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard !textView.hasMarkedText(), !rows.isEmpty else { return false }
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            select(min(list.selectedRow + 1, rows.count - 1))
        case #selector(NSResponder.moveUp(_:)):
            select(max(list.selectedRow - 1, 0))
        case #selector(NSResponder.insertNewline(_:)):
            guard !search.stringValue.isEmpty || valueForSaving != chosen else { return false }
            if rows.indices.contains(list.selectedRow) { choose(list.selectedRow) }
        case #selector(NSResponder.cancelOperation(_:)):
            guard !search.stringValue.isEmpty || valueForSaving != chosen else { return false }
            reset(to: chosen)
        default:
            return false
        }
        return true
    }
}
