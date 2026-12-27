import AppKit

// Isolated fixture for the shared delivery code. Compile without SAYTHRU_LITE or
// SAYTHRU_COMBINED so preferDirect does not also copy to the system clipboard.
#if SPEECH_FIXTURE
import AVFoundation
#else
struct SpeechWindow {
    let process: Int32
    let number: UInt32
    let document: Int?
    let title: Int?
}

#endif

@main enum DirectDelivery {
    @MainActor static func main() async throws {
        guard AXIsProcessTrusted() else {
            print("SKIP no existing Accessibility permission")
            exit(77)
        }
        // Initialise AppKit before waiting for the child to become frontmost.
        NSApplication.shared.setActivationPolicy(.prohibited)
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        #if SPEECH_FIXTURE
        // Exercise real speech and translation with synthetic sound, never using a microphone.
        await HoldSpeech.prepareLocalModels()
        let locale = Locale(identifier: "zh-HK")
        guard let recording = HoldSpeech.localRecording(locale, hints: []) else {
            print("SKIP missing local Cantonese recognition")
            exit(77)
        }
        let file = try AVAudioFile(forReading: folder.appendingPathComponent("input.aiff"))
        while file.framePosition < file.length {
            let block = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:512)!
            try file.read(into:block)
            recording.append(block)
        }
        recording.seal()
        let source = try await recording.result()
        let reply = try await SpeechRevision.render(source, target:LanguageChoice(name:"日本語",code:"ja"),
            spoken:locale, previous:nil, mode:.off, allowOrdinaryAccount:false, tone:.polite)
        let draft = reply.text
        print("SYNTHETIC",source,"→",draft)
        precondition(source.contains("車站") && draft.contains("駅") && draft.contains("近"))
        #else
        let draft = String(repeating: "廣東話🙂 かな café ABC 123 ", count: 15) + "最後一句"
        #endif
        let child = Process()
        child.executableURL = folder.appendingPathComponent("Editor.app/Contents/MacOS/Editor")
        child.arguments = [folder.path]
        try child.run()
        func stage(_ value: String) throws {
            try value.write(to: folder.appendingPathComponent("stage"), atomically: true, encoding: .utf8)
        }
        defer { try? stage("exit") }
        let pid = child.processIdentifier
        let out = folder.appendingPathComponent("out")
        func wait() async throws { try await Task.sleep(nanoseconds: 275_000_000) }
        for _ in 0..<24 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                NSRunningApplication(processIdentifier:pid)?.bundleIdentifier == "local.saythru.fixture.direct",
               FileManager.default.fileExists(atPath: out.path) {
                try await wait()
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { break }
            }
            try await wait()
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            print("SKIP test editor did not acquire focus")
            exit(77)
        }
        func check(_ first: String, _ second: String = "") throws {
            let fields = try JSONDecoder().decode([String].self, from: Data(contentsOf: out))
            precondition(fields == [first, second, ""])
        }
        try check("")
        let dest = try DraftDestination.capture(expectedPID: pid)
        let receipt = try await dest.deliverInPlace(draft, preferDirect: true)
        try await wait()
        try check(draft)
        precondition(!dest.copiedDraft)
        print("PASS direct, read back", draft.utf16.count, "UTF-16 units in fixture, receipt:", receipt)
        do {
            _ = try await dest.deliverInPlace(draft, preferDirect: true)
            fatalError("Duplicate delivery accepted")
        } catch DraftDestination.DeliveryError.unconfirmed {}
        let changed = try DraftDestination.capture(expectedPID: pid)
        try stage("switch"); try await wait()
        do {
            _ = try await changed.deliverInPlace("wrong", preferDirect: true)
            fatalError("Focus switch accepted")
        } catch DraftDestination.DeliveryError.focusChanged {}
        try check(draft)
        try stage("selected"); try await wait()
        do {
            _ = try DraftDestination.capture(expectedPID: pid)
            fatalError("Nonempty selection accepted")
        } catch DraftDestination.DeliveryError.selectedText {}
        try stage("secure"); try await wait()
        do {
            _ = try DraftDestination.capture(expectedPID: pid)
            fatalError("Secure field accepted")
        } catch DraftDestination.DeliveryError.noEditor {}
        try check(draft, "keep")
        print("PASS duplicate, same-window focus, nonempty selection and secure field guards")
    }
}
