import Dispatch
import Foundation
import SpeechEngine
import Testing
@testable import TinyFlowCore

/// Blocks a fake's own queue until opened. Starts open.
final class Gate: @unchecked Sendable {
    private let condition = NSCondition()
    private var isOpen = true
    func close() { condition.withLock { isOpen = false } }
    func open() { condition.withLock { isOpen = true; condition.broadcast() } }
    func wait() { condition.withLock { while !isOpen { condition.wait() } } }
}

actor FakeRecognizer: SpeechRecognizing {
    private let queue = DispatchSerialQueue(label: "fake.recognizer")
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    nonisolated let loadGate = Gate()
    nonisolated let finalGate = Gate()
    var loadError: SpeechError?
    var liveEvents: [LiveEvent] = []
    var final: Result<[Word], SpeechError> = .success([])
    private(set) var loaded: ModelFiles?
    private(set) var isLive = false
    private(set) var pushed: [Float] = []
    private(set) var finalInputs: [(samples: [Float], language: DictationLanguage)] = []

    func set(live: [LiveEvent] = [], final: Result<[Word], SpeechError>) {
        liveEvents = live
        self.final = final
    }
    func failLoading() { loadError = .loadFailed("bad file") }

    func load(_ files: ModelFiles) throws {
        loadGate.wait()
        if let loadError { throw loadError }
        loaded = files
    }
    func startLive(_ language: DictationLanguage) throws { isLive = true; pushed = [] }
    func push(_ samples: [Float]) throws -> [LiveEvent] {
        guard isLive else { throw SpeechError.notLoaded }
        pushed += samples
        return samples.isEmpty ? [] : liveEvents
    }
    func finishLive() throws -> [LiveEvent] { isLive = false; return [] }
    func cancelLive() { isLive = false }
    func finalPass(_ samples: [Float], _ language: DictationLanguage) throws -> [Word] {
        finalInputs.append((samples, language))
        finalGate.wait()
        return try final.get()
    }
    func unload() { loaded = nil }
}

actor FakeCapture: AudioCapturing {
    private let queue = DispatchSerialQueue(label: "fake.capture")
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    nonisolated let startGate = Gate()
    var status = MicrophonePermission.granted
    var startError: CaptureError?
    private(set) var starts = 0
    private(set) var isRunning = false
    private(set) var buffer: RecordingBuffer?
    private var continuation: AsyncStream<CaptureEvent>.Continuation?

    func set(status: MicrophonePermission) { self.status = status }
    func set(startError: CaptureError) { self.startError = startError }

    func permission() -> MicrophonePermission { status }
    func requestPermission() async -> Bool { status = .granted; return true }
    func start(into buffer: RecordingBuffer) throws -> AsyncStream<CaptureEvent> {
        startGate.wait()
        if let startError { throw startError }
        starts += 1
        isRunning = true
        self.buffer = buffer
        let (stream, continuation) = AsyncStream.makeStream(of: CaptureEvent.self, bufferingPolicy: .bufferingNewest(1))
        self.continuation = continuation
        return stream
    }
    func stop() {
        isRunning = false
        continuation?.finish()
    }

    func hear(_ samples: [Float]) {
        _ = samples.withUnsafeBufferPointer { buffer!.append($0) }
        continuation?.yield(.samples)
    }
    func end(_ event: CaptureEvent) {
        continuation?.yield(event)
        continuation?.finish()
    }
}

@MainActor final class FakeInserter: TextInserting {
    var result = InsertionResult.inserted
    private(set) var inserted: [String] = []
    private(set) var remembered = 0
    var onRemember: () -> Void = {}
    func rememberTarget() { remembered += 1; onRemember() }
    func insert(_ text: String) async -> InsertionResult { inserted.append(text); return result }
}

actor FakeModels: ModelProviding {
    private var installed: Bool
    private(set) var removed: [DictationLanguage] = []
    private var downloadError: (any Error)?
    private var hangs = false
    init(installed: Bool = true) { self.installed = installed }
    func failDownloads() { downloadError = ModelStoreError.downloadFailed }
    func hang() { hangs = true }

    func files(for language: DictationLanguage) -> ModelFiles? {
        installed
            ? ModelFiles(recognizer: URL(filePath: "/\(language.code)"), vad: URL(filePath: "/vad")) : nil
    }
    func missingDownloadBytes(for language: DictationLanguage) -> Int64 { installed ? 0 : 1234 }
    func download(for language: DictationLanguage, progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(0.5)
        if hangs { try await Task.sleep(for: .seconds(60)) }
        if let downloadError { throw downloadError }
        installed = true
    }
    func removeFiles(for language: DictationLanguage) { removed.append(language); installed = false }
}

/// Waits for a condition instead of sleeping for a fixed time.
@MainActor func eventually(
    _ what: Comment, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () async -> Bool
) async {
    let deadline = ContinuousClock.now + .seconds(5)
    while ContinuousClock.now < deadline {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(1))
    }
    Issue.record(what, sourceLocation: sourceLocation)
}
