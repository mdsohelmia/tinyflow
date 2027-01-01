import AVFAudio
import TinyFlowCore

/// Converts microphone audio to 16 kHz mono. Used by one audio thread at a time.
final class SampleConverter: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let outputFormat: AVAudioFormat
    private var output: AVAudioPCMBuffer
    private var pending: AVAudioPCMBuffer?

    init(from format: AVAudioFormat) throws {
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CaptureError.noInputDevice }
        guard let outputFormat = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
            let converter = AVAudioConverter(from: format, to: outputFormat),
            let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: 4096)
        else { throw CaptureError.conversionUnavailable }
        self.converter = converter
        self.outputFormat = outputFormat
        self.output = output
    }

    /// Returns false once the recording is full.
    func convert(_ buffer: AVAudioPCMBuffer, into recording: RecordingBuffer) -> Bool {
        let ratio = outputFormat.sampleRate / buffer.format.sampleRate
        let needed = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        if output.frameCapacity < needed, let larger = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: needed) {
            output = larger
        }
        pending = buffer
        // Saying "no data now" rather than "end" keeps the resampler's state for the next buffer.
        _ = converter.convert(to: output, error: nil) { _, status in
            guard let next = self.pending else {
                status.pointee = .noDataNow
                return nil
            }
            self.pending = nil
            status.pointee = .haveData
            return next
        }
        guard output.frameLength > 0, let samples = output.floatChannelData?[0] else { return true }
        return recording.append(UnsafeBufferPointer(start: samples, count: Int(output.frameLength)))
    }
}
