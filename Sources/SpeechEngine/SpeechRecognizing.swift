/// A speech recognizer that holds at most one model and one live session.
public protocol SpeechRecognizing: Actor {
    /// Does nothing when these files are already loaded. Otherwise unloads the current model first.
    func load(_ files: ModelFiles) throws
    func startLive(_ language: DictationLanguage) throws
    /// Takes mono 16 kHz samples in -1...1.
    func push(_ samples: [Float]) throws -> [LiveEvent]
    /// Ends the live session and returns its last events.
    func finishLive() throws -> [LiveEvent]
    func cancelLive()
    /// Recognizes a whole recording with full context. Throws `CancellationError` if the calling task is cancelled.
    func finalPass(_ samples: [Float], _ language: DictationLanguage) throws -> [Word]
    func unload()
}
