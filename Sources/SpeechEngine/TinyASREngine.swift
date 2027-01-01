import CTinyASR
import Darwin
import Dispatch

public enum TinyASRLibrary {
    /// Version of the linked TinyASR library. Model files must be made for this version or an earlier one.
    public static var version: UInt32 { tinyasr_version() }
}

/// Runs TinyASR on its own serial queue, because its calls block and its objects are not thread-safe.
public actor TinyASREngine: SpeechRecognizing {
    private let queue = DispatchSerialQueue(label: "dev.tinyflow.asr", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private var loaded: (files: ModelFiles, models: Models)?
    private var live: LiveSession?

    public init() {}

    public func load(_ files: ModelFiles) throws {
        if loaded?.files == files { return }
        unload()
        loaded = (files, try Models(files))
    }

    public func startLive(_ language: DictationLanguage) throws {
        guard let loaded else { throw SpeechError.notLoaded }
        live = nil
        live = try LiveSession(loaded.models, language)
    }

    public func push(_ samples: [Float]) throws -> [LiveEvent] {
        guard let live else { throw SpeechError.notLoaded }
        return try decodeEvents(live.push(samples))
    }

    public func finishLive() throws -> [LiveEvent] {
        guard let live else { throw SpeechError.notLoaded }
        self.live = nil
        return try decodeEvents(live.finish())
    }

    public func cancelLive() {
        live = nil
    }

    public func finalPass(_ samples: [Float], _ language: DictationLanguage) throws -> [Word] {
        guard let loaded else { throw SpeechError.notLoaded }
        let pass = try FilePass(loaded.models, language)
        var words: [Word] = []
        // Ten seconds at a time, so a cancelled dictation stops soon.
        let step = 160_000
        for start in stride(from: 0, to: samples.count, by: step) {
            try Task.checkCancellation()
            pass.push(samples[start..<min(start + step, samples.count)])
            while let json = pass.next() { words += try decodeWords(json) }
        }
        try Task.checkCancellation()
        pass.finish()
        while let json = pass.next() {
            words += try decodeWords(json)
            try Task.checkCancellation()
        }
        return words
    }

    public func unload() {
        live = nil
        loaded = nil
    }
}

// Each class below owns one C object and frees it. Sessions keep their models alive.

private final class Models {
    let pointer: OpaquePointer

    init(_ files: ModelFiles) throws {
        let (pointer, message) = withErrorBuffer { error, size in
            tinyasr_load_file(files.recognizer.path, files.vad.path, error, size)
        }
        guard let pointer else { throw SpeechError.loadFailed(message) }
        self.pointer = pointer
        tinyasr_set_threads(pointer, Self.performanceCores)
    }

    deinit { tinyasr_free(pointer) }

    private static var performanceCores: UInt32 {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nil, 0) == 0, count > 0 else { return 1 }
        return UInt32(count)
    }
}

private final class LiveSession {
    private let models: Models
    private let pointer: OpaquePointer

    init(_ models: Models, _ language: DictationLanguage) throws {
        let (pointer, message) = withErrorBuffer { error, size in
            tinyasr_session_new(models.pointer, language.code, nil, 0, 0, error, size)
        }
        guard let pointer else { throw SpeechError.sessionFailed(message) }
        self.models = models
        self.pointer = pointer
    }

    deinit { tinyasr_session_free(pointer) }

    func push(_ samples: [Float]) -> String {
        samples.withUnsafeBufferPointer { copy(tinyasr_session_push(pointer, $0.baseAddress, $0.count)) ?? "[]" }
    }

    func finish() -> String { copy(tinyasr_session_finish(pointer)) ?? "[]" }
}

private final class FilePass {
    private let models: Models
    private let pointer: OpaquePointer

    init(_ models: Models, _ language: DictationLanguage) throws {
        let (pointer, message) = withErrorBuffer { error, size in
            tinyasr_file_new(models.pointer, language.code, 0, error, size)
        }
        guard let pointer else { throw SpeechError.sessionFailed(message) }
        self.models = models
        self.pointer = pointer
    }

    deinit { tinyasr_file_free(pointer) }

    func push(_ samples: ArraySlice<Float>) {
        samples.withUnsafeBufferPointer { tinyasr_file_push(pointer, $0.baseAddress, $0.count) }
    }

    func finish() { tinyasr_file_finish(pointer) }
    func next() -> String? { copy(tinyasr_file_next(pointer)) }
}

/// TinyASR reuses its strings on the next call, so they are always copied.
private func copy(_ string: UnsafePointer<CChar>?) -> String? { string.map { String(cString: $0) } }

private func withErrorBuffer(
    _ body: (UnsafeMutablePointer<CChar>, Int) -> OpaquePointer?
) -> (OpaquePointer?, String) {
    withUnsafeTemporaryAllocation(of: CChar.self, capacity: 512) { buffer in
        buffer.initialize(repeating: 0)
        let result = body(buffer.baseAddress!, buffer.count)
        return (result, String(cString: buffer.baseAddress!))
    }
}
