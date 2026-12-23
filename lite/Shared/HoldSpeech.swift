import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation
import OSLog
import Speech

// A multichannel input can have a centre or loopback channel. A default
// surround-to-mono remap can pick that channel and discard both physical mics.
final class SpeechMicrophoneChannels {
    private let mono: AVAudioFormat
    private let candidates: [Int]
    private(set) var selected: Int
    private(set) var peak: Float = 0
    private(set) var currentPeak: Float = 0

    init?(format: AVAudioFormat, preferred: [Int]) {
        let count = Int(format.channelCount)
        guard count > 0, format.sampleRate > 0,
              let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1) else { return nil }
        let valid = preferred.filter { (0..<count).contains($0) }
        self.candidates = valid.isEmpty ? Array(0..<min(count, 2)) : valid
        self.selected = candidates[0]
        self.mono = mono
    }

    static func preferredPair(for node: AVAudioInputNode) -> [Int] {
        guard let unit = node.audioUnit else { return [] }
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: device))
        guard AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                   kAudioUnitScope_Global, 0, &device, &size) == noErr else { return [] }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyPreferredChannelsForStereo,
                                                 mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var pair = [UInt32](repeating: 0, count: 2)
        size = UInt32(pair.count * MemoryLayout<UInt32>.size)
        let result = pair.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0.baseAddress!)
        }
        return result == noErr ? pair.filter { $0 > 0 }.map { Int($0) - 1 } : []
    }

    func microphoneBuffer(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard input.frameLength > 0, let channels = input.floatChannelData,
              input.format.sampleRate == mono.sampleRate,
              candidates.allSatisfy({ $0 < input.format.channelCount }) else { return nil }
        let frames = Int(input.frameLength), step = input.stride
        var currentPower: Float = 0, bestPower: Float = 0
        var bestPeak: Float = 0
        var best = selected
        for channel in candidates {
            var power: Float = 0
            var blockPeak: Float = 0
            let samples = channels[channel]
            for i in 0..<frames {
                let sample = samples[i * step]
                power += sample * sample
                blockPeak = max(blockPeak, abs(sample))
            }
            peak = max(peak, blockPeak)
            if channel == selected { currentPower = power; currentPeak = blockPeak }
            if power > bestPower { bestPower = power; best = channel; bestPeak = blockPeak }
        }
        // Keep channel gain and avoid switching between equally loud capsules.
        if bestPower > 4 * currentPower { selected = best; currentPeak = bestPeak }
        if input.format.channelCount == 1 { return input }
        guard let output = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: input.frameLength),
              let destination = output.floatChannelData?[0] else { return nil }
        output.frameLength = input.frameLength
        let source = channels[selected]
        if step == 1 { destination.update(from: source, count: frames) }
        else { for i in 0..<frames { destination[i] = source[i * step] } }
        return output
    }
}

// Each tap buffer is borrowed. Copy the selected channel before returning it
// to AVAudioEngine. One stream spans all pauses and is closed only at key-up.
final class HoldRecording: @unchecked Sendable {
    struct Block: Sendable {
        let samples: [Float]
        let rate: Double
    }
    enum Failure: Error { case unavailable, conversion, incomplete }

    // Track final audio ranges, not word matches: repeated words spoken at
    // different times are intentional. A reissued range replaces its own text.
    struct Transcript: Sendable {
        private var parts: [String] = []
        private var indices: [Range<Double>: Int] = [:]
        private(set) var first = Double.infinity
        private(set) var last = 0.0
        var text: String { parts.joined().trimmingCharacters(in: .whitespacesAndNewlines) }

        mutating func append(_ text: String, start: Double, end: Double) {
            guard !text.isEmpty else { return }
            if start.isFinite, end.isFinite, end > start {
                let range = start..<end
                if let index = indices[range] {
                    parts[index] = text
                    return
                }
                indices[range] = parts.count
                first = min(first, start)
                last = max(last, end)
            }
            parts.append(text)
        }

