import Foundation
import Observation
import SpeechEngine
import os

/// Runs one dictation at a time: record, recognize, insert.
///
/// Work is queued, so a new dictation starts only after the previous one has released the microphone and the live
/// session. Every dictation or download has its own ID, and results for an ID that is no longer current are dropped.
@MainActor @Observable public final class DictationController {
    public private(set) var state = DictationState.idle
    public private(set) var transcript = TranscriptAssembler()
    /// Loudness of the latest audio, 0...1.
    public private(set) var level: Float = 0
    public private(set) var recordingStarted: Date?
    public private(set) var isModelLoaded = false

    /// A change during a dictation applies to the next one.
    public var language = DictationLanguage.banglaMixed {
        didSet { if language != oldValue { languageChanged() } }
    }

    /// The language of the current or latest dictation.
    public private(set) var activeLanguage = DictationLanguage.banglaMixed

    /// The newest finished text, inserted or not.
    public private(set) var lastText: String?
    /// Everything that could not be inserted since it was last copied.
    public private(set) var heldText: String?

    private let recognizer: any SpeechRecognizing
    private let capture: any AudioCapturing
    private let inserter: any TextInserting
    private let models: any ModelProviding
    private let idleUnload: Duration

    @ObservationIgnored private var currentID = 0
    /// The end of the queue. It may be an unload, so it is not what `cancel` stops.
    @ObservationIgnored private var lastWork: Task<Void, Never>?
    @ObservationIgnored private var cancellableWork: Task<Void, Never>?
    @ObservationIgnored private var pendingWork = 0
    @ObservationIgnored private var unloadTimer: Task<Void, Never>?
    @ObservationIgnored private var metrics = DictationMetrics()

    /// True when nothing is running, including the cleanup after a cancelled dictation.
    var isSettled: Bool { pendingWork == 0 }

    public init(
        recognizer: any SpeechRecognizing, capture: any AudioCapturing, inserter: any TextInserting,
        models: any ModelProviding, idleUnload: Duration = .seconds(300)
    ) {
        self.recognizer = recognizer
        self.capture = capture
        self.inserter = inserter
        self.models = models
        self.idleUnload = idleUnload
    }

    // MARK: Actions

    /// Starts a dictation, or stops and finishes the current one.
    public func toggle() {
        switch state {
        case .recording: stopRecording()
        case .finalizing, .inserting, .downloading: break
        case .idle, .modelMissing, .holding, .failed: begin()
        }
    }

    /// Discards the current recording or download.
    public func cancel() {
        switch state {
        case .recording, .finalizing, .downloading:
            currentID += 1
            cancellableWork?.cancel()
            state = .idle
            scheduleUnload()
        default: break
        }
    }

    /// Dismisses a message. Held text stays available in `heldText`.
    public func close() {
        switch state {
        case .holding, .failed, .modelMissing: state = .idle
        default: break
        }
    }

    /// Call once the held text has been copied.
    public func discardHeldText() {
        heldText = nil
    }

    public func download() {
        switch state {
        case .modelMissing, .failed(.downloadFailed): break
        default: return
        }
        currentID += 1
        let id = currentID
        let language = language
        state = .downloading(0)
        cancellableWork = enqueue { [self] in
            do {
                try await models.download(for: language) { fraction in
                    Task { @MainActor in self.downloadAdvanced(to: fraction, id: id) }
                }
                finish(id, .idle)
            } catch {
                finish(id, .failed(.downloadFailed))
            }
        }
    }

    private func downloadAdvanced(to fraction: Double, id: Int) {
        guard id == currentID, case .downloading(let shown) = state, fraction > shown else { return }
        state = .downloading(fraction)
    }

    // MARK: One dictation

    private func begin() {
        inserter.rememberTarget()
        unloadTimer?.cancel()
        currentID += 1
        let id = currentID
        let language = language
        activeLanguage = language
        transcript = TranscriptAssembler()
        level = 0
        recordingStarted = .now
        let metrics = DictationMetrics()
        self.metrics = metrics
        state = .recording
        cancellableWork = enqueue { [self] in
            await run(id, language, metrics)
            scheduleUnload()
        }
    }

    private func stopRecording() {
        state = .finalizing
        metrics.stopped()
        // Ends the event stream. If capture has not started yet, `run` sees the new state instead.
        Task { await capture.stop() }
    }

    private func run(_ id: Int, _ language: DictationLanguage, _ metrics: DictationMetrics) async {
        guard isCurrent(id) else { return }
        guard let files = await models.files(for: language) else {
            finish(id, .modelMissing(bytes: await models.missingDownloadBytes(for: language)))
            return
        }
        switch await capture.permission() {
        case .granted: break
        case .denied:
            finish(id, .failed(.microphoneDenied))
            return
        case .undetermined:
            // The permission window takes the focus, so the user starts again once it is gone.
            finish(id, await capture.requestPermission() ? .idle : .failed(.microphoneDenied))
            return
        }
        guard isCurrent(id) else { return }

        // The microphone and the model start side by side. Early speech waits in the buffer.
        let buffer = RecordingBuffer()
        let loading = Task { [recognizer] in
            try await recognizer.load(files)
            try await recognizer.startLive(language)
        }
        let outcome = await recognize(id, language, buffer, loading, metrics)

        metrics.firstAudio(at: buffer.firstAudio)

        // Runs however the dictation ended. Loading comes first, or it could start a session after the cleanup.
        await capture.stop()
        _ = await loading.result
        await recognizer.cancelLive()
        buffer.clear()

        switch outcome {
        case .text(let text):
            await deliver(text, id, metrics)
        case .unusableModel:
            isModelLoaded = false
            await models.removeFiles(for: language)
            finish(id, .modelMissing(bytes: await models.missingDownloadBytes(for: language)))
        case .failed(let failure):
            finish(id, .failed(failure))
        case .cancelled:
            break
        }
        metrics.log(outcome: outcome.name)
    }

