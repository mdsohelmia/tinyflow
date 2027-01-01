import Foundation

public enum DictationLanguage: String, CaseIterable, Sendable {
    /// Bangla, including speech mixed with English. English words come out in Bangla script.
    case banglaMixed
    case english

    /// The code TinyASR knows this language by.
    public var code: String {
        switch self {
        case .banglaMixed: "bn"
        case .english: "en"
        }
    }

    public var displayName: String {
        switch self {
        case .banglaMixed: "Bangla / mixed"
        case .english: "English"
        }
    }
}

/// Unpacked model files on disk.
public struct ModelFiles: Equatable, Sendable {
    public let recognizer: URL
    public let vad: URL

    public init(recognizer: URL, vad: URL) {
        self.recognizer = recognizer
        self.vad = vad
    }
}
