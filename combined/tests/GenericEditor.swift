import AppKit

// Isolated responder using a named test pasteboard. Never read or write
// NSPasteboard.general. Accept simulated paste only into this fixture.
@MainActor final class Surface: NSView {
    override var acceptsFirstResponder: Bool { true }
}

@MainActor final class Receiver: NSObject {
    let board = NSPasteboard(name: .init(CommandLine.arguments[2]))
    let text = NSTextField(frame: NSRect(x:20,y:132,width:415,height:32))
    let other = NSTextField(frame: NSRect(x:20,y:92,width:415,height:32))
    let secure = NSSecureTextField(frame: NSRect(x:20,y:52,width:415,height:32))
    let surface = Surface(frame: NSRect(x:20,y:10,width:415,height:30))
    var pasteItem: NSMenuItem!
    var attempts = 0
    var accepted = ""
    var discard = true
    @objc func acceptPaste() {
        attempts += 1
        guard !discard, let s = board.string(forType:.string) else { return }
        accepted += s
    }
}

@main enum GenericEditor {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let handler = Receiver()
        let bar = NSMenu()
        bar.addItem(withTitle:"Fixture",action:nil,keyEquivalent:"").submenu = NSMenu()
        let menu = NSMenu(title:"Edit")
        menu.autoenablesItems = false
        bar.addItem(withTitle:"Edit",action:nil,keyEquivalent:"").submenu = menu
        menu.addItem(withTitle:"Copy",action:nil,keyEquivalent:"c")
        let paste = menu.addItem(withTitle:"Paste",action:#selector(Receiver.acceptPaste),keyEquivalent:"v")
        paste.target = handler
        handler.pasteItem = paste
        app.mainMenu = bar
        let window = NSWindow(contentRect:NSRect(x:120,y:120,width:455,height:186),
                              styleMask:[.titled],backing:.buffered,defer:false)
        window.title = "SayThru · Input test"
        let folder = URL(fileURLWithPath:CommandLine.arguments[1])
        let group = handler.surface
        group.setAccessibilityElement(true)
        group.setAccessibilityRole(.group)
        group.setAccessibilityLabel("Synthetic editor")
        for field in [handler.text,handler.other,handler.secure] { window.contentView!.addSubview(field) }
        window.contentView!.addSubview(group)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(handler.text)
        app.activate(ignoringOtherApps:true)
        var last = ""
        let deadline = Date().addingTimeInterval(38)
        Timer.scheduledTimer(withTimeInterval:0.04,repeats:true) { _ in
            MainActor.assumeIsolated {
                let step = (try? String(contentsOf:folder.appendingPathComponent("stage"),encoding:.utf8)) ?? ""
                if last != step {
                    last = step
                    switch step {
                    case "second": window.makeFirstResponder(handler.other)
                    case "opaque":
                        handler.discard = false
                        window.makeFirstResponder(group)
                        group.setAccessibilityFocused(true)
                    case "disable": handler.pasteItem.isEnabled = false
                    case "web":
                        handler.pasteItem.isEnabled = true
                        group.setAccessibilityRole(.init(rawValue:"AXWebArea"))
                        group.setAccessibilityFocused(true)
                    case "password": window.makeFirstResponder(handler.secure)
                    default: break
                    }
                }
                let state = [handler.text.stringValue,handler.other.stringValue,handler.secure.stringValue,
                             handler.accepted,String(handler.attempts),last]
                try? JSONEncoder().encode(state).write(to:folder.appendingPathComponent("state"),options:.atomic)
                if step == "exit" || Date() > deadline { app.terminate(nil) }
            }
        }
        app.run()
    }
}
