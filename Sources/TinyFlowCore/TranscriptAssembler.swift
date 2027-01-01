import SpeechEngine

/// Builds the live text from TinyASR's events.
public struct TranscriptAssembler: Equatable, Sendable {
    public private(set) var committed = ""
    /// Words that may still change.
    private var tentativeWords: [Word] = []

    public init() {}

    public var tentative: String { Self.join(tentativeWords) }
    public var text: String { Self.append(tentativeWords, to: committed) }

    public mutating func apply(_ events: [LiveEvent]) {
        for event in events {
            switch event {
            case .commit(let words):
                committed = Self.append(words, to: committed)
                tentativeWords = []
            case .replace(let words):
                committed = Self.join(words)
                tentativeWords = []
            case .partial(let open, let tail):
                tentativeWords = open + tail
            case .endOfUtterance:
                break
            }
        }
    }

    public static func join(_ words: [Word]) -> String { append(words, to: "") }

    private static func append(_ words: [Word], to text: String) -> String {
        words.reduce(into: text) { text, word in
            if !text.isEmpty && !word.join { text += " " }
            text += word.text
        }
    }
}
