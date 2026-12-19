#!/bin/zsh
# Standalone local diagnostic for Macs with Swift. Does not rebuild or install Lite.
set -eu
app="$HOME/Applications/SayThru Lite.app"
if [[ -L "$app" || ! -d "$app" ]] || ! /usr/bin/codesign --verify --strict --all-architectures "$app"; then
  echo '搵唔到完整嘅 SayThru Lite，未有改動。'
  exit 1
fi
exec /usr/bin/swift - "$@" <<'SWIFT'
import AppKit
import CoreGraphics
let id = "app.saythru.lite"
let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/SayThru Lite.app")
let checkOnly = CommandLine.arguments.contains("--check-only")
func done(_ message: String, code: Int32 = 0) -> Never {
    print(message)
    exit(code)
}
guard Bundle(url: url)?.bundleIdentifier == id else { done("程式識別碼不符，未有改動。", code: 1) }
func running() -> NSRunningApplication? {
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id)
    guard apps.count <= 1, apps.allSatisfy({ $0.bundleURL?.standardizedFileURL.path == url.standardizedFileURL.path }) else {
        done("有其他位置嘅 Lite 正在運行，未有改動。", code: 1)
    }
    return apps.first
}
// Inspect the tap registry only. Never install an event tap or read key events.
func listening(_ app: NSRunningApplication) -> Bool {
    var n: UInt32 = 0
    guard CGGetEventTapList(0, nil, &n) == .success, n > 0 else {
        done("目前未能讀取快捷鍵狀態，未有重開。", code: 1)
    }
    var rows = [CGEventTapInformation](repeating: .init(), count: Int(n))
    guard CGGetEventTapList(n, &rows, &n) == .success else {
        done("未能確認快捷鍵狀態，未有重開。", code: 1)
    }
    return rows.prefix(Int(n)).contains {
        $0.tappingProcess == app.processIdentifier && $0.enabled &&
        ($0.eventsOfInterest & (1 << CGEventType.flagsChanged.rawValue)) != 0
    }
}
let good = "SayThru Lite 快捷鍵監聽已啟動。"
func waitFor(_ seconds: Double, until ready: () -> Bool) -> Bool {
    let end = ProcessInfo.processInfo.systemUptime + seconds
    repeat {
        if ready() { return true }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
    } while ProcessInfo.processInfo.systemUptime < end
    return ready()
}
if let app = running() {
    if listening(app) { done(good + "無需重開。") }
    if checkOnly { done("快捷鍵監聽未啟動。", code: 2) }
    if waitFor(3, until: { listening(app) }) { done(good) }
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = "Lite 嘅快捷鍵未啟動，要重開一次嗎？"
    alert.informativeText = "如果你暫停咗聽寫，請揀取消，再喺咪高峰選單揀「繼續聽寫」。重開會清除 Lite 暫存嘅上一段錄音同文字。"
    alert.addButton(withTitle: "取消")
    alert.addButton(withTitle: "重開 Lite")
    guard alert.runModal() == .alertSecondButtonReturn else { done("已取消。") }
    guard running()?.processIdentifier == app.processIdentifier, !listening(app) else { done("狀態已變，未有重開。") }
    guard app.terminate(), waitFor(6, until: { app.isTerminated }) else {
        done("Lite 未退出，已停止操作。", code: 1)
    }
} else if checkOnly { done("Lite 未開。", code: 2) }
if running() == nil {
    let launch = Process()
    launch.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    launch.arguments = ["-g", url.path]
    try launch.run()
    launch.waitUntilExit()
    guard launch.terminationStatus == 0 else { done("未能打開 Lite。", code: 1) }
}
if waitFor(8, until: { running().map(listening) == true }) { done(good) }
done("快捷鍵仍未啟動。請喺螢幕上方嘅 Lite 咪高峰選單，查看邊一項權限未開。", code: 2)
SWIFT
