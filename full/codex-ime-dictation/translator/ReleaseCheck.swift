import AppKit
import CryptoKit

struct MacRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let browser_download_url: String
        let digest: String?
        let size: Int
        func matches(_ data: Data) -> Bool {
            data.count == size && digest == "sha256:" + SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
        }
    }
    let tag_name: String
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]
    static let repo = "yooyoyoy1234/codex-ime-dictation"
    static let feed = URL(string:"https://api.github.com/repos/" + repo + "/releases?per_page=100")!
    static let current = [6,2,0,17]
    struct Offer {
        let tag: String
        let asset: Asset
        let version: [Int]
    }
    func offer(beta: Bool) -> Offer? {
        guard !draft else { return nil }
        let version: [Int]
        let file: String
        if prerelease {
            guard beta, tag_name.range(of:#"^desktop-beta-[1-9][0-9]{0,4}$"#,options:.regularExpression) != nil,
                  let number = Int(tag_name.dropFirst("desktop-beta-".count)) else { return nil }
            version = [6,2,0,number]
            file = "Codex-IME-Dictation-Beta-\(number)-Mac.zip"
        } else {
            guard tag_name.range(of:#"^desktop-[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$"#, options:.regularExpression) != nil else { return nil }
            let value = tag_name.dropFirst("desktop-".count)
            version = value.split(separator:".").compactMap { Int($0) } + [Int.max]
            file = "Codex-IME-Dictation-\(value)-Mac.zip"
        }
        let url = "https://github.com/" + Self.repo + "/releases/download/" + tag_name + "/" + file
        guard version.count == 4, Self.current.lexicographicallyPrecedes(version),
              let asset = assets.first(where:{$0.name == file}), asset.browser_download_url == url,
              asset.size > 0, asset.size <= 128*1024*1024,
              asset.digest?.range(of:#"^sha256:[0-9a-f]{64}$"#,options:.regularExpression) != nil else { return nil }
        return Offer(tag:tag_name,asset:asset,version:version)
    }
    static func latest(_ data: Data, beta: Bool) throws -> Offer? {
        try JSONDecoder().decode([MacRelease].self,from:data).compactMap{$0.offer(beta:beta)}
            .max { $0.version.lexicographicallyPrecedes($1.version) }
    }
}

// Only GitHub's public API and release CDN. No authentication, settings or
// transcripts. Never execute a downloaded file or launch an installer.
private final class GitHubOnly: NSObject, URLSessionTaskDelegate {
    static func allows(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil, let host = url.host else { return false }
        return ["api.github.com","github.com","release-assets.githubusercontent.com","objects.githubusercontent.com"].contains(host)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(Self.allows(request.url) ? request : nil)
    }
}

@MainActor final class ReleaseCheck: NSObject {
    private let defaults = UserDefaults.standard
    private var automatic: Bool { defaults.bool(forKey:"automaticReleaseCheck") }
    private var beta: Bool { defaults.bool(forKey:"includeBetaReleases") }
    private var offer: MacRelease.Offer?
    private var message = ""
    private var timer: Timer?
    private var work: Task<Void,Never>?
    private let changed: () -> Void
    init(changed: @escaping () -> Void) { self.changed = changed; super.init() }
    func menu() -> NSMenuItem {
        let item = NSMenuItem(title:RelayUI.text("Updates") + (offer == nil ? "" : " •"), action:nil,keyEquivalent:"")
        let menu = NSMenu(); item.submenu = menu; menu.autoenablesItems = false
        func row(_ name: String, _ action: Selector, _ selected: Bool = false) {
            let option = menu.addItem(withTitle:RelayUI.text(name),action:action,keyEquivalent:"")
            option.state = selected ? .on : .off; option.target = self
        }
        row("Check daily",#selector(toggleAutomatic),automatic)
        row("Include beta releases",#selector(toggleBeta),beta)
        menu.addItem(.separator())
        row("Check now",#selector(checkNow))
        menu.items.last?.isEnabled = work == nil
        if !message.isEmpty { menu.addItem(withTitle:message,action:nil,keyEquivalent:"").isEnabled = false }
        if let offer {
            row(RelayUI.text("Download verified ZIP") + " · " + offer.tag,#selector(download))
            menu.items.last?.isEnabled = work == nil
        }
        return item
    }
    func start() {
        timer?.invalidate()
        guard automatic else { return }
        daily()
        timer = Timer.scheduledTimer(withTimeInterval:3600,repeats:true) { [weak self] _ in
            Task { @MainActor in self?.daily() }
        }
    }
    private func daily() {
        let last = defaults.object(forKey:"releaseLastCheck") as? Date ?? .distantPast
        if automatic && Date().timeIntervalSince(last) >= 86400 { checkNow() }
    }
    @objc private func toggleAutomatic() {
        defaults.set(!automatic, forKey:"automaticReleaseCheck")
        if !automatic { work?.cancel(); message = "" }
        start(); changed()
    }
    @objc private func toggleBeta() {
        defaults.set(!beta, forKey:"includeBetaReleases")
        offer = nil; message = ""; work?.cancel()
        defaults.removeObject(forKey:"releaseLastCheck"); changed()
    }
    private func fetch(_ url: URL, limit: Int) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false; config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 90
        let session = URLSession(configuration:config,delegate:GitHubOnly(),delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        let (file,response) = try await session.download(from:url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              GitHubOnly.allows(http.url), (try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max) <= limit
        else { throw URLError(.badServerResponse) }
        return try Data(contentsOf:file)
    }
    @objc private func checkNow() {
        guard work == nil else { return }
        message = RelayUI.text("Checking…")
        work = Task {
            defer { work = nil; changed() }
            do {
                let data = try await fetch(MacRelease.feed,limit:8*1024*1024)
                try Task.checkCancellation()
                offer = try MacRelease.latest(data,beta:beta)
                defaults.set(Date(),forKey:"releaseLastCheck")
                message = offer == nil ? RelayUI.text("No newer verified package") : ""
            } catch { if !Task.isCancelled { message = RelayUI.text("Update check failed") } }
        }
        changed()
    }
    @objc private func download() {
        guard work == nil, let asset = offer?.asset, let url = URL(string:asset.browser_download_url) else { return }
        message = RelayUI.text("Downloading…")
        work = Task {
            defer { work = nil; changed() }
            do {
                let data = try await fetch(url,limit:asset.size)
                try Task.checkCancellation()
                guard asset.matches(data) else { throw URLError(.cannotDecodeContentData) }
                let panel = NSSavePanel()
                panel.nameFieldStringValue = asset.name
                guard panel.runModal() == .OK, let file = panel.url else { message = ""; return }
                try data.write(to:file,options:.withoutOverwriting)
                message = RelayUI.text("Verified SHA-256")
                NSWorkspace.shared.activateFileViewerSelecting([file])
            } catch { if !Task.isCancelled { message = RelayUI.text("Download or verification failed") } }
        }
        changed()
    }
}