        // A recognizer can finish one utterance and silently miss a later
        // one. Ignore trailing pauses and short transients. Only inspect
        // samples outside the returned ranges if the gap is substantial.
        func missedAudio(_ blocks: [Block], duration: Double) -> Bool {
            guard first.isFinite, first > 1.5 || duration - last > 1.5 else { return false }
            var position = 0.0, active = 0.0
            for block in blocks {
                let seconds = Double(block.samples.count) / block.rate
                let end = position + seconds
                defer { position = end }
                guard end <= first - 0.4 || position >= last + 0.4 else { continue }
                if block.samples.contains(where: { abs($0) > 0.015 }) {
                    active += seconds
                    if active >= 0.25 { return true }
                }
            }
            return false
        }
    }

    let locale: Locale
    let hints: [String]
    let dictation: Bool
    let alternate: Bool
    private let lock = NSLock()
    private let continuation: AsyncStream<Block>.Continuation
    private var blocks = [Block]()
    private var closed = false
    private var duration = 0.0
    private let recognition: Task<Transcript, Error>
    init(locale: Locale, hints: [String], dictation: Bool, alternate: Bool) {
        self.locale = locale; self.hints = hints
        self.dictation = dictation; self.alternate = alternate
        var output: AsyncStream<Block>.Continuation!
        let audio = AsyncStream<Block> { output = $0 }
        continuation = output
        recognition = Task.detached(priority:.userInitiated) {
            try await Self.recognize(audio, locale:locale, hints:hints, dictation:dictation)
        }
    }

