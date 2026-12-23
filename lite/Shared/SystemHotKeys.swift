import AppKit
import Carbon

// The OS delivers only registered combinations. No typed characters, clipboard
// or input sources are needed to identify a shortcut.
struct SystemChord: Hashable {
    static let letters: [UInt32] = [0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6]
    static let digits: [UInt32] = [29,18,19,20,21,23,22,26,28,25]
    static let functions: [UInt32] = [122,120,99,118,96,97,98,100,101,109,103,111]
    static let choices = Array(zip(letters + digits + functions,
        "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".map(String.init) + (1...12).map { "F\($0)" }))
    static let groups: [(UInt64, UInt32)] = [
        (0x2001, UInt32(controlKey)), (0x60, UInt32(optionKey)),
        (0x18, UInt32(cmdKey)), (0x06, UInt32(shiftKey))
    ]
    static func modifiers(_ flags: UInt64) -> UInt32 {
        groups.reduce(0) { $0 | (flags & $1.0 == 0 ? 0 : $1.1) }
    }

    let key: UInt32
    let modifiers: UInt32
    init(key: UInt32, flags: UInt64) {
        self.key = key
        self.modifiers = Self.modifiers(flags)
    }
    var reserved: Bool {
        // Do not steal ordinary editing or app controls. In particular the
        // relay itself can deliver a draft via Command-V.
        let simple: Set<UInt32> = [0, 6, 7, 8, 9, 12, 13, 15, 17, 1, 3, 4, 45, 31, 35, 46]
        return (modifiers == UInt32(cmdKey) && simple.contains(key)) ||
            (modifiers == UInt32(cmdKey | shiftKey) && [6, 9, 20, 21, 23].contains(key))
    }
    var valid: Bool {
        if Self.functions.contains(key) { return true }
        // Never register printable keys, Shift-only typing, or Option accents.
        return (Self.letters.contains(key) || Self.digits.contains(key))
            && modifiers & UInt32(controlKey | cmdKey) != 0
    }
}

@MainActor
final class SystemHotKeys {
    private static let signature: OSType = 0x494D4552
    private var handler: EventHandlerRef?
    // Both monitors receive Carbon events on the same application target.
    // Reusing an ID in a second instance could route a screen key to the mic.
    private static var nextID: UInt32 = 1
    private struct Registration {
        let id: UInt32
        let ref: EventHotKeyRef
    }
    private var active: [SystemChord: Registration] = [:]
    private var routing: [UInt32: Int] = [:]
    var onEvent: ((Int, Bool) -> Void)?

    private func installHandler() -> Bool {
        if handler != nil { return true }
        let types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var token = EventHotKeyID()
            guard let event, let context,
                  GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &token) == noErr,
                  token.signature == 0x494D4552 else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<SystemHotKeys>.fromOpaque(context).takeUnretainedValue()
            let id = token.id, down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            return MainActor.assumeIsolated {
                guard let row = owner.routing[id] else { return OSStatus(eventNotHandledErr) }
                owner.onEvent?(row, down)
                return noErr
            }
        }, types.count, types, Unmanaged.passUnretained(self).toOpaque(), &handler)
        return result == noErr
    }

    // Reserve new chords before dropping any existing one. A failed edit must
    // leave every previous shortcut operational, including after a row swap.
    func replace(with bindings: RelayBindings, partial: Bool = false,
                 dictation: (SystemHotKeys, RelayBindings)? = nil) -> [Int] {
        // When both monitors are active, stage both sets of shortcuts in one
        // transaction. Moving F6 from dictation to translation (or swapping
        // two F-keys) must not conflict with our own existing registration.
        var owners = [self]
        var wanted = [bindings.systemChords]
        if let (other, choices) = dictation {
            guard other !== self else { return [4] }
            owners.append(other)
            wanted.append(choices.systemChords)
        }
        var old: [SystemChord: Registration] = [:]
        for owner in owners { old.merge(owner.active) { first, _ in first } }
        var staged: [SystemChord: Registration] = [:]
        var failed: [Int] = []
        for (index, table) in wanted.enumerated() where !table.isEmpty {
            let offset = index * 4
            guard owners[index].installHandler() else { failed += table.keys.sorted().map { offset + $0 }; continue }
            for (row, chord) in table.sorted(by: { $0.key < $1.key }) {
                guard staged[chord] == nil else { failed.append(offset + row); continue }
                if let retained = old[chord] {
                    staged[chord] = retained
                    continue
                }
                let token = EventHotKeyID(signature: Self.signature, id: Self.nextID)
                Self.nextID &+= 1
                var ref: EventHotKeyRef?
                guard chord.valid, !chord.reserved,
                      RegisterEventHotKey(chord.key, chord.modifiers, token, GetApplicationEventTarget(),
                                          OptionBits(kEventHotKeyExclusive), &ref) == noErr,
                      let ref else { failed.append(offset + row); continue }
                staged[chord] = Registration(id: token.id, ref: ref)
            }
        }
        if !partial && !failed.isEmpty {
            for (chord, item) in staged where old[chord] == nil { UnregisterEventHotKey(item.ref) }
            return failed
        }
        for (chord, item) in old where staged[chord] == nil { UnregisterEventHotKey(item.ref) }
        for (index, owner) in owners.enumerated() {
            owner.active = [:]
            owner.routing = [:]
            for (row, chord) in wanted[index] where !failed.contains(index * 4 + row) {
                guard let item = staged[chord] else { continue }
                owner.active[chord] = item
                owner.routing[item.id] = row
            }
        }
        return failed
    }

    func stop() {
        for item in active.values { UnregisterEventHotKey(item.ref) }
        active = [:]; routing = [:]
        if let handler { RemoveEventHandler(handler); self.handler = nil }
    }

    deinit {
        for item in active.values { UnregisterEventHotKey(item.ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}
