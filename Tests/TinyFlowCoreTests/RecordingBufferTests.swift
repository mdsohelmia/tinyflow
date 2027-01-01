import Testing
@testable import TinyFlowCore

@Suite struct RecordingBufferTests {
    private func append(_ values: [Float], to buffer: RecordingBuffer) -> Bool {
        values.withUnsafeBufferPointer { buffer.append($0) }
    }

    @Test func keepsWhatFitsAndReportsFull() {
        let buffer = RecordingBuffer(capacity: 5)
        #expect(append([1, 2, 3], to: buffer))
        #expect(!append([4, 5, 6], to: buffer))
        #expect(buffer.count == 5)
        #expect(buffer.samples(from: 3) == [4, 5])
        #expect(buffer.samples(from: 5) == [])
    }

    @Test func takeAllEmptiesTheBuffer() {
        let buffer = RecordingBuffer(capacity: 5)
        _ = append([1, 2], to: buffer)
        #expect(buffer.takeAll() == [1, 2])
        #expect(buffer.count == 0)
        #expect(append([3], to: buffer))
        buffer.clear()
        #expect(buffer.count == 0)
    }

    @Test func remembersWhenAudioFirstArrived() throws {
        let buffer = RecordingBuffer()
        #expect(buffer.firstAudio == nil)
        _ = append([1], to: buffer)
        let first = try #require(buffer.firstAudio)
        _ = append([1], to: buffer)
        #expect(buffer.firstAudio == first)
    }

    @Test func levelIsTheLoudnessOfTheLatestAudio() {
        let buffer = RecordingBuffer()
        _ = append([0.5, -0.5], to: buffer)
        #expect(buffer.level == 0.5)
        _ = append([0, 0], to: buffer)
        #expect(buffer.level == 0)
    }
}
