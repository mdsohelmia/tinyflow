import SpeechEngine

/// What the controller needs from the rest of the app. Tests replace each of these.

public protocol ModelProviding: Actor {
    /// Nil when anything is missing.
    func files(for language: DictationLanguage) -> ModelFiles?
    func missingDownloadBytes(for language: DictationLanguage) -> Int64
    func download(for language: DictationLanguage, progress: @escaping @Sendable (Double) -> Void) async throws
    func removeFiles(for language: DictationLanguage)
}

extension ModelStore: ModelProviding {}

public enum CaptureEvent: Sendable {
    case samples
    /// The buffer reached its limit. The stream ends after this.
    case full
    /// The input device changed or went away. The stream ends after this.
    case interrupted
}

public enum CaptureError: Error { case noInputDevice, conversionUnavailable }

public enum MicrophonePermission: Sendable { case granted, denied, undetermined }

public protocol AudioCapturing: Actor {
    func permission() -> MicrophonePermission
    func requestPermission() async -> Bool
    func start(into buffer: RecordingBuffer) throws -> AsyncStream<CaptureEvent>
    /// Ends the stream. Safe to call when not running.
    func stop()
}

/// Why finished text was not inserted.
public enum HoldReason: Sendable { case noAccessibility, targetChanged, secureField, unsupported, unconfirmed }

public enum InsertionResult: Equatable, Sendable { case inserted, held(HoldReason) }

@MainActor public protocol TextInserting: AnyObject {
    /// Remembers where the user is typing right now.
    func rememberTarget()
    /// Inserts only if the remembered place is still focused.
    func insert(_ text: String) async -> InsertionResult
}

public enum DictationFailure: Sendable { case microphoneDenied, microphoneFailed, noInputDevice, noSpeech, downloadFailed, engine }

public enum DictationState: Equatable, Sendable {
    case idle
    case modelMissing(bytes: Int64)
    case downloading(Double)
    case recording, finalizing, inserting
    case holding(HoldReason)
    case failed(DictationFailure)

    /// A dictation is under way.
    public var isBusy: Bool {
        switch self {
        case .recording, .finalizing, .inserting: true
        default: false
        }
    }
}