    func append(_ mono: AVAudioPCMBuffer) {
        guard let samples = mono.floatChannelData?[0], mono.frameLength > 0 else { return }
        let block = Block(samples: Array(UnsafeBufferPointer(start:samples, count:Int(mono.frameLength))),
                          rate:mono.format.sampleRate)
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return }
        duration += Double(block.samples.count) / block.rate
        blocks.append(block)
        continuation.yield(block)
    }

    func seal() {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        if let rate = blocks.last?.rate {
            // Let the resampler and endpoint detector see the end of a word,
            // without keeping the microphone open beyond release.
            let tail = Block(samples:[Float](repeating:0,count:Int(rate * 0.4)),rate:rate)
            blocks.append(tail)
            continuation.yield(tail)
        }
        continuation.finish()
    }
    func cancel() { recognition.cancel(); seal() }
    deinit { continuation.finish(); recognition.cancel() }

    private func snapshot() -> ([Block],Double) {
        lock.lock(); defer { lock.unlock() }
        return (blocks,duration)
    }
    var hasAudio: Bool { snapshot().1 > 0 }
    func replay() async throws -> String { try await secondPass().text }

    private func secondPass() async throws -> Transcript {
        try Task.checkCancellation()
        let (copy,seconds) = snapshot()
        guard seconds > 0 else { throw Failure.incomplete }
        let stream = AsyncStream<Block> { sink in
            for item in copy { sink.yield(item) }
            sink.finish()
        }
        return try await Self.recognize(stream, locale:locale, hints:hints, dictation:alternate ? !dictation : dictation)
    }
    func result() async throws -> String {
        seal()
        guard hasAudio else { throw Failure.incomplete }
        return try await withTaskCancellationHandler {
            do {
                let first = try await recognition.value
                try Task.checkCancellation()
                let (blocks, duration) = snapshot()
                let text = first.text
                // Compare complete local passes, never concatenate their output.
                let tiny = duration > 12 && text.count < 8
                if alternate, tiny || first.missedAudio(blocks, duration: duration),
                   let second = try? await secondPass(), second.text.count > text.count,
                   tiny || second.first < first.first - 0.4 || second.last > first.last + 0.4 {
                    try Task.checkCancellation()
                    return second.text
                }
                try Task.checkCancellation()
                return text
            } catch {
                try Task.checkCancellation()
                return try await replay()
            }
        } onCancel: { self.recognition.cancel() }
    }

    private static func recognize(_ audio: AsyncStream<Block>, locale: Locale, hints: [String], dictation: Bool) async throws -> Transcript {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if dictation {
                let module = DictationTranscriber(locale:locale,preset:.longDictation)
                return try await run(audio,module:module,hints:hints) {
                    var transcript = Transcript()
                    for try await part in module.results where part.isFinal {
                        transcript.append(String(part.text.characters), start:part.range.start.seconds, end:part.range.end.seconds)
                    }
                    return transcript
                }
            }
            let module = SpeechTranscriber(locale:locale,preset:.transcription)
            return try await run(audio,module:module,hints:hints) {
                var transcript = Transcript()
                for try await part in module.results where part.isFinal {
                    transcript.append(String(part.text.characters), start:part.range.start.seconds, end:part.range.end.seconds)
                }
                return transcript
            }
        }
        #endif
        throw Failure.unavailable
    }
    #if compiler(>=6.2)
    // The asynchronous map consumes blocks serially; keep resampling phase
    // between buffers, especially with 44.1 kHz USB interfaces.
    @available(macOS 26.0, *)
    private final class Resampler: @unchecked Sendable {
        let format: AVAudioFormat
        var converter: AVAudioConverter?
        init(_ format: AVAudioFormat) { self.format = format }
        func convert(_ block: Block) throws -> AnalyzerInput {
            try Task.checkCancellation()
            guard let source = AVAudioFormat(standardFormatWithSampleRate:block.rate,channels:1),
                  let buffer = AVAudioPCMBuffer(pcmFormat:source,frameCapacity:AVAudioFrameCount(block.samples.count)),
                  let dst = buffer.floatChannelData?[0] else { throw Failure.conversion }
            buffer.frameLength = buffer.frameCapacity
            block.samples.withUnsafeBufferPointer { dst.update(from:$0.baseAddress!,count:$0.count) }
            if source == format { return AnalyzerInput(buffer:buffer) }
            if converter == nil {
                converter = AVAudioConverter(from:source,to:format)
                converter?.primeMethod = .none
            }
            let capacity = AVAudioFrameCount(ceil(Double(block.samples.count) * format.sampleRate / block.rate)) + 64
            guard let converter, converter.inputFormat == source,
                  let output = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:capacity) else { throw Failure.conversion }
            var supplied = false
            var error: NSError?
            let status = converter.convert(to:output,error:&error) { _, state in
                if supplied { state.pointee = .noDataNow; return nil }
                supplied = true; state.pointee = .haveData; return buffer
            }
            guard status != .error, error == nil, output.frameLength > 0 else { throw Failure.conversion }
            return AnalyzerInput(buffer:output)
        }
    }
    @available(macOS 26.0, *)
    private static func run(_ audio: AsyncStream<Block>, module: any SpeechModule, hints: [String],
                            collect: @escaping @Sendable () async throws -> Transcript) async throws -> Transcript {
        try Task.checkCancellation()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[module]) else { throw Failure.conversion }
        let converter = Resampler(format)
        let analyzer = SpeechAnalyzer(modules:[module])
        return try await withTaskCancellationHandler {
            if !hints.isEmpty {
                let context = AnalysisContext()
                context.contextualStrings[.general] = hints
                try await analyzer.setContext(context)
            }
            async let words = collect()
            do {
                let inputs = audio.map { try converter.convert($0) }
                _ = try await analyzer.analyzeSequence(inputs)
                try Task.checkCancellation()
                try await analyzer.finalizeAndFinishThroughEndOfInput()
                let result = try await words
                guard result.text.rangeOfCharacter(from:.alphanumerics) != nil else { throw Failure.incomplete }
                return result
            } catch {
                await analyzer.cancelAndFinishNow()
                throw error
            }
        } onCancel: { Task { await analyzer.cancelAndFinishNow() } }
    }
    #endif
}

