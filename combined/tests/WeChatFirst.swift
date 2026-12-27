import AppKit
@main enum WeChatFirst {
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
        let pid=child.processIdentifier
        func change(_ step:String) async throws {
            try step.write(to:folder.appendingPathComponent("stage"), atomically:true, encoding:.utf8)
            for _ in 0..<60 {
                if try snapshot().last == step {
                    try await wait(65)
                    return
                }
                try await wait(25)
            }
            print("Fixture did not switch to", step)
            exit(74)
        }
        defer { try? "exit".write(to: folder.appendingPathComponent("stage"), atomically:true, encoding:.utf8) }
        func wait(_ time:Int) async throws { try await Task.sleep(for:.milliseconds(time)) }
        func snapshot() throws -> [String] {
            try JSONDecoder().decode([String].self,from:Data(contentsOf:folder.appendingPathComponent("state")))
        }
        func capture(line: Int = #line) throws -> DraftDestination {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                print("Fixture lost focus at line", line)
                exit(74)
            }
            do { return try DraftDestination.capture(expectedPID:pid,board:board) }
            catch {
                print("Capture refused at line", line, error)
                throw error
            }
        }
        func check(_ expected:String, _ attempts:Int) throws {
            let values=try snapshot()
            guard values.prefix(5).elementsEqual(["","","",expected,String(attempts)]) else {
               print("Mismatch in isolated editor",values[4]); exit(2)
            }
        }
        for _ in 0..<40 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
               FileManager.default.fileExists(atPath:folder.appendingPathComponent("state").path) {break}
            try await wait(120)
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {print("test window not ready");exit(74)}
        let first=try capture()
        precondition(first.hasTextAnchor)
        try await change("opaque")
        var expected=""
        for i in 1...2 {
            let target=try capture()
            guard !target.hasTextAnchor else {exit(21)}
            let text="本機模擬 ABC👋 "+String(i)
            let result=try await target.deliverInPlace(text,keepCopy:true)
            try await wait(160)
            expected+=text
            try check(expected,i)
            precondition(target.usedPasteCommand && !target.usedDirectInput && result == .dispatched)
            do { _=try await target.deliverInPlace("repeat"); exit(3) } catch DraftDestination.DeliveryError.unconfirmed {}
            try check(expected,i)
            print("PASS automatic menu paste",i,"exactly once, no manual action, no blind typing")
            fflush(stdout)
        }
        print("Checking field switch"); fflush(stdout)
        let moved=try capture()
        try await change("second")
        do { _=try await moved.deliverInPlace("wrong field"); exit(4) } catch DraftDestination.DeliveryError.focusChanged {}
        try check(expected,2)
        print("PASS changed field refused")
        try await change("opaque")
        let conflict=try capture()
        try DraftDestination.copyDraft("new",to:board)
        do { _=try await conflict.deliverInPlace("conflict"); exit(5) } catch DraftDestination.DeliveryError.clipboardBusy {}
        try check(expected,2)
        print("PASS newer clipboard untouched")
        let noCopy=try capture()
        do { _=try await noCopy.deliverInPlace("no copy",keepCopy:false); exit(6) } catch DraftDestination.DeliveryError.focusChanged {}
        try check(expected,2)
        print("PASS clipboard opt out respected")
        try await change("disable")
        let disabled=try capture()
        do { _=try await disabled.deliverInPlace("disabled"); exit(7) } catch DraftDestination.DeliveryError.noEditor {}
        try check(expected,2)
        print("PASS disabled Paste refused")
        try await change("password")
        do { _=try capture(); exit(8) } catch DraftDestination.DeliveryError.noEditor {}
        try check(expected,2)
        print("PASS secure input refused")
    }
}
