import Foundation
import SpeechEngine
import Testing
@testable import TinyFlowCore

@MainActor @Suite struct DictationControllerTests {
    let recognizer = FakeRecognizer()
    let capture = FakeCapture()
    let inserter = FakeInserter()

    private func makeController(
        models: FakeModels = FakeModels(), idleUnload: Duration = .seconds(300)
    ) -> DictationController {
        DictationController(
            recognizer: recognizer, capture: capture, inserter: inserter, models: models, idleUnload: idleUnload)
    }

    private func startRecording(_ controller: DictationController, hearing samples: [Float] = [0.1, 0.2]) async {
        let before = await capture.starts
        controller.toggle()
        await eventually("capture starts") { await capture.starts == before + 1 }
        await capture.hear(samples)
        await eventually("live recognition catches up") { await recognizer.pushed == samples }
    }

    private func dictate(_ controller: DictationController, _ text: String, _ result: InsertionResult) async {
        await recognizer.set(final: .success([word(text)]))
        inserter.result = result
        let before = inserter.inserted.count
        await startRecording(controller)
        controller.toggle()
        await eventually("dictation ends") { inserter.inserted.count == before + 1 && !controller.state.isBusy }
    }

    // MARK: The loop

    @Test func fullLoopInsertsFinalPassText() async {
        let controller = makeController()
        await recognizer.set(live: [.partial(open: [word("helo")], tail: [])], final: .success([word("Hello.")]))
        #expect(controller.state == .idle)
        await startRecording(controller)
        #expect(controller.state == .recording)
        #expect(controller.recordingStarted != nil)
        await eventually("live text shows") { controller.transcript.text == "helo" }
        #expect(controller.level > 0)

        controller.toggle()
        #expect(controller.state == .finalizing)
        await eventually("returns to idle") { controller.state == .idle }
        #expect(inserter.inserted == ["Hello."])
        #expect(controller.lastText == "Hello.")
        #expect(await recognizer.finalInputs.map(\.samples) == [[0.1, 0.2]])
        #expect(await capture.buffer?.count == 0)
        #expect(await !capture.isRunning)
    }

    @Test func targetIsRememberedBeforeCapture() async {
        let controller = makeController()
        var stateWhenRemembered: DictationState?
        inserter.onRemember = { stateWhenRemembered = controller.state }
        controller.toggle()
        #expect(stateWhenRemembered == .idle)
        #expect(controller.state == .recording)
        controller.cancel()
    }

    /// Live recognition can make up a word from silence. The final pass has the last say.
    @Test func emptyFinalPassMeansNoSpeechDespiteLiveText() async {
        let controller = makeController()
        await recognizer.set(live: [.partial(open: [word("made up")], tail: [])], final: .success([]))
        await startRecording(controller)
        controller.toggle()
        await eventually("reports no speech") { controller.state == .failed(.noSpeech) }
        #expect(inserter.inserted == [])
    }

    @Test func failedFinalPassFallsBackToLiveText() async {
        let controller = makeController()
        await recognizer.set(live: [.partial(open: [word("live")], tail: [])], final: .failure(.badResponse))
        await startRecording(controller)
        controller.toggle()
        await eventually("inserts") { controller.state == .idle }
        #expect(inserter.inserted == ["live"])
    }

    @Test func noWordsAtAllFailsWithNoSpeech() async {
        let controller = makeController()
        await startRecording(controller)
        controller.toggle()
        await eventually("reports no speech") { controller.state == .failed(.noSpeech) }
        #expect(inserter.inserted == [])
        controller.close()
        #expect(controller.state == .idle)
    }

    // MARK: Timing

    @Test func doublePressBeforeCaptureStarts() async {
        let controller = makeController()
        capture.startGate.close()
        controller.toggle()
        controller.toggle()
        #expect(controller.state == .finalizing)
        capture.startGate.open()
        await eventually("ends without speech") { controller.state == .failed(.noSpeech) }
        #expect(await !capture.isRunning)

        await startRecording(controller)
        #expect(controller.state == .recording)
        controller.cancel()
    }

