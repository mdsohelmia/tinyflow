import Foundation
import SpeechEngine
import Testing
@testable import TinyFlowCore

private let installed = ["bn.tzf", "en-ru-uk.tzf", "silero_vad.onnx"].allSatisfy {
    FileManager.default.fileExists(atPath: ModelStore.defaultDirectory.appending(path: $0).path)
}

/// The real recognizer behind the real controller.
@MainActor @Suite(.serialized, .enabled(if: installed, "models are not installed"))
struct SilenceTests {
    @Test(arguments: DictationLanguage.allCases, [1, 3])
    func silenceInsertsNothing(language: DictationLanguage, seconds: Int) async {
        let capture = FakeCapture()
        let inserter = FakeInserter()
        let controller = DictationController(
            recognizer: TinyASREngine(), capture: capture, inserter: inserter, models: ModelStore())
        controller.language = language
        controller.toggle()
        await eventually("capture starts") { await capture.starts == 1 }
        for _ in 0..<(seconds * 10) { await capture.hear([Float](repeating: 0, count: 1600)) }
        controller.toggle()
        await eventually("ends") { !controller.state.isBusy }
        #expect(controller.state == .failed(.noSpeech))
        #expect(inserter.inserted == [])
    }
}
