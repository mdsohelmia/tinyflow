import os

/// The audio of one dictation, 16 kHz mono, in memory only. The microphone appends while recognition reads.
public final class RecordingBuffer: Sendable {
    private struct Storage {
        var samples: [Float] = []
        var level: Float = 0
        var firstAudio: ContinuousClock.Instant?
    }

    private let storage = OSAllocatedUnfairLock(initialState: Storage())
    private let capacity: Int
    /// Grow a minute at a time. Array's own doubling could reserve twice the cap.
    private static let growth = 960_000

    /// The default holds 10 minutes.
    public init(capacity: Int = 9_600_000) {
        self.capacity = capacity
    }

    /// Keeps what fits. Returns false once the buffer is full.
    public func append(_ samples: UnsafeBufferPointer<Float>) -> Bool {
        var sumOfSquares: Float = 0
        for sample in samples { sumOfSquares += sample * sample }
        let level = samples.isEmpty ? 0 : (sumOfSquares / Float(samples.count)).squareRoot()

        // `samples` is only read while this call runs.
        return storage.withLockUnchecked { storage in
            storage.level = level
            if storage.firstAudio == nil { storage.firstAudio = .now }
            let fitting = samples.prefix(capacity - storage.samples.count)
            let needed = storage.samples.count + fitting.count
            if needed > storage.samples.capacity {
                storage.samples.reserveCapacity(min(max(needed, storage.samples.capacity + Self.growth), capacity))
            }
            storage.samples.append(contentsOf: fitting)
            return storage.samples.count < capacity
        }
    }

    public func samples(from index: Int) -> [Float] {
        storage.withLock { Array($0.samples.dropFirst(index)) }
    }

    /// Hands over all the audio without copying it, leaving the buffer empty.
    public func takeAll() -> [Float] {
        storage.withLock { storage in
            defer { storage.samples = [] }
            return storage.samples
        }
    }

    public func clear() {
        storage.withLock { $0 = Storage() }
    }

    /// When the microphone delivered its first audio.
    public var firstAudio: ContinuousClock.Instant? { storage.withLock { $0.firstAudio } }

    public var count: Int { storage.withLock { $0.samples.count } }

    /// Loudness (RMS) of the most recent audio, 0...1.
    public var level: Float { storage.withLock { $0.level } }
}
