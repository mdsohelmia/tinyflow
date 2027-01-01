import AVFoundation
import TinyFlowCore

/// Records from the default input device into a buffer of 16 kHz mono samples.
actor MicrophoneCapture: AudioCapturing {
    private struct Running {
        let engine: AVAudioEngine
        let buffer: RecordingBuffer
        let events: AsyncStream<CaptureEvent>.Continuation
        let observer: any NSObjectProtocol
    }

    private var running: Running?

    /// Opening a Bluetooth headset's microphone changes its format, which looks like a device change.
    /// A change this early restarts capture. Later ones end the recording.
    private static let settlingSamples = 8_000

    func permission() -> MicrophonePermission {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .undetermined
        default: .denied
        }
    }

    func requestPermission() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    func start(into buffer: RecordingBuffer) throws -> AsyncStream<CaptureEvent> {
        stop()
        let (stream, events) = AsyncStream.makeStream(of: CaptureEvent.self, bufferingPolicy: .bufferingNewest(1))
        do {
            try startEngine(buffer, events)
        } catch {
            events.finish()
            throw error
        }
        return stream
    }

    func stop() {
        guard let running else { return }
        self.running = nil
        NotificationCenter.default.removeObserver(running.observer)
        running.engine.inputNode.removeTap(onBus: 0)
        running.engine.stop()
        running.events.finish()
    }

    private func startEngine(_ buffer: RecordingBuffer, _ events: AsyncStream<CaptureEvent>.Continuation) throws {
        // A new engine each time always sees the current default device and its format.
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // Checked first: installTap raises an Objective-C exception for an unusable format.
        let converter = try SampleConverter(from: format)
        input.installTap(
            onBus: 0, bufferSize: 1024, format: format, block: Self.tap(converter, into: buffer, events))
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        let observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            Task { await self?.configurationChanged() }
        }
        running = Running(engine: engine, buffer: buffer, events: events, observer: observer)
    }

    private func configurationChanged() {
        guard let previous = running, !previous.engine.isRunning else { return }
        running = nil
        NotificationCenter.default.removeObserver(previous.observer)
        previous.engine.inputNode.removeTap(onBus: 0)
        previous.engine.stop()
        if previous.buffer.count < Self.settlingSamples,
            (try? startEngine(previous.buffer, previous.events)) != nil { return }
        previous.events.yield(.interrupted)
        previous.events.finish()
    }

    /// Made outside the actor, because the audio system calls it on its own thread.
    private nonisolated static func tap(
        _ converter: SampleConverter, into buffer: RecordingBuffer, _ events: AsyncStream<CaptureEvent>.Continuation
    ) -> AVAudioNodeTapBlock {
        { @Sendable audio, _ in
            if converter.convert(audio, into: buffer) {
                events.yield(.samples)
            } else {
                events.yield(.full)
                events.finish()
            }
        }
    }
}
