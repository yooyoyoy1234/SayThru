// Compiled in the same file as Lite to exercise the real nonactivating panel.

extension Lite {
    func verifyPanel(_ pid:pid_t, _ folder:URL, _ board:NSPasteboard) async throws {
        let app = "local.saythru.tests.generic"
        let target = try DraftDestination.capture(expectedPID:pid,board:board)
        let text = "SayThru 53 廣東話 ABC 123"
        remember(text)
        state = .working
        await insert(target,app:app,retry:false,ticket:generation)
        func wait(_ ms:Int) async throws { try await Task.sleep(for:.milliseconds(ms)) }
        func check(_ expected:String, _ n:Int) throws {
            let data = try Data(contentsOf:folder.appendingPathComponent("state"))
            let fields = try JSONDecoder().decode([String].self,from:data)
            precondition(fields[0] == expected && fields[1] == "" && fields[2] == "" && fields[4] == String(n))
        }
        try await wait(200)
        try check("",1)
        let popup = panel.panel
        precondition(popup.isVisible && !popup.isKeyWindow && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid)
        func buttons(_ v:NSView)->[NSButton] {
            if let button=v as? NSButton {return [button]}
            return v.subviews.flatMap(buttons)
        }
        let options = buttons(popup.contentView!)
        print("panel:",options.map(\.title));fflush(stdout)
        precondition(options.map(\.title) == ["原位補貼","複製"])
        options[0].performClick(nil)
        await job?.value
        try await wait(300)
        try check(text,1)
        precondition(NSWorkspace.shared.frontmostApplication?.processIdentifier == pid)
        let known = memory.route(for:app,retry:false)
        print("PASS one panel action inserted, no focus change. Next verified route:",known)
        precondition(known == .direct)
        do {
            let next = try DraftDestination.capture(expectedPID:pid,board:board)
            remember("Second")
            state = .working
            await insert(next,app:app,retry:false,ticket:generation)
            try await wait(250)
            try check(text+"Second",1)
            print("PASS subsequent utterance used the verified method on first attempt")
        }
        panel.hide()
        forget()
    }
}

@main enum PanelTest {
    @MainActor static func main() async throws {
        guard AXIsProcessTrusted() else {exit(77)}
        NSApplication.shared.setActivationPolicy(.prohibited)
        let folder=URL(fileURLWithPath:CommandLine.arguments[1])
        let board=NSPasteboard.withUniqueName()
        defer {board.releaseGlobally()}
        let child=Process()
        child.executableURL=folder.appendingPathComponent("Editor.app/Contents/MacOS/Editor")
        child.arguments=[folder.path,board.name.rawValue]
        try child.run()
        defer { try? "exit".write(to:folder.appendingPathComponent("stage"),atomically:true,encoding:.utf8) }
        for _ in 0..<35 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == child.processIdentifier,
               FileManager.default.fileExists(atPath:folder.appendingPathComponent("state").path) {break}
            try await Task.sleep(for:.milliseconds(160))
        }
        let lite=Lite()
        try await lite.verifyPanel(child.processIdentifier, folder, board)
    }
}
