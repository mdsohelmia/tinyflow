import SpeechEngine
import Testing
@testable import TinyFlowCore

func word(_ text: String, join: Bool = false) -> Word { Word(text: text, start: 0, end: 0, join: join) }

@Suite struct TranscriptAssemblerTests {
    @Test func joinsWithSpacesExceptWhereToldNotTo() {
        #expect(TranscriptAssembler.join([word("আমি"), word("যাব"), word("।", join: true)]) == "আমি যাব।")
        #expect(TranscriptAssembler.join([]) == "")
    }

    @Test func partialsReplaceEachOtherAndCommitsAppend() {
        var transcript = TranscriptAssembler()
        transcript.apply([.partial(open: [word("He")], tail: [word("lo")])])
        #expect(transcript.tentative == "He lo")
        #expect(transcript.text == "He lo")
        transcript.apply([.partial(open: [word("Hello")], tail: [])])
        #expect(transcript.text == "Hello")
        transcript.apply([.commit([word("Hello.")])])
        #expect(transcript.committed == "Hello.")
        #expect(transcript.tentative == "")
        transcript.apply([.commit([word("How")]), .partial(open: [], tail: [word("are")])])
        #expect(transcript.committed == "Hello. How")
        #expect(transcript.text == "Hello. How are")
    }

    @Test func replaceOverridesEverythingCommitted() {
        var transcript = TranscriptAssembler()
        transcript.apply([.commit([word("one")]), .replace([word("two")]), .endOfUtterance(at: 1, probability: 1)])
        #expect(transcript.text == "two")
    }

    @Test func committedPunctuationJoinsThePreviousCommit() {
        var transcript = TranscriptAssembler()
        transcript.apply([.commit([word("যাব")]), .commit([word("।", join: true)])])
        #expect(transcript.committed == "যাব।")
    }
}
