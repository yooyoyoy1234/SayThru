import AppKit
// Private fixture window. Contains only synthetic text, receives no Return event.
@main enum Editor {
  @MainActor static func main() {
    let app=NSApplication.shared
    app.setActivationPolicy(.regular)
    let bar = NSMenu()
    let appItem = bar.addItem(withTitle:"Fixture", action:nil, keyEquivalent:"")
    appItem.submenu = NSMenu()
    let edit = bar.addItem(withTitle:"Edit", action:nil, keyEquivalent:"")
    edit.submenu = NSMenu(title:"Edit")
    edit.submenu?.addItem(withTitle:"Copy", action:NSSelectorFromString("copy:"), keyEquivalent:"c")
    edit.submenu?.addItem(withTitle:"Paste", action:NSSelectorFromString("paste:"), keyEquivalent:"v")
    app.mainMenu = bar
    let w=NSWindow(contentRect:NSRect(x:200,y:160,width:460,height:190), styleMask:[.titled],backing:.buffered,defer:false)
    w.title="SayThru Lite · Test"
    let a=NSTextField(frame:NSRect(x:20,y:128,width:420,height:32))
    let b=NSTextField(frame:NSRect(x:20,y:76,width:420,height:32))
    let secure=NSSecureTextField(frame:NSRect(x:20,y:24,width:420,height:32))
    for e in [a,b,secure]{w.contentView!.addSubview(e)}
    w.makeKeyAndOrderFront(nil);w.makeFirstResponder(a)
    app.activate(ignoringOtherApps:true)
    let folder=URL(fileURLWithPath:CommandLine.arguments[1])
    var stage=""; var step=0
    Timer.scheduledTimer(withTimeInterval:0.05,repeats:true){_ in
      MainActor.assumeIsolated {
        step+=1
        let next=(try? String(contentsOf:folder.appendingPathComponent("stage"),encoding:.utf8)) ?? ""
        if next != stage {
          stage=next
          if next=="switch" {w.makeFirstResponder(b)}
          if next=="selected" {b.stringValue="keep";b.selectText(nil)}
          if next=="secure" {w.makeFirstResponder(secure)}
        }
        let state=[a.stringValue,b.stringValue,secure.stringValue]
        try? JSONEncoder().encode(state).write(to:folder.appendingPathComponent("out"), options:.atomic)
        if next=="exit" || step>460 {app.terminate(nil)}
      }
    }
    app.run()
  }
}
