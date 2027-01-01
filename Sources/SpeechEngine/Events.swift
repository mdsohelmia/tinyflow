import Foundation

public struct Word: Equatable, Sendable, Decodable {
    public let text: String
    /// Seconds from the start of the audio.
    public let start: Double
    public let end: Double
    /// True when no space goes before this word.
    public let join: Bool

    public init(text: String, start: Double, end: Double, join: Bool) {
        self.text = text
        self.start = start
        self.end = end
        self.join = join
    }

    private enum Key: CodingKey { case text, start, end, join }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        text = try values.decode(String.self, forKey: .text)
        start = try values.decode(Double.self, forKey: .start)
        end = try values.decode(Double.self, forKey: .end)
        join = try values.decodeIfPresent(Bool.self, forKey: .join) ?? false
    }
}

public enum LiveEvent: Equatable, Sendable {
    /// Final words to append.
    case commit([Word])
    /// Replaces everything committed so far.
    case replace([Word])
    /// Words that may still change. Replaces the previous partial.
    case partial(open: [Word], tail: [Word])
    case endOfUtterance(at: Double, probability: Double)
}

public enum SpeechError: Error, Equatable {
    case loadFailed(String)
    case notLoaded
    case sessionFailed(String)
    case badResponse
}

/// Decodes TinyASR's event list. Event types this version doesn't know are skipped.
func decodeEvents(_ json: String) throws -> [LiveEvent] {
    try decode([RawEvent].self, json).compactMap(\.event)
}

func decodeWords(_ json: String) throws -> [Word] {
    try decode([Word].self, json)
}

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    do {
        return try JSONDecoder().decode(type, from: Data(json.utf8))
    } catch {
        // The decoding error can quote the transcript, so it goes no further.
        throw SpeechError.badResponse
    }
}

private struct RawEvent: Decodable {
    let event: LiveEvent?

    private enum Key: CodingKey { case type, words, open, tail, at, p }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        func words(_ key: Key) throws -> [Word] { try values.decode([Word].self, forKey: key) }
        switch try values.decode(String.self, forKey: .type) {
        case "commit": event = .commit(try words(.words))
        case "replace": event = .replace(try words(.words))
        case "partial": event = .partial(open: try words(.open), tail: try words(.tail))
        case "eou":
            event = .endOfUtterance(
                at: try values.decode(Double.self, forKey: .at),
                probability: try values.decode(Double.self, forKey: .p))
        default: event = nil
        }
    }
}
