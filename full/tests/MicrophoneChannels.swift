import AVFoundation
import Foundation

// Compile with translator/HoldSpeech.swift. Use deterministic PCM samples in
// place of a real interface, including signal on the two loopback channels.
@main enum MicrophoneChannelsTest {
    static func main() {
        for interleaved in [false, true] {
            let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 4)!
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44100,
                                       interleaved: interleaved, channelLayout: layout)
            for active in [0, 1] {
                let route = SpeechMicrophoneChannels(format: format, preferred: [0, 1])!
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
                buffer.frameLength = 512
                let samples = buffer.floatChannelData!
                for i in 0..<512 {
                    for ch in 0..<4 {
                        let physical: Float = i.isMultiple(of: 2) ? 0.18 : -0.14
                        samples[ch][i * buffer.stride] = ch == active ? physical : (ch >= 2 ? 0.8 : 0)
                    }
                }
                let mono = route.microphoneBuffer(buffer)!
                precondition(mono.format.channelCount == 1 && mono.frameLength == 512)
                precondition(route.selected == active && route.peak == 0.18 && route.currentPeak == 0.18)
                withExtendedLifetime(mono) {
                    for i in 0..<512 {
                        precondition(mono.floatChannelData![0][i] == samples[active][i * buffer.stride])
                    }
                }
                // With both real inputs silent, playback loopback must stay out of dictation.
                for i in 0..<512 { samples[active][i * buffer.stride] = 0 }
                let silent = route.microphoneBuffer(buffer)!
                precondition(route.currentPeak == 0 && route.peak == 0.18)
                withExtendedLifetime(silent) { precondition(silent.floatChannelData![0][50] == 0) }
            }
        }
        let monoFormat = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let single = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: 32)!
        single.frameLength = 32
        single.floatChannelData![0].initialize(repeating: 0.25, count: 32)
        let route = SpeechMicrophoneChannels(format: monoFormat, preferred: [])!
        precondition(route.microphoneBuffer(single) === single && route.peak == 0.25)
        print("Passed single-channel and four-channel physical inputs, both layouts, live peak, no loopback")
        var final = HoldRecording.Transcript()
        final.append("聽", start: 0, end: 1)
        final.append("聽日", start: 0, end: 1)
        final.append("聽日", start: 1, end: 2)
        precondition(final.text == "聽日聽日")
        let silent = HoldRecording.Block(samples: [Float](repeating: 0, count: 1_600), rate: 16_000)
        let speech = HoldRecording.Block(samples: [Float](repeating: 0.1, count: 1_600), rate: 16_000)
        let pause = Array(repeating: silent, count: 40)
        precondition(!final.missedAudio(pause, duration: 4))
        precondition(!final.missedAudio(pause + [speech], duration: 4.1))
        precondition(final.missedAudio(pause + [speech, speech, speech], duration: 4.3))
        var tail = HoldRecording.Transcript()
        tail.append("結尾", start: 3, end: 4)
        precondition(tail.missedAudio([speech, speech, speech] + pause, duration: 4.3))
        print("Passed final-range replacement, intentional repeats, lost head/tail, silence and short peak")
    }
}
