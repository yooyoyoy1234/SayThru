import AVFoundation
import Foundation

// Synthetic Cantonese only. No microphone or system clipboard.
@main enum LongHold {
    @MainActor static func main() async throws {
        await HoldSpeech.prepareLocalModels()
        let args = CommandLine.arguments
        let live = args.contains("--live")
        let file = try AVAudioFile(forReading: URL(fileURLWithPath:args[1]))
        let recognizer = HoldSpeech.recognizer(for:Locale(identifier:"zh-HK"))!
        guard let recording = HoldSpeech.localRecording(recognizer.locale,hints:[]) else {
            fatalError("Missing local Hong Kong model")
        }
        let started = ProcessInfo.processInfo.systemUptime
        let rate = file.processingFormat.sampleRate
        let channels = SpeechMicrophoneChannels(format:file.processingFormat,preferred:[0,1])!
        while file.framePosition < file.length {
            let block = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:512)!
            try file.read(into:block)
            if live {
                let wait = Double(file.framePosition)/rate - (ProcessInfo.processInfo.systemUptime-started)
                if wait > 0 { try await Task.sleep(nanoseconds:UInt64(wait * 1e9)) }
            }
            recording.append(channels.microphoneBuffer(block)!)
            // Simulate input device recycling a buffer.
            block.floatChannelData![0].initialize(repeating:0,count:Int(block.frameLength))
        }
        recording.seal()
        let released = ProcessInfo.processInfo.systemUptime
        let text = try await recording.result()
        let latency = ProcessInfo.processInfo.systemUptime-released
        func check(_ text:String) {
            var landmarks = ["星期一","中環"]
            if Double(file.length)/rate > 50 {
                landmarks += ["銀行","機場","海洋公園","行山"]
            }
            landmarks += ["蘋果","香蕉"]
            let cleaned = text.filter { !$0.isPunctuation && !$0.isWhitespace }
            var rest = cleaned[...]
            for token in landmarks {
                guard let r = rest.range(of:token) else { fatalError("Missing or misplaced: " + token) }
                rest = rest[r.upperBound...]
            }
            precondition(text.components(separatedBy:"最後一句").count == 2)
        }
        print("length",Double(file.length)/rate,"release",latency,"count",text.count,"start",text.prefix(12),"end",text.suffix(15))
        fflush(stdout)
        check(text)
        let recovered = try await recording.replay()
        print("replay count",recovered.count,"bank punctuation", recovered.contains("銀。行")); fflush(stdout)
        check(recovered)
        precondition(HoldSpeech.maximumDuration >= 300)
        print("PASS ordered landmarks and replay, no duplicate tail, live pacing:",live)
    }
}
