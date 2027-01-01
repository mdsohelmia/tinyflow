import os

/// Timings of one dictation, for Instruments and one log line. Holds no transcript text.
@MainActor final class DictationMetrics {
    private static let signposter = OSSignposter(subsystem: "dev.tinyflow.TinyFlow", category: "dictation")
    private static let logger = Logger(subsystem: "dev.tinyflow.TinyFlow", category: "dictation")

    struct Interval {
        let name: StaticString
        let start: ContinuousClock.Instant
        let state: OSSignpostIntervalState
    }

    var audioSeconds = 0.0
    private var milliseconds: [String: Double] = [:]
    private var firstAudio: Interval?
    private var stopToInserted: Interval?

    init() { firstAudio = begin("shortcutToFirstAudio") }

    func begin(_ name: StaticString) -> Interval {
        Interval(name: name, start: .now, state: Self.signposter.beginInterval(name))
    }

    func end(_ interval: Interval) {
        Self.signposter.endInterval(interval.name, interval.state)
        milliseconds["\(interval.name)"] = (ContinuousClock.now - interval.start) / .milliseconds(1)
    }

    func heardAudio() {
        if let firstAudio { end(firstAudio) }
        firstAudio = nil
    }

    func stopped() { stopToInserted = begin("stopToInserted") }

    func delivered() {
        if let stopToInserted { end(stopToInserted) }
        stopToInserted = nil
    }

    func log(outcome: String) {
        let timings = milliseconds.sorted { $0.key < $1.key }
            .map { "\($0.key)=\(Int($0.value.rounded()))ms" }.joined(separator: " ")
        Self.logger.notice(
            "dictation \(outcome, privacy: .public) audio=\(self.audioSeconds, format: .fixed(precision: 1), privacy: .public)s \(timings, privacy: .public)")
    }
}
