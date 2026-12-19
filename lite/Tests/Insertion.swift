import AppKit
@main enum Insertion {
  @MainActor static func main() async throws {
    let folder=URL(fileURLWithPath:CommandLine.arguments[1])
    let pid=pid_t(CommandLine.arguments[2])!
    func stage(_ next:String) {try! next.write(to:folder.appendingPathComponent("stage"),atomically:true,encoding:.utf8)}
    defer {stage("exit")}
    func wait() async throws {try await Task.sleep(nanoseconds:320_000_000)}
    func check(_ a:String,_ b:String="") throws {
      let data=try Data(contentsOf:folder.appendingPathComponent("out"))
      let actual=try JSONDecoder().decode([String].self,from:data)
      precondition(actual == [a,b,""],"Wrong fixture state: \(actual)")
    }
    let board = NSPasteboard.general
    let text="廣東話測試123🙂"
    try check("")
    let dest=try DraftDestination.capture(expectedPID:pid)
    print("first",try await dest.deliverInPlace(text));try await wait();try check(text)
    precondition(dest.usedPasteCommand, "A writable field must use Paste on the first attempt")
    precondition(board.string(forType:.string) == text)
    let copied = board.changeCount
    do {_ = try await dest.deliverInPlace(text);fatalError()} catch DraftDestination.DeliveryError.unconfirmed {}
    precondition(board.changeCount == copied)
    let direct=try DraftDestination.capture(expectedPID:pid)
    print("direct",try await direct.deliverInPlace("ABC",preferDirect:true));try await wait()
    try check(text+"ABC")
    let paste=try DraftDestination.capture(expectedPID:pid)
    let suffix = "貼上一次"
    print("paste",try await paste.copyAndPaste(suffix));try await wait()
    precondition(paste.usedPasteCommand, "Edit menu command was unavailable")
    let expected=text+"ABC"+suffix
    try check(expected)
    precondition(board.string(forType:.string) == suffix)
    let afterPaste = board.changeCount
    let target=try DraftDestination.capture(expectedPID:pid)
    stage("switch");try await wait()
    do {_ = try await target.deliverInPlace("wrong");fatalError()} catch DraftDestination.DeliveryError.focusChanged {}
    try check(expected)
    stage("selected");try await wait()
    do {_ = try DraftDestination.capture(expectedPID:pid);fatalError()} catch DraftDestination.DeliveryError.selectedText {}
    stage("secure");try await wait()
    do {_ = try DraftDestination.capture(expectedPID:pid);fatalError()} catch DraftDestination.DeliveryError.noEditor {}
    try check(expected,"keep")
    precondition(board.changeCount == afterPaste)
    print("PASS local copy, native insertion, Cmd+V, no duplicate, new focus, selected text, password guard")
  }
}
