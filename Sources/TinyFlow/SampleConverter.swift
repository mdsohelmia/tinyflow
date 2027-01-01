import AVFAudio
import Accelerate
import TinyFlowCore

/// Converts microphone audio to 16 kHz mono. Used by one audio thread at a time.
final class SampleConverter: @unchecked Sendable {
    private let converter: AVAudioConverter
    /// The average of all input channels, still at the input's sample rate.
    private var mono: AVAudioPCMBuffer
    private var output: AVAudioPCMBuffer
    private var pending: AVAudioPCMBuffer?

    init(from format: AVAudioFormat) throws {
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CaptureError.noInputDevice }
        guard format.commonFormat == .pcmFormatFloat32,
            let monoFormat = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1),
            let outputFormat = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
            let converter = AVAudioConverter(from: monoFormat, to: outputFormat),
            let mono = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: 8192),
            let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: 8192)
        else { throw CaptureError.conversionUnavailable }
        self.converter = converter
        self.mono = mono
        self.output = output
    }

    /// Returns false once the recording is full.
    func convert(_ buffer: AVAudioPCMBuffer, into recording: RecordingBuffer) -> Bool {
        mix(buffer)
        reserve(&output, Double(buffer.frameLength) * output.format.sampleRate / mono.format.sampleRate + 64)
        pending = mono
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

    /// AVAudioConverter drops channels, or gives silence, when an interface has more than one. The microphone can be on
    /// any of them, so they are averaged here.
    private func mix(_ buffer: AVAudioPCMBuffer) {
        reserve(&mono, Double(buffer.frameLength))
        mono.frameLength = buffer.frameLength
        guard let channels = buffer.floatChannelData, let result = mono.floatChannelData?[0] else { return }
        let frames = vDSP_Length(buffer.frameLength)
        let stride = vDSP_Stride(buffer.stride)
        var share = 1 / Float(buffer.format.channelCount)
        vDSP_vsmul(channels[0], stride, &share, result, 1, frames)
        for channel in 1..<max(1, Int(buffer.format.channelCount)) {
            vDSP_vsma(channels[channel], stride, &share, result, 1, result, 1, frames)
        }
    }

    private func reserve(_ buffer: inout AVAudioPCMBuffer, _ frames: Double) {
        let needed = AVAudioFrameCount(frames.rounded(.up))
        if buffer.frameCapacity < needed,
            let larger = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: needed) { buffer = larger }
    }
}