// The input tap runs on an audio thread. Closing the feed waits for an in-flight
// append, then prevents later callbacks from touching the ended request.
private final class SpeechAudioFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var receivedFrames = false
    private var sawUsableFrames = false
    private var channels: SpeechMicrophoneChannels?

    private let recording: HoldRecording?
    init(_ request: SFSpeechAudioBufferRecognitionRequest, recording: HoldRecording?) {
        self.request = request
        self.recording = recording
    }

    func install(on node: AVAudioInputNode, format: AVAudioFormat, channels: SpeechMicrophoneChannels) {
        self.channels = channels
        node.installTap(onBus: 0, bufferSize: 512, format: format) { [weak self] buffer, _ in
            guard let self, buffer.frameLength > 0 else { return }
            self.lock.lock()
            defer { self.lock.unlock() }
            guard let request = self.request, let mono = channels.microphoneBuffer(buffer) else { return }
            if let recording = self.recording { recording.append(mono) }
            else { request.append(mono) }
            self.receivedFrames = true
            self.sawUsableFrames = true
        }
    }

    var inputLevel: Float {
        lock.lock(); defer { lock.unlock() }
        return min(1, max(0, channels?.currentPeak ?? 0))
    }

    func signal() -> (frames: Bool, peak: Float, channel: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (sawUsableFrames, channels?.peak ?? 0, (channels?.selected ?? 0) + 1)
    }

    func replaceRequest(with next: SFSpeechAudioBufferRecognitionRequest) {
        lock.lock()
        let old = request
        request = next
        receivedFrames = false
        lock.unlock()
        old?.endAudio()
    }

    @discardableResult
    func close() -> Bool {
        lock.lock()
        let openRequest = request
        request = nil
        let received = receivedFrames
        lock.unlock()
        if let recording { recording.seal() } else { openRequest?.endAudio() }
        return received
    }
}

@MainActor
final class HoldSpeech {
    // Older speech services still use short requests. Both clients use the
    // same live session limit, rather than a separate hard-coded cutoff.
    static let maximumDuration: TimeInterval = 300
    private static let finalWait: TimeInterval = 12
    private static var dictationLocales = [Locale]()
    private static var speechLocales = [Locale]()
    var inputLevel: Float { current?.isDraining == false ? current?.feed.inputLevel ?? 0 : 0 }
    var durationLimit: TimeInterval { current?.recording == nil ? 60 : Self.maximumDuration }

