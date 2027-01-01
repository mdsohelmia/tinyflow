import SpeechEngine
import TinyFlowCore

enum HUDText {
    static func download(_ language: DictationLanguage, bytes: Int64) -> String {
        "Download \(language.displayName) model (\(Int((Double(bytes) / 1_000_000).rounded())) MB)"
    }

    static func message(_ reason: HoldReason) -> String {
        switch reason {
        case .noAccessibility: "Allow TinyFlow in Accessibility settings to insert text."
        case .targetChanged: "You switched away, so nothing was inserted."
        case .secureField: "TinyFlow doesn't type into password fields."
        case .unsupported: "This app doesn't accept direct insertion. Copy the text instead."
        case .unconfirmed: "The text may already have been inserted. Check before pasting."
        }
    }

    static func message(_ failure: DictationFailure) -> String {
        switch failure {
        case .noSpeech: "No speech heard."
        case .noInputDevice: "No microphone found."
        case .microphoneDenied: "TinyFlow needs microphone access."
        case .microphoneFailed: "The microphone could not start. Try again."
        case .downloadFailed: "The download failed. Try again."
        case .engine: "Speech recognition failed."
        }
    }
}