    private enum Outcome {
        case text(String), unusableModel, failed(DictationFailure), cancelled

        /// Safe to log: never includes the text.
        var name: String {
            switch self {
            case .text: "text"
            case .unusableModel: "unusableModel"
            case .failed(let failure): "failed.\(failure)"
            case .cancelled: "cancelled"
            }
        }
    }

    private func recognize(
        _ id: Int, _ language: DictationLanguage, _ buffer: RecordingBuffer, _ loading: Task<Void, any Error>,
        _ metrics: DictationMetrics
    ) async -> Outcome {
        let events: AsyncStream<CaptureEvent>
        do {
            events = try await capture.start(into: buffer)
        } catch CaptureError.noInputDevice {
            return .failed(.noInputDevice)
        } catch {
            return .failed(.microphoneFailed)
        }
        guard isCurrent(id) else { return .cancelled }
        // The user may have stopped before capture was running.
        if state != .recording { await capture.stop() }

        let loadingTime = metrics.begin("loadModel")
        do {
            try await loading.value
        } catch SpeechError.loadFailed {
            return .unusableModel
        } catch {
            return .failed(.engine)
        }
        metrics.end(loadingTime)
        isModelLoaded = true

        var position = 0
        for await _ in events {
            guard isCurrent(id) else { return .cancelled }
            level = buffer.level
            position = await showLiveText(id, buffer, from: position)
        }
        guard isCurrent(id) else { return .cancelled }
        if state == .recording {
            // The recording ended by itself: it is full, or the device went away.
            state = .finalizing
            metrics.stopped()
        }
        level = 0
        _ = await showLiveText(id, buffer, from: position)
        // Live recognition is a preview. If it fails, the final pass can still succeed.
        if let last = try? await recognizer.finishLive(), isCurrent(id) { transcript.apply(last) }
        guard isCurrent(id) else { return .cancelled }

        let samples = buffer.takeAll()
        metrics.audioSeconds = Double(samples.count) / 16_000
        let finalTime = metrics.begin("finalPass")
        let words = try? await recognizer.finalPass(samples, language)
        metrics.end(finalTime)
        guard isCurrent(id) else { return .cancelled }

        // Live text stands in only when the pass fails. Live recognition can make up words from silence, so a pass
        // that finds no words means there was no speech.
        let text = words.map(TranscriptAssembler.join) ?? transcript.text
        return text.isEmpty ? .failed(.noSpeech) : .text(text)
    }

    /// Recognizes the audio after `position` and returns the new position.
    private func showLiveText(_ id: Int, _ buffer: RecordingBuffer, from position: Int) async -> Int {
        let samples = buffer.samples(from: position)
        guard !samples.isEmpty else { return position }
        if let events = try? await recognizer.push(samples), isCurrent(id) { transcript.apply(events) }
        return position + samples.count
    }

    private func deliver(_ text: String, _ id: Int, _ metrics: DictationMetrics) async {
        guard isCurrent(id) else { return }
        state = .inserting
        let result = await inserter.insert(text)
        metrics.delivered()
        lastText = text
        switch result {
        case .inserted:
            finish(id, .idle)
        case .held(let reason):
            heldText = heldText.map { "\($0)\n\(text)" } ?? text
            finish(id, .holding(reason))
        }
    }

    // MARK: Bookkeeping

    private func isCurrent(_ id: Int) -> Bool { id == currentID }

    private func finish(_ id: Int, _ newState: DictationState) {
        if isCurrent(id) { state = newState }
    }

    @discardableResult
    private func enqueue(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = lastWork
        pendingWork += 1
        let task = Task {
            await previous?.value
            await work()
            pendingWork -= 1
        }
        lastWork = task
        return task
    }

    // MARK: Memory

    private func scheduleUnload() {
        unloadTimer?.cancel()
        guard !state.isBusy else { return }
        unloadTimer = Task { [weak self, idleUnload] in
            try? await Task.sleep(for: idleUnload)
            guard !Task.isCancelled else { return }
            self?.unloadWhenIdle()
        }
    }

    private func unloadWhenIdle() {
        enqueue { [self] in
            // A dictation may have begun meanwhile. It is queued behind this and needs the model.
            guard !state.isBusy else { return }
            isModelLoaded = false
            await recognizer.unload()
        }
    }

    private func languageChanged() {
        if case .modelMissing = state { state = .idle }
        if !state.isBusy { unloadWhenIdle() }
    }
}