    @Test func toggleWhileFinalizingIsIgnored() async {
        let controller = makeController()
        await recognizer.set(final: .success([word("once")]))
        recognizer.finalGate.close()
        await startRecording(controller)
        controller.toggle()
        controller.toggle()
        #expect(controller.state == .finalizing)
        recognizer.finalGate.open()
        await eventually("finishes") { controller.state == .idle }
        #expect(inserter.inserted == ["once"])
        #expect(await capture.starts == 1)
    }

    @Test func cancelWhileRecording() async {
        let controller = makeController()
        await recognizer.set(final: .success([word("no")]))
        await startRecording(controller)
        controller.cancel()
        #expect(controller.state == .idle)
        await eventually("cleans up") {
            let live = await recognizer.isLive, running = await capture.isRunning
            return !live && !running && controller.isSettled
        }
        #expect(await capture.buffer?.count == 0)
        #expect(await recognizer.finalInputs.isEmpty)
        #expect(inserter.inserted == [])
    }

    @Test func cancelWhileFinalizing() async {
        let controller = makeController()
        await recognizer.set(final: .success([word("late")]))
        recognizer.finalGate.close()
        await startRecording(controller)
        controller.toggle()
        await eventually("final pass starts") { controller.state == .finalizing }
        controller.cancel()
        #expect(controller.state == .idle)
        recognizer.finalGate.open()
        await eventually("settles") { controller.isSettled }
        #expect(inserter.inserted == [])
        #expect(controller.state == .idle)
        #expect(controller.lastText == nil)
    }

    @Test(arguments: [CaptureEvent.full, .interrupted])
    func recordingThatEndsByItselfIsFinalized(event: CaptureEvent) async {
        let controller = makeController()
        await recognizer.set(final: .success([word("heard")]))
        await startRecording(controller)
        await capture.end(event)
        await eventually("finalizes") { inserter.inserted == ["heard"] && controller.state == .idle }
    }

    @Test func speechBeforeModelLoadsIsNotLost() async {
        let controller = makeController()
        recognizer.loadGate.close()
        controller.toggle()
        await eventually("capture starts") { await capture.starts == 1 }
        for value in [1, 2, 3] as [Float] { await capture.hear([value]) }
        recognizer.loadGate.open()
        await eventually("all audio arrives once, in order") { await recognizer.pushed == [1, 2, 3] }
        controller.cancel()
    }

    // MARK: Things that go wrong

    @Test(arguments: [(CaptureError.noInputDevice, DictationFailure.noInputDevice), (.conversionUnavailable, .microphoneFailed)])
    func captureThatCannotStartFails(error: CaptureError, failure: DictationFailure) async {
        let controller = makeController()
        await capture.set(startError: error)
        controller.toggle()
        await eventually("fails") { controller.state == .failed(failure) }
        #expect(await !recognizer.isLive)
    }

    @Test func deniedMicrophone() async {
        let controller = makeController()
        await capture.set(status: .denied)
        controller.toggle()
        await eventually("fails") { controller.state == .failed(.microphoneDenied) }
        #expect(await capture.starts == 0)
    }

    @Test func firstUseAsksForTheMicrophoneWithoutRecording() async {
        let controller = makeController()
        await capture.set(status: .undetermined)
        controller.toggle()
        await eventually("returns to idle") { controller.state == .idle }
        #expect(await capture.starts == 0)
        await startRecording(controller)
        controller.cancel()
    }

    @Test func missingModelOffersDownload() async {
        let controller = makeController(models: FakeModels(installed: false))
        controller.toggle()
        await eventually("offers") { controller.state == .modelMissing(bytes: 1234) }
        #expect(await capture.starts == 0)
        controller.download()
        #expect(controller.state == .downloading(0))
        await eventually("downloads") { controller.state == .idle }
        await startRecording(controller)
        controller.cancel()
    }

    @Test func failedDownloadCanBeRetried() async {
        let models = FakeModels(installed: false)
        await models.failDownloads()
        let controller = makeController(models: models)
        controller.toggle()
        await eventually("offers") { controller.state == .modelMissing(bytes: 1234) }
        controller.download()
        await eventually("fails") { controller.state == .failed(.downloadFailed) }
        controller.download()
        #expect(controller.state == .downloading(0))
    }

