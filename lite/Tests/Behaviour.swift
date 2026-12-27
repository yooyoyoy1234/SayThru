import AppKit

@main enum Behaviour {
  @MainActor static func main() async throws {
    var log:[String]=[]
    let tap=RightHandShortcut(onDown:{log.append("unexpected")}, onUp:{log.append("finish")},
      onCancel:{log.append("cancel")},onScreen:{log.append("unexpected")})
    tap.onExtraOriginal={log.append("start");return true}
    for key in LiteKey.allCases {precondition(key.binding.issue == nil)}
    tap.configure(LiteKey.leftOption.binding)
    let opt=CGEventFlags.maskAlternate.rawValue
    let left=opt | 0x20, right=opt | 0x40
    func flags(_ value:UInt64){tap.handleGestureEvent(.flagsChanged,flags:value)}
    func delay() async throws {try await Task.sleep(nanoseconds:410_000_000)}
    flags(left);flags(0);try await delay();precondition(log.isEmpty)
    flags(right);try await delay();flags(0);precondition(log.isEmpty)
    flags(left);flags(left | 1 | CGEventFlags.maskControl.rawValue);flags(left);try await delay()
    flags(0);precondition(log.isEmpty)
    flags(right | 0x10 | CGEventFlags.maskCommand.rawValue);try await delay();flags(0);precondition(log.isEmpty)
    flags(left);try await delay();flags(left);flags(0);flags(0)
    precondition(log==["start","finish"])
    flags(left);try await delay();tap.handleGestureEvent(.keyDown, flags:left);flags(0)
    precondition(log==["start","finish","start","cancel"])
    print("PASS left hold, release once, tap, right Option, screen and translation shortcuts, interrupt")
    log.removeAll()
    tap.configure(LiteKey.rightCommand.binding)
    let cmd=CGEventFlags.maskCommand.rawValue | RightHandShortcutState.rightCommand
    flags(cmd);flags(0);try await delay()
    flags(right);try await delay();flags(0)
    flags(cmd | right);try await delay();flags(0)
    precondition(log.isEmpty)
    flags(cmd);try await delay();flags(cmd);try await delay()
    precondition(log==["start"])
    flags(0);flags(0)
    precondition(log==["start","finish"])
    print("PASS right Command hold, single release, no overlap with Codex or translation")
    var m=LiteMemory()
    m.store("請試吓\nABC\r\n你好🙂\t",now:0)
    precondition(m.current(3)?.text=="請試吓 ABC 你好🙂")
    m.record("app1",direct:false,confirmed:false)
    precondition(m.route(for:"app1",retry:true) == .direct)
    precondition(m.route(for:"app1",retry:false) == .automatic)
    m.record("app1",direct:true,confirmed:true)
    precondition(m.route(for:"app1",retry:false) == .direct)
    precondition(m.route(for:"app2",retry:false) == .automatic)
    precondition(m.current(300)==nil)
    m.store("second",now:301);m.clear();precondition(m.current(302)==nil)
    m.store("first", now:302)
    m.record("opaque",direct:false,confirmed:false)
    precondition(m.route(for:"opaque",retry:true) == .direct)
    m.record("opaque",direct:true,confirmed:false,inPlaceRetry:true)
    m.store("next",now:303)
    precondition(m.route(for:"opaque",retry:false) == .direct)
    precondition(m.route(for:"other",retry:false) == .automatic)
    m.record("opaque",direct:true,confirmed:false)
    precondition(m.route(for:"opaque",retry:true) == .automatic)
    m.record("opaque",direct:false,confirmed:false,inPlaceRetry:true)
    m.store("third",now:304)
    precondition(m.route(for:"opaque",retry:false) == .automatic)
    print("PASS unverified in-place retry selects next method per app, reversible")
    print("PASS single-line text, retry, routing, five-minute expiry and forget")
  }
}