    static func prepareLocalModels() async {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            dictationLocales = await DictationTranscriber.installedLocales
            speechLocales = SpeechTranscriber.isAvailable ? await SpeechTranscriber.installedLocales : []
        }
        #endif
    }
    private static func match(_ locale: Locale, in options: [Locale]) -> Locale? {
        options.first { $0.language.maximalIdentifier == locale.language.maximalIdentifier }
    }
    static func localRecording(_ locale: Locale, hints: [String]) -> HoldRecording? {
        let dictation = match(locale,in:dictationLocales)
        let speech = match(locale,in:speechLocales)
        guard let model = dictation ?? speech else { return nil }
        return HoldRecording(locale:model,hints:hints,dictation:dictation != nil,alternate:dictation != nil && speech != nil)
    }

    #if SAYTHRU_LITE || SAYTHRU_COMBINED
    private var recovery: (audio: HoldRecording, expires: TimeInterval)?
    private var expiry: Task<Void,Never>?
    var canRecover: Bool {
        guard let recovery else { return false }
        if ProcessInfo.processInfo.systemUptime >= recovery.expires { forgetRecording(); return false }
        return true
    }
    func forgetRecording() {
        expiry?.cancel(); expiry = nil; recovery = nil
    }
    private func keepRecording(_ audio: HoldRecording) {
        forgetRecording()
        guard audio.hasAudio else { return }
        recovery = (audio,ProcessInfo.processInfo.systemUptime + 300)
        expiry = Task { [weak self] in
            do { try await Task.sleep(nanoseconds:300_000_000_000) } catch { return }
            self?.forgetRecording()
        }
    }
    func recover() async throws -> String {
        guard canRecover, let audio = recovery?.audio else { throw NoWords.noFrames }
        return try await audio.replay()
    }
    #endif
    private static let log = Logger(subsystem: "local.codexskills.dictationrelay", category: "Dictation")

    enum NoWords: LocalizedError {
        case noFrames, silent, quiet, notRecognized
        var title: String {
            switch self {
            case .noFrames: return "未收到音訊"
            case .silent: return "咪高峰冇訊號"
            case .quiet: return "咪高峰太細聲"
            case .notRecognized: return "未辨識到講話"
            }
        }
        var errorDescription: String? {
            switch self {
            case .noFrames: return "輸入裝置冇送到可用嘅錄音。"
            case .silent: return "錄音期間，所選咪高峰輸入冇可量度嘅聲音。"
            case .quiet: return "收到嘅聲音好細，未認到講話。請檢查咪高峰音量。"
            case .notRecognized: return "收到音訊，但語音辨識未認到字。可喺「我講」檢查語言。"
            }
        }
    }

    private struct Issue: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private final class Session {
        let id = UUID()
        let engine = AVAudioEngine()
        let recognizer: SFSpeechRecognizer
        var request = SFSpeechAudioBufferRecognitionRequest()
        let feed: SpeechAudioFeed
        let recording: HoldRecording?
        var recognition: Task<Void,Never>?
        let onDevice: Bool
        let onFailure: (Error) -> Void
        var task: SFSpeechRecognitionTask?
        var node: AVAudioInputNode?
        var observer: NSObjectProtocol?
        var deadline: Task<Void, Never>?
        var segment = 0
        var committed: [String] = []
        var lastWords = ""
        var isDraining = false
        var outcome: Result<String, Error>?
        var waiter: CheckedContinuation<String, Error>?

        init(recognizer: SFSpeechRecognizer, recording: HoldRecording?, onFailure: @escaping (Error) -> Void) {
            self.recognizer = recognizer
            onDevice = recognizer.supportsOnDeviceRecognition
            self.onFailure = onFailure
            self.recording = recording
            feed = SpeechAudioFeed(request,recording:recording)
        }
    }

    private var current: Session?

    static var availableLocales: [Locale] {
        SFSpeechRecognizer.supportedLocales().sorted { $0.identifier < $1.identifier }
    }

    static func recognizer(for locale: Locale) -> SFSpeechRecognizer? {
        func normalized(_ id: String) -> String { id.replacingOccurrences(of: "_", with: "-").lowercased() }
        let requested = normalized(locale.identifier)
        let key = ["yue", "yue-hk", "yue-hant-hk", "zh-hant-hk"].contains(requested) ? "zh-hk" : requested
        guard let supported = availableLocales.first(where: { normalized($0.identifier) == key }) else { return nil }
        return SFSpeechRecognizer(locale: supported)
    }

    static func usesOnDevice(locale: Locale) -> Bool {
        match(locale,in:dictationLocales) != nil || match(locale,in:speechLocales) != nil ||
            recognizer(for: locale)?.supportsOnDeviceRecognition == true
    }

    static func requestPermissions() async throws {
        var microphoneAllowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            microphoneAllowed = await AVCaptureDevice.requestAccess(for: .audio)
        }
        guard microphoneAllowed else {
            throw Issue("請喺「系統設定 → 私隱與保安 → 咪高峰」容許「SayThru」收音。")
        }
        try await requestRecognitionPermission()
        await prepareLocalModels()
    }

    static func requestRecognitionPermission() async throws {
        try Task.checkCancellation()
        var speech = SFSpeechRecognizer.authorizationStatus()
        if speech == .notDetermined {
            speech = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        }
        guard speech == .authorized else {
            throw Issue("請喺「系統設定 → 私隱與保安 → 語音辨識」容許「SayThru」辨識講話。")
        }
        try Task.checkCancellation()
    }

    func begin(locale: Locale, hints: [String] = [], onFailure: @escaping (Error) -> Void) throws {
        guard current == nil else { throw Issue("上一段語音仍在處理。") }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
              SFSpeechRecognizer.authorizationStatus() == .authorized else {
            throw Issue("請先容許咪高峰同語音辨識，再按住翻譯快捷鍵。")
        }
        guard let recognizer = Self.recognizer(for: locale) else {
            throw Issue("請揀支援嘅語音辨識語言。")
        }
        let recording = Self.localRecording(recognizer.locale,hints:hints)
        guard recording != nil || recognizer.isAvailable else {
            throw Issue("目前用唔到所選嘅語音辨識語言。請檢查語音設定或揀另一種語言。")
        }
        let s = Session(recognizer: recognizer, recording: recording, onFailure: onFailure)
        let input = s.engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate.isFinite, format.sampleRate > 0 else {
            throw Issue("未搵到可用嘅咪高峰。請喺系統聲音設定揀選輸入裝置。")
        }
        // AVAudioEngine normally exposes Float32. Preserve the original channel
        // layout when requesting Float32 on a device with another sample format.
        let tapFormat: AVAudioFormat
        if format.commonFormat == .pcmFormatFloat32 { tapFormat = format }
        else if let layout = format.channelLayout {
            tapFormat = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channelLayout: layout)
        } else if let standard = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: format.channelCount) {
            tapFormat = standard
        } else { throw Issue("未能讀取咪高峰嘅聲道格式。") }
        guard let channels = SpeechMicrophoneChannels(format: tapFormat, preferred: SpeechMicrophoneChannels.preferredPair(for: input)) else {
            throw Issue("未能選取咪高峰輸入聲道。")
        }
        configure(s.request, onDevice: s.onDevice)
        if s.onDevice { s.request.contextualStrings = hints }
        current = s
        s.feed.install(on: input, format: tapFormat, channels: channels)
        s.node = input
        s.engine.prepare()
        do {
            try s.engine.start()
        } catch {
            cancel()
            throw Issue("未能啟動咪高峰。\(error.localizedDescription)")
        }
        let id = s.id
        if recording == nil {
            recognizer.queue = .main
            startRecognition(s)
        }
        #if SAYTHRU_LITE || SAYTHRU_COMBINED
        forgetRecording()
        #endif
        Self.log.notice("Hold started, local long dictation: \(recording != nil, privacy: .public)")
        s.observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: s.engine, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.inputChanged(id) }
        }
        s.deadline = timer(seconds: durationLimit, id: id) { owner, live in owner.drain(live) }
    }

    private func configure(_ request: SFSpeechAudioBufferRecognitionRequest, onDevice: Bool) {
        request.taskHint = .dictation
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = onDevice
    }

    private func startRecognition(_ s: Session) {
        let id = s.id, segment = s.segment
        s.task = s.recognizer.recognitionTask(with: s.request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal == true
            Task { @MainActor [weak self] in
                self?.receive(id, segment: segment, text: text, final: final, error: error)
            }
        }
    }

    func end() async throws -> String {
        guard let s = current else { throw Issue("未有正在進行嘅語音輸入。") }
        guard s.waiter == nil else { throw Issue("正等候同一段語音完成辨識。") }
        if Task.isCancelled { cancel(); throw CancellationError() }
        if let result = s.outcome {
            current = nil
            return try result.get()
        }
        let id = s.id
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                s.waiter = continuation
                drain(s)
            }
        } onCancel: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.current?.id == id else { return }
                self.cancel()
            }
        }
    }

    func cancel() {
        guard let s = current else { return }
        current = nil
        s.recording?.cancel()
        s.recognition?.cancel()
        stopInput(s)
        s.task?.cancel()
        s.task = nil
        let waiter = s.waiter
        s.waiter = nil
        waiter?.resume(throwing: CancellationError())
    }

    private func timer(seconds: TimeInterval, id: UUID,
                       action: @escaping @MainActor (HoldSpeech, Session) -> Void) -> Task<Void, Never> {
        Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
            catch { return }
            guard let self, let s = self.current, s.id == id, s.outcome == nil else { return }
            action(self, s)
        }
    }

    private func receive(_ id: UUID, segment: Int, text: String?, final: Bool, error: Error?) {
        guard let s = current, s.id == id, s.segment == segment, s.outcome == nil else { return }
        if let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { s.lastWords = text }
        if final && !s.isDraining && !s.lastWords.isEmpty && error == nil {
            // A recognizer can finalize an utterance at a pause. Keep the microphone open
            // until key-up and recognize the next utterance as its own segment.
            s.committed.append(s.lastWords)
            s.lastWords = ""
            s.segment += 1
            guard !s.onDevice || s.recognizer.supportsOnDeviceRecognition else {
                finish(s, with: .failure(Issue("裝置端語音辨識已中斷。請重新錄音。")))
                return
            }
            let next = SFSpeechAudioBufferRecognitionRequest()
            configure(next, onDevice: s.onDevice)
            if s.onDevice { next.contextualStrings = s.request.contextualStrings }
            s.feed.replaceRequest(with: next)
            s.request = next
            startRecognition(s)
        } else if final {
            finish(s, with: bestResult(s))
        } else if let error {
            let ns = error as NSError
            Self.log.notice("Speech service returned \(ns.domain, privacy: .public) code \(ns.code, privacy: .public)")
            let noSpeech = ns.domain == "kAFAssistantErrorDomain" && ns.code == 1110
            if s.isDraining && (!s.lastWords.isEmpty || !s.committed.isEmpty || noSpeech || s.feed.signal().peak < 0.0001) {
                finish(s, with: bestResult(s))
            } else {
                finish(s, with: .failure(Issue("語音辨識中斷。\(error.localizedDescription)")))
            }
        }
    }

    private func inputChanged(_ id: UUID) {
        guard let s = current, id == s.id, s.outcome == nil, !s.isDraining else { return }
        if let audio = s.recording, audio.hasAudio {
            // Preserve the partial capture, but never paste after a device change.
            audio.seal()
            #if SAYTHRU_LITE || SAYTHRU_COMBINED
            keepRecording(audio)
            #endif
            audio.cancel()
        }
        finish(s, with: .failure(Issue("錄音期間輸入裝置有變。請再按住快捷鍵錄音。")))
    }

    private func bestResult(_ s: Session) -> Result<String, Error> {
        let pieces = s.committed + (s.lastWords.isEmpty ? [] : [s.lastWords])
        guard pieces.contains(where: { $0.rangeOfCharacter(from:.alphanumerics) != nil }) else {
            let signal = s.feed.signal()
            if !signal.frames { return .failure(NoWords.noFrames) }
            if signal.peak < 0.0001 { return .failure(NoWords.silent) }
            if signal.peak < 0.003 { return .failure(NoWords.quiet) }
            return .failure(NoWords.notRecognized)
        }
        let code = s.recognizer.locale.language.languageCode?.identifier ?? ""
        return .success(pieces.joined(separator: ["zh", "yue", "ja"].contains(code) ? "" : " "))
    }

    private func drain(_ s: Session) {
        guard !s.isDraining else { return }
        s.isDraining = true
        let hadAudio = stopInput(s)
        if let audio = s.recording {
            guard hadAudio else { finish(s,with:.failure(NoWords.noFrames)); return }
            guard s.feed.signal().peak >= 0.0001 else {
                audio.cancel()
                finish(s,with:.failure(NoWords.silent)); return
            }
            #if SAYTHRU_LITE || SAYTHRU_COMBINED
            keepRecording(audio)
            #endif
            s.recognition = Task { [weak self, weak s] in
                do {
                    let text = try await audio.result()
                    guard let self, let s, !Task.isCancelled else { return }
                    self.finish(s,with:.success(text))
                } catch {
                    guard let self, let s, !Task.isCancelled else { return }
                    self.finish(s,with:.failure(NoWords.notRecognized))
                }
            }
            s.deadline = timer(seconds: 45, id:s.id) { owner, live in
                live.recognition?.cancel()
                owner.finish(live,with:.failure(NoWords.notRecognized))
            }
            return
        }
        guard hadAudio || !s.lastWords.isEmpty else {
            finish(s, with: bestResult(s))
            return
        }
        // endAudio lets the recognizer finalize audio already supplied. On a slow service
        // preserve only an actual bestTranscription, never placeholder text.
        s.deadline = timer(seconds: Self.finalWait, id: s.id) { owner, live in
            owner.finish(live, with: owner.bestResult(live))
        }
    }

    @discardableResult
    private func stopInput(_ s: Session) -> Bool {
        s.deadline?.cancel()
        s.deadline = nil
        if let observer = s.observer { NotificationCenter.default.removeObserver(observer); s.observer = nil }
        if let node = s.node {
            s.engine.stop()
            node.removeTap(onBus: 0)
            s.node = nil
            let signal = s.feed.signal()
            let db = Int((20 * log10(max(0.000001, min(8, signal.peak)))).rounded())
            Self.log.notice("Microphone input \(signal.channel, privacy: .public) peak \(db, privacy: .public) dBFS")
        }
        return s.feed.close()
    }

    private func finish(_ s: Session, with result: Result<String, Error>) {
        guard current?.id == s.id, s.outcome == nil else { return }
        s.outcome = result
        stopInput(s)
        s.task?.cancel()
        s.task = nil
        if let waiter = s.waiter {
            current = nil
            s.waiter = nil
            waiter.resume(with: result)
        } else if case .failure(let error) = result {
            current = nil
            s.onFailure(error)
        }
        // An early final result stays available until the physical key is released.
    }
}
