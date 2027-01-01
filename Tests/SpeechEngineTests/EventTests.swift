import Testing
@testable import SpeechEngine

@Suite struct EventTests {
    @Test func decodesCommit() throws {
        let json = #"[{"type":"commit","words":[{"text":"Hello,","start":0.52,"end":0.9}]}]"#
        #expect(try decodeEvents(json) == [.commit([Word(text: "Hello,", start: 0.52, end: 0.9, join: false)])])
    }

    @Test func decodesBanglaPartialAndJoin() throws {
        let json = #"[{"type":"partial","open":[{"text":"আমি","start":0,"end":1}],"tail":[{"text":"।","start":1,"end":1,"join":true}]}]"#
        #expect(try decodeEvents(json) == [
            .partial(
                open: [Word(text: "আমি", start: 0, end: 1, join: false)],
                tail: [Word(text: "।", start: 1, end: 1, join: true)])
        ])
    }

    @Test func decodesReplace() throws {
        #expect(try decodeEvents(#"[{"type":"replace","words":[]}]"#) == [.replace([])])
    }

    @Test func skipsUnknownEvents() throws {
        let json = #"[{"type":"eou","at":3.1,"p":0.93},{"type":"future"}]"#
        #expect(try decodeEvents(json) == [.endOfUtterance(at: 3.1, probability: 0.93)])
        #expect(try decodeEvents("[]") == [])
    }

    @Test func malformedJSONThrows() {
        #expect(throws: SpeechError.badResponse) { try decodeEvents("[{") }
        #expect(throws: SpeechError.badResponse) { try decodeEvents(#"[{"type":"commit"}]"#) }
    }
}
