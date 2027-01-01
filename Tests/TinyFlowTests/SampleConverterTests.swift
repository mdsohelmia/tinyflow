import AVFAudio
import Testing
import TinyFlowCore
@testable import TinyFlow

@Suite struct SampleConverterTests {
    @Test(arguments: [(48_000.0, 2), (44_100.0, 1), (24_000.0, 1)] as [(Double, UInt32)])
    func convertsTo16kMono(rate: Double, channels: UInt32) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
        let converter = try SampleConverter(from: format)
        let recording = RecordingBuffer()
        var frame = 0
        while frame < Int(rate) {
            let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024))
            input.frameLength = AVAudioFrameCount(min(1024, Int(rate) - frame))
            for index in 0..<Int(input.frameLength) {
                let value = 0.5 * sin(2 * Float.pi * 440 * Float(frame + index) / Float(rate))
                for channel in 0..<Int(channels) { input.floatChannelData![channel][index] = value }
            }
            #expect(converter.convert(input, into: recording))
            frame += Int(input.frameLength)
        }
        let samples = recording.samples(from: 0)
        #expect((15_500...16_000).contains(samples.count))
        let peak = try #require(samples.map(abs).max())
        #expect((0.475...0.525).contains(peak))
    }

    /// An audio interface can have many channels, with the microphone on any of them.
    @Test(arguments: [(2, 0), (2, 1), (4, 0), (4, 3), (9, 8)] as [(UInt32, Int)])
    func hearsAMicrophoneOnAnyChannel(channels: UInt32, active: Int) throws {
        let layout = try #require(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels))
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channelLayout: layout)
        let converter = try SampleConverter(from: format)
        let recording = RecordingBuffer()
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
        input.frameLength = 48_000
        for index in 0..<48_000 {
            for channel in 0..<Int(channels) {
                input.floatChannelData![channel][index] =
                    channel == active ? 0.5 * sin(2 * Float.pi * 440 * Float(index) / 48_000) : 0
            }
        }
        #expect(converter.convert(input, into: recording))
        let peak = try #require(recording.samples(from: 0).map(abs).max())
        #expect(abs(peak * Float(channels) - 0.5) < 0.025)
    }

    @Test func reportsAFullRecording() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let converter = try SampleConverter(from: format)
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024))
        input.frameLength = 1024
        #expect(!converter.convert(input, into: RecordingBuffer(capacity: 100)))
    }

    @Test func missingDeviceThrows() {
        // What AVAudioEngine reports when the Mac has no input device.
        #expect(throws: CaptureError.noInputDevice) { try SampleConverter(from: AVAudioFormat()) }
    }
}
