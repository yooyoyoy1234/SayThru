// Build with -D SAYTHRU_COMBINED, RightHandShortcut.swift, SystemHotKeys.swift,
// ShortcutWindow.swift and lite/Sources/Policy.swift.
// No keystrokes, audio, preferences or permission prompts. Use --registration
// only in a logged-in Mac session to briefly reserve three test shortcuts.
import AppKit

// This standalone test uses English button titles without any app bundle.
enum RelayUI {
    static func text(_ label: String) -> String { label }
}

@main enum CombinedShortcuts {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--registration") {
            testRegistration()
            return
        }
        var events: [String] = []
        let relay = RightHandShortcut(onDown: { events.append("translate") },
            onUp: { events.append("translated") }, onCancel: { events.append("cancelled") },
            onScreen: { events.append("screen") })
        let dictation = RightHandShortcut(onDown: { preconditionFailure() },
            onUp: { events.append("dictated") }, onCancel: { events.append("cancelled") })
        dictation.onExtraOriginal = { events.append("dictate"); return true }
        let initial = RelayBindings()
        for key in LiteKey.allCases {
            precondition(initial.conflict(with: key) == nil)
            precondition(!key.shortcutLabel.isEmpty)
            precondition(relay.applyCombined(initial, dictation: dictation, hold: key.binding).isEmpty)
            precondition(!relay.isListening && !dictation.isListening)
            precondition(dictation.bindings == key.binding)
            let duplicate = key.binding
            precondition(duplicate.conflict(with: key) == 0)
            let failures = relay.applyCombined(duplicate, dictation: dictation, hold: key.binding)
            precondition(failures == [0, 4] && relay.bindings == initial && dictation.bindings == key.binding)
            precondition(duplicate.clearing(row: 0).conflict(with: key) == nil)
        }
        let f6 = LiteKey.f6.binding.mainKeys![0]!
        for row in 0...3 {
            var duplicate = initial.clearing(row: row)
            duplicate.mainKeys = [row: f6]
            precondition(duplicate.conflict(with: .f6) == row)
            precondition(duplicate.clearing(row: row) == initial.clearing(row: row))
            precondition(duplicate.conflict(with: .f7) == nil)
        }
        let f6Modified = RelayBindings(original: 1, mainKeys: [0: f6])
        precondition(f6Modified.conflict(with: .f6) == nil)
        precondition(RelayBindings(original: 0x40).issue != nil)
        precondition(relay.applyCombined(initial, dictation: dictation, hold: LiteKey.rightCommand.binding).isEmpty)
        func flags(_ value: UInt64) {
            relay.handleGestureEvent(.flagsChanged, flags: value)
            dictation.handleGestureEvent(.flagsChanged, flags: value)
        }
        func wait(_ duration: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(duration)) }
        func expect(_ expected: [String]) {
            wait(0.05)
            precondition(events == expected, "Unexpected callbacks: \(events)")
            events = []
        }
        flags(0x10); wait(0.38); flags(0); flags(0); expect(["dictate", "dictated"])
        flags(0x40); wait(0.38); flags(0); expect([])
        for first: UInt64 in [0x10, 0x40] {
            flags(first); flags(0x50); wait(0.38); flags(first); flags(0)
            expect(["translate", "translated"])
        }
        flags(0x01); flags(0x21); flags(0x01); flags(0); expect(["screen"])
        flags(0x10); wait(0.38)
        precondition(relay.applyCombined(initial, dictation: dictation, hold: LiteKey.f6.binding).isEmpty)
        flags(0); expect(["dictate", "cancelled"])
        dictation.handleSystemKey(0, down: true)
        dictation.handleSystemKey(0, down: false)
        expect(["dictate", "dictated"])
        print("PASS combined editor validation, 8 dictation keys, 4 conflict rows, no permissions, hold, cancellation, Codex and two-key priority")
    }

    @MainActor private static func testRegistration() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let first = SystemHotKeys(), second = SystemHotKeys(), blocker = SystemHotKeys()
        defer { first.stop(); second.stop(); blocker.stop() }
        func preset(_ code: UInt32) -> RelayBindings {
            RelayBindings(original: 11, speech: 0, screen: 0, external: 0, mainKeys: [0: code])
        }
        let a = preset(109), b = preset(103), c = preset(111)
        precondition(blocker.replace(with: c).isEmpty)
        precondition(first.replace(with: a, dictation: (second, b)).isEmpty)
        precondition(first.replace(with: b, dictation: (second, a)).isEmpty)
        precondition(first.replace(with: a, dictation: (second, c)) == [4])
        precondition(first.replace(with: a) == [0] && second.replace(with: b) == [0])
        blocker.stop()
        precondition(first.replace(with: a, dictation: (second, c)).isEmpty)
        precondition(blocker.replace(with: b).isEmpty)
        print("PASS two active registries, atomic swap, occupied dictation key, rollback and retry")
    }
}
