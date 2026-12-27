import AppKit

@main enum GenericInput {
    @MainActor static func main() async throws {
        guard AXIsProcessTrusted() else { print("Requires existing Accessibility permission"); exit(77) }
        _ = NSApplication.shared
        let folder = URL(fileURLWithPath:CommandLine.arguments[1])
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let child = Process()
        child.executableURL = folder.appendingPathComponent("Editor.app/Contents/MacOS/Editor")
        child.arguments = [folder.path,board.name.rawValue]
        try child.run()
        let pid = child.processIdentifier
        let state = folder.appendingPathComponent("state")
        func change(_ stage:String) throws {
            try stage.write(to:folder.appendingPathComponent("stage"),atomically:true,encoding:.utf8)
        }
        defer { try? change("exit") }
        func wait(_ ms:Int = 270) async throws { try await Task.sleep(for:.milliseconds(ms)) }
        for _ in 0..<35 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
               FileManager.default.fileExists(atPath:state.path) { break }
            try await wait(125)
        }
        func snapshot() throws -> [String] { try JSONDecoder().decode([String].self, from:Data(contentsOf:state)) }
        func verify(_ first:String, _ accepted:String, _ count:Int) throws {
            let actual = try snapshot()
            precondition(actual.prefix(5).elementsEqual([first,"","",accepted,String(count)]), "Fixture state mismatch")
        }
        func capture() throws -> DraftDestination { try DraftDestination.capture(expectedPID:pid, board:board) }
        let line = "通用聽寫 ABC 123🙂"
        let original = try capture()
        let result = try await original.deliverInPlace(line)
        precondition(result != .verified && original.usedPasteCommand)
        try await wait()
        try verify("","",1)
        precondition(original.armInPlaceRetry())
        let retry = try original.retryInPlace()
        _ = try await retry.deliverInPlace(line, preferDirect:true)
        try await wait()
        try verify(line,"",1)
        do { _ = try original.retryInPlace(); fatalError("Second retry allowed") }
        catch DraftDestination.DeliveryError.focusChanged {}
        print("PASS dropped Paste, one explicit direct insertion, duplicate blocked")
        let previous = try capture()
        _ = try await previous.deliverInPlace("Skipped")
        precondition(previous.armInPlaceRetry())
        try change("second"); try await wait()
        do { _ = try previous.retryInPlace(); fatalError("Retargeted a retry") }
        catch DraftDestination.DeliveryError.focusChanged {}
        let occupied = try capture()
        try DraftDestination.copyDraft("New item", to:board)
        do { _ = try await occupied.deliverInPlace(line); fatalError("Overwrote a newer copy") }
        catch DraftDestination.DeliveryError.clipboardBusy {}
        try verify(line,"",2)
        print("PASS moved focus, clipboard conflict")
        try change("opaque"); try await wait()
        let custom = try capture()
        do { _ = try await custom.deliverInPlace(line); fatalError("Auto-typed into an unknown view") }
        catch DraftDestination.DeliveryError.focusChanged {}
        try verify(line,"",2)
        precondition(custom.armInPlaceRetry())
        let manual = try custom.retryInPlace()
        _ = try await manual.deliverInPlace(line,preferDirect:true)
        try await wait()
        try verify(line,line,3)
        precondition(manual.usedPasteCommand && !manual.usedDirectInput)
        print("PASS opaque view, explicit menu Paste only")
        try change("disable"); try await wait()
        let disabled = try DraftDestination.capture(expectedPID:pid, board:board, manualPaste:true)
        do { _ = try await disabled.deliverInPlace(line); fatalError("Disabled Paste allowed") }
        catch DraftDestination.DeliveryError.noEditor {}
        try verify(line,line,3)
        let delayed = try capture()
        try change("web"); try await wait()
        _ = try await delayed.deliverInPlace("Web")
        try await wait()
        try verify(line,line+"Web",4)
        print("PASS disabled Paste, delayed web editor")
        try change("password"); try await wait()
        do { _ = try capture(); fatalError("Secure input allowed") }
        catch DraftDestination.DeliveryError.noEditor {}
        try verify(line,line+"Web",4)
        print("PASS protected field refused")
    }
}
