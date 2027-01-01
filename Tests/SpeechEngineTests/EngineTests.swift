import Foundation
import Testing
@testable import SpeechEngine

/// These run against the real library and models. Install the models with
/// `TINYFLOW_NETWORK_TESTS=1 swift test --filter realDownload`, or by using the app.
private let modelFolder = URL.applicationSupportDirectory.appending(path: "TinyFlow/Models")
private func installed(_ name: String) -> ModelFiles? {
    let files = ModelFiles(
        recognizer: modelFolder.appending(path: name), vad: modelFolder.appending(path: "silero_vad.onnx"))
    let exist = [files.recognizer, files.vad].allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
    return exist ? files : nil
}
private let bangla = installed("bn.tzf")
private let english = installed("en-ru-uk.tzf")
private func hasVoice(_ name: String) -> Bool {
    ((try? run("/usr/bin/say", "-v", "?")) ?? "").contains(name + " ")
}

@Suite(.serialized, .enabled(if: bangla != nil && english != nil, "models are not installed"))
struct EngineTests {
    let engine = TinyASREngine()

    @Test(.enabled(if: hasVoice("Aman"))) func englishClip() async throws {
        let clip = try speak("Please schedule the product meeting for next Monday.", voice: "Aman")
        try await engine.load(#require(english))
        let text = try await engine.finalPass(clip, .english).map(\.text).joined(separator: " ").lowercased()
        #expect(text.contains("product meeting"))
    }

    @Test(.enabled(if: hasVoice("Piya"))) func banglaClip() async throws {
        let clip = try speak("আজকে সকালে আমি অফিসে যাচ্ছি।", voice: "Piya")
        try await engine.load(#require(bangla))
        let text = try await engine.finalPass(clip, .banglaMixed).map(\.text).joined(separator: " ")
        #expect(text.contains("সকালে"))
        #expect(text.contains("অফিসে"))
    }

    @Test(.enabled(if: hasVoice("Aman"))) func liveEventsArriveWhileSpeaking() async throws {
        let clip = try speak("Please schedule the product meeting for next Monday.", voice: "Aman")
        try await engine.load(#require(english))
        try await engine.startLive(.english)
        var sawWords = false
        for start in stride(from: 0, to: clip.count, by: 4096) {
            for event in try await engine.push(Array(clip[start..<min(start + 4096, clip.count)])) {
                switch event {
                case .commit(let words), .replace(let words): sawWords = sawWords || !words.isEmpty
                case .partial(let open, let tail): sawWords = sawWords || !(open + tail).isEmpty
                case .endOfUtterance: break
                }
            }
        }
        #expect(sawWords)
        _ = try await engine.finishLive()
        await #expect(throws: SpeechError.notLoaded) { try await engine.push([0]) }
    }

    /// Prints timings for docs/measurements.md: TINYFLOW_BENCHMARK=1 swift test --filter finalPassTimings
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TINYFLOW_BENCHMARK"] == "1"))
    func finalPassTimings() async throws {
        let bengali = try speak("আজকে সকালে আমি অফিসে যাওয়ার পথে অনেক বৃষ্টি পেয়েছি। ", voice: "Piya")
        let american = try speak("Please schedule the product meeting for next Monday, and send the notes. ", voice: "Aman")
        for (language, files, clip) in [(DictationLanguage.banglaMixed, bangla, bengali), (.english, english, american)] {
            let start = ContinuousClock.now
            try await engine.load(#require(files))
            print("BENCH \(language.code) load \((ContinuousClock.now - start) / .milliseconds(1)) ms")
            for seconds in [10, 60] {
                let samples = (0..<seconds * 16_000).map { clip[$0 % clip.count] }
                var times: [Double] = []
                for _ in 0..<5 {
                    let start = ContinuousClock.now
                    _ = try await engine.finalPass(samples, language)
                    times.append((ContinuousClock.now - start) / .milliseconds(1))
                }
                print("BENCH \(language.code) final \(seconds)s: \(times.sorted().map { Int($0) }) ms")
            }
        }
    }

    @Test func silentAndTinyInputGivesNoWords() async throws {
        try await engine.load(#require(english))
        for count in [0, 100, 16_000] {
            #expect(try await engine.finalPass([Float](repeating: 0, count: count), .english) == [])
            try await engine.startLive(.english)
            _ = try await engine.push([Float](repeating: 0, count: count))
            _ = try await engine.finishLive()
        }
    }

    @Test func cancelledFinalPassThrows() async throws {
        try await engine.load(#require(english))
        let noise = (0..<960_000).map { _ in Float.random(in: -0.1...0.1) }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await engine.finalPass(noise, .english)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try await engine.finalPass([0, 0], .english) == [])
    }

    @Test func corruptModelThrows() async throws {
        let bad = FileManager.default.temporaryDirectory.appending(path: "bad-\(UUID()).tzf")
        defer { try? FileManager.default.removeItem(at: bad) }
        try Data((0..<5000).map { _ in UInt8.random(in: 0...255) }).write(to: bad)
        let files = ModelFiles(recognizer: bad, vad: try #require(english).vad)
        let error = await #expect(throws: SpeechError.self) { try await engine.load(files) }
        guard case .loadFailed = error else { Issue.record("unexpected error"); return }
    }

    @Test func switchingAndUnloading() async throws {
        try await engine.load(#require(english))
        await #expect(throws: SpeechError.self) { try await engine.startLive(.banglaMixed) }
        try await engine.load(#require(bangla))
        try await engine.startLive(.banglaMixed)
        await engine.cancelLive()
        await engine.unload()
        await #expect(throws: SpeechError.notLoaded) { try await engine.startLive(.banglaMixed) }
        await #expect(throws: SpeechError.notLoaded) { try await engine.finalPass([0], .banglaMixed) }
    }
}

@Test func pushWithoutModelThrows() async {
    await #expect(throws: SpeechError.notLoaded) { try await TinyASREngine().push([0]) }
}

@discardableResult
private func run(_ tool: String, _ arguments: String...) throws -> String {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(filePath: tool)
    process.arguments = arguments
    process.standardOutput = output
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

/// A spoken clip as 16 kHz mono samples.
private func speak(_ text: String, voice: String) throws -> [Float] {
    let base = FileManager.default.temporaryDirectory.appending(path: "speech-\(UUID())").path
    defer { for type in ["aiff", "wav"] { try? FileManager.default.removeItem(atPath: "\(base).\(type)") } }
    try run("/usr/bin/say", "-v", voice, "-o", "\(base).aiff", text)
    try run("/usr/bin/afconvert", "-f", "WAVE", "-d", "LEF32@16000", "-c", "1", "\(base).aiff", "\(base).wav")
    let data = try Data(contentsOf: URL(filePath: "\(base).wav"))
    let header = try #require(data.range(of: Data("data".utf8)))
    let body = data[(header.upperBound + 4)...]
    return body.withUnsafeBytes { raw in
        (0..<raw.count / 4).map { raw.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) }
    }
}
