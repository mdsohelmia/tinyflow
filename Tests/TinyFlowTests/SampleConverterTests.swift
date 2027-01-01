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
