// swiftc -swift-version 5 -D SAYTHRU_COMBINED full/codex-ime-dictation/translator/HoldSpeech.swift full/tests/LocalSpeechLocales.swift -o /tmp/saythru-locales
// Uses only installed voices and local recognition. A missing model is a skip.
import AVFoundation
import Foundation

@main enum LocalSpeechLocales {
    struct Sample {
        let locale: String
        let voice: String
        let sentence: String
        let landmarks: [String]
        init(_ locale: String, _ voice: String, _ sentence: String, _ landmarks: [String]) {
            self.locale = locale; self.voice = voice; self.sentence = sentence; self.landmarks = landmarks
        }
    }

    static let samples = [
        Sample("zh-HK", "Sinji", "聽日朝早我去中環開會，之後去機場接朋友。", ["中環", "機場", "朋友"]),
        Sample("zh-CN", "Tingting", "明天上午我去北京开会，下午去机场接朋友。", ["北京", "机场", "朋友"]),
        Sample("zh-TW", "Meijia", "明天上午我去台北開會，下午去機場接朋友。", ["北", "機場", "朋友"]),
        Sample("en-GB", "Daniel", "Tomorrow morning I will take the train to London and meet my friends at the station.", ["train", "London", "station"]),
        Sample("en-US", "Samantha", "Tomorrow morning I will take the train to Boston and meet my friends at the station.", ["train", "Boston", "station"]),
        Sample("es-ES", "Mónica", "Mañana por la mañana iré a Madrid en tren y veré a mis amigos.", ["Madrid", "tren", "amigos"]),
        Sample("ja-JP", "Kyoko", "明日は東京で会議があります。午後は空港に行きます。", ["東京", "会議", "空港"]),
        Sample("ko-KR", "Yuna", "내일 아침에 서울에서 회의가 있습니다. 오후에 공항에 갑니다.", ["서울", "회의", "공항"])
    ]

    @MainActor static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        await HoldSpeech.prepareLocalModels()
        var passed = 0, failed = 0
        for sample in samples {
            guard let recognizer = HoldSpeech.recognizer(for:Locale(identifier:sample.locale)),
                  let recording = HoldSpeech.localRecording(recognizer.locale, hints:[]) else {
                print("SKIP", sample.locale, "no matching installed local transcriber")
                continue
            }
            let url = folder.appendingPathComponent(sample.locale + ".aiff")
            // Pass both text and voice via UTF-8 files: accented voice
            // names may be decomposed by Process and select the wrong voice.
            let text = folder.appendingPathComponent(sample.locale + ".txt")
            try sample.sentence.write(to: text, atomically: true, encoding: .utf8)
            let voice = folder.appendingPathComponent(sample.locale + ".voice")
            try sample.voice.write(to: voice, atomically: true, encoding: .utf8)
            let say = Process()
            say.executableURL = URL(fileURLWithPath:"/bin/zsh")
            say.arguments = ["-fc", #"exec /usr/bin/say -v "$(<"$1")" -r 155 -o "$2" -f "$3""#, "say", voice.path, url.path, text.path]
            try say.run(); say.waitUntilExit()
            let file = try AVAudioFile(forReading: url)
            guard say.terminationStatus == 0, file.length > 0 else {
                recording.cancel()
                print("SKIP", sample.locale, "no synthetic audio")
                continue
            }
            let channels = SpeechMicrophoneChannels(format:file.processingFormat, preferred:[0])!
            while file.framePosition < file.length {
                let input = AVAudioPCMBuffer(pcmFormat:file.processingFormat, frameCapacity:512)!
                try file.read(into:input)
                recording.append(channels.microphoneBuffer(input)!)
            }
            do {
                let result = try await recording.result()
                var rest = result.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation }[...]
                let ok = sample.landmarks.allSatisfy { token in
                    guard let range = rest.range(of:token.lowercased()) else { return false }
                    rest = rest[range.upperBound...]
                    return true
                }
                print(ok ? "PASS" : "FAIL", sample.locale, recording.locale.identifier, result)
                if ok { passed += 1 } else { failed += 1 }
            } catch {
                failed += 1
                print("FAIL", sample.locale, error)
            }
            fflush(stdout)
        }
        print("passed", passed, "failed", failed, "skipped", samples.count - passed - failed)
        if failed > 0 { exit(1) }
        if passed == 0 { exit(77) }
    }
}