    @Test func downloadCanBeCancelled() async {
        let models = FakeModels(installed: false)
        await models.hang()
        let controller = makeController(models: models)
        controller.toggle()
        await eventually("offers") { controller.state == .modelMissing(bytes: 1234) }
        controller.download()
        await eventually("reports progress") { controller.state == .downloading(0.5) }
        controller.cancel()
        #expect(controller.state == .idle)
        await eventually("settles") { controller.isSettled }
        #expect(controller.state == .idle)
    }

    private enum UnloadTrigger { case languageChange, idleTimer }

    /// Both triggers queue work behind the download. Cancel must still reach the download itself.
    @Test(arguments: [UnloadTrigger.languageChange, .idleTimer])
    private func downloadCanBeCancelledAfterAnUnloadIsQueued(trigger: UnloadTrigger) async {
        let models = FakeModels(installed: false)
        await models.hang()
        let controller = makeController(
            models: models, idleUnload: trigger == .idleTimer ? .milliseconds(20) : .seconds(300))
        controller.toggle()
        await eventually("offers") { controller.state == .modelMissing(bytes: 1234) }
        controller.download()
        await eventually("reports progress") { controller.state == .downloading(0.5) }
        switch trigger {
        case .languageChange: controller.language = .english
        case .idleTimer: try? await Task.sleep(for: .milliseconds(80))
        }
        controller.cancel()
        await eventually("the download ends, so the next dictation can start") { controller.isSettled }
    }

    @Test func corruptModelIsRemovedAndOffered() async {
        let models = FakeModels()
        let controller = makeController(models: models)
        await recognizer.failLoading()
        controller.toggle()
        await eventually("offers a new download") { controller.state == .modelMissing(bytes: 1234) }
        #expect(await models.removed == [.banglaMixed])
        #expect(await !capture.isRunning)
    }

    // MARK: Held text

    @Test func heldTextIsKeptApartFromTheLastDictation() async {
        let controller = makeController()
        await dictate(controller, "A", .held(.targetChanged))
        #expect(controller.state == .holding(.targetChanged))
        #expect(controller.heldText == "A")
        await dictate(controller, "B", .held(.unsupported))
        #expect(controller.heldText == "A\nB")
        #expect(controller.lastText == "B")
        await dictate(controller, "C", .inserted)
        #expect(controller.lastText == "C")
        #expect(controller.heldText == "A\nB")
        controller.discardHeldText()
        #expect(controller.heldText == nil)
        #expect(controller.lastText == "C")
    }

    @Test func cancellingAfterHoldKeepsHeldText() async {
        let controller = makeController()
        await dictate(controller, "A", .held(.noAccessibility))
        await startRecording(controller)
        controller.cancel()
        #expect(controller.heldText == "A")
    }

    // MARK: Language and memory

    @Test func languageChangeWhileRecordingAppliesNext() async {
        let controller = makeController()
        await recognizer.set(final: .success([word("x")]))
        await startRecording(controller)
        controller.language = .english
        #expect(controller.activeLanguage == .banglaMixed)
        controller.toggle()
        await eventually("finishes") { controller.state == .idle }
        await startRecording(controller)
        #expect(controller.activeLanguage == .english)
        controller.toggle()
        await eventually("finishes again") { inserter.inserted.count == 2 }
        #expect(await recognizer.finalInputs.map(\.language) == [.banglaMixed, .english])
        #expect(await recognizer.loaded?.recognizer.path == "/en")
    }

    @Test func languageChangeWhileIdleFreesTheOldModel() async {
        let controller = makeController()
        await dictate(controller, "x", .inserted)
        #expect(controller.isModelLoaded)
        controller.language = .english
        await eventually("unloads") { await recognizer.loaded == nil }
        #expect(!controller.isModelLoaded)
    }

    @Test func unloadsAfterIdle() async {
        let controller = makeController(idleUnload: .milliseconds(20))
        await dictate(controller, "x", .inserted)
        await eventually("unloads") { await recognizer.loaded == nil && !controller.isModelLoaded }

        await startRecording(controller)
        try? await Task.sleep(for: .milliseconds(60))
        #expect(await recognizer.loaded != nil)
        controller.cancel()
    }
}
