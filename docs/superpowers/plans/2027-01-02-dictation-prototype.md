# TinyFlow Dictation Prototype Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A menu bar app where Option+Space records speech, shows live Bangla or English text, runs a final pass, and inserts the result into TextEdit.

**Architecture:** A Swift package with three targets over a TinyASR XCFramework. `SpeechEngine` wraps the C API in an actor, `TinyFlowCore` holds the state machine and logic behind protocols, and `TinyFlow` supplies the microphone, Accessibility insertion, hotkey and UI. The microphone writes to one in-memory buffer; the live session reads it with a cursor and the final pass reads all of it.

**Tech Stack:** Swift 6, SwiftUI, AppKit, AVAudioEngine, Carbon hotkeys, CryptoKit, system zlib, OSLog, Swift Testing, TinyASR (Rust, C API).

**Spec:** `docs/superpowers/specs/2027-01-02-dictation-prototype-design.md`

## Global Constraints

- macOS 14 minimum, arm64 only, Swift 6 language mode. No third-party dependency except TinyASR.
- TinyASR commit `82df8aaa266baacd80f54f80459028dd24e55b31`; `tinyasr_version()` is 10. Never full-clone it (about 2 GB).
- Audio for TinyASR is mono Float32, 16 kHz, [-1, 1]. Recording cap: 10 minutes = 9,600,000 samples.
- Transcript text and audio never reach disk, logs or the network. Log only states, durations, counts and error codes.
- The only network request is a model download the user clicked (or the opt-in test in Task 2).
- No blocking call on the main thread. All TinyASR calls run on the engine actor's queue at user-initiated priority.
- Insert exactly the recognized text. When unsure, hold it; never risk the wrong window or a double insertion.
- User-facing names: "Bangla / mixed" (default) and "English". Shortcut: Option+Space.
- Bundle identifier: `dev.tinyflow.TinyFlow`.

## Review Focus

1. Option+Space pressed twice quickly, before the microphone or model is ready: the dictation ends cleanly and the next one works. (Task 4)
2. A very short or silent recording: "No speech heard", and nothing is inserted. (Tasks 3, 4)
3. No input device, or a headset disconnecting mid-sentence: a message or a finalized partial dictation, never a crash. (Tasks 4, 5)
4. A truncated or corrupted model file on disk: the app offers the download again. (Tasks 2, 4)
5. Bangla conjuncts and emoji when confirming an insertion: positions are counted in UTF-16 units, so correct text is not reported as unconfirmed. (Task 6)

## Files

```
Package.swift
scripts/build-tinyasr.sh            pinned fetch, cargo build, XCFramework into Vendor/ (git-ignored)
scripts/build-app.sh                release build, .app bundle, signing
Support/Info.plist
Sources/SpeechEngine/               Language.swift, Events.swift, SpeechRecognizing.swift, TinyASREngine.swift
Sources/TinyFlowCore/               ModelStore.swift, Gzip.swift, RecordingBuffer.swift, TranscriptAssembler.swift,
                                    Interfaces.swift, DictationController.swift, InsertionPolicy.swift
Sources/TinyFlow/                   TinyFlowApp.swift, AppDelegate.swift, HotKey.swift, MicrophoneCapture.swift,
                                    AccessibilityInserter.swift, HUDPanel.swift, HUDView.swift, MenuView.swift
Tests/SpeechEngineTests/  Tests/TinyFlowCoreTests/  Tests/TinyFlowTests/
LICENSE  THIRD_PARTY_NOTICES.md  README.md  docs/measurements.md
```

---

### Task 1: TinyASR XCFramework and package

**Files:** Create `scripts/build-tinyasr.sh`, `Package.swift`, `Sources/SpeechEngine/TinyASREngine.swift`, placeholder sources for the other targets, `Tests/SpeechEngineTests/LibraryTests.swift`

**Interfaces:**
- Produces: module `CTinyASR`; `public enum TinyASRLibrary { public static var version: UInt32 }`

- [ ] **Step 1: Write `scripts/build-tinyasr.sh`** (`set -euo pipefail`). Skip when `Vendor/CTinyASR.xcframework/.commit` already holds the pinned commit. Otherwise, in a new temporary directory:

```bash
git init -q . && git remote add origin https://github.com/dkaraush/tinyasr
git sparse-checkout set --no-cone '/src/' '/include/' '/Cargo.toml' '/LICENSE'
git fetch -q --depth 1 --filter=blob:none origin "$COMMIT" && git checkout -q FETCH_HEAD
MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --release --features c-api --target aarch64-apple-darwin
```

Put both headers and this module map in one folder, run `xcodebuild -create-xcframework -library … -headers … -output …`, and copy TinyASR's `LICENSE` to `Vendor/TinyASR-LICENSE`.

```
module CTinyASR {
  header "tinyasr.h"
  header "tinylid.h"
  export *
}
```

- [ ] **Step 2: Write `Package.swift`** (tools 6.0, `.macOS(.v14)`): binary target `CTinyASR` at `Vendor/CTinyASR.xcframework`; `SpeechEngine` → `CTinyASR`; `TinyFlowCore` → `SpeechEngine`, linking `z`; executable `TinyFlow` → both; one test target for each.
- [ ] **Step 3: Write the failing test**

```swift
@Test func linksPinnedVersion() { #expect(TinyASRLibrary.version == 10) }
```

- [ ] **Step 4:** Run `scripts/build-tinyasr.sh && swift test`. Expected: compile failure, `TinyASRLibrary` not found.
- [ ] **Step 5:** Implement `TinyASRLibrary.version` with `tinyasr_version()`. Run `swift test`. Expected: PASS. Run the script again. Expected: it exits at once, without fetching.
- [ ] **Step 6: Commit** `feat: link pinned TinyASR as an XCFramework`

---

### Task 2: Languages and model store

**Files:** Create `Sources/SpeechEngine/Language.swift`, `Sources/TinyFlowCore/Gzip.swift`, `Sources/TinyFlowCore/ModelStore.swift`; test `Tests/TinyFlowCoreTests/ModelStoreTests.swift`

**Interfaces:**
- Produces:

```swift
public enum DictationLanguage: String, CaseIterable, Sendable { case banglaMixed, english
  public var code: String         // "bn", "en"
  public var displayName: String }// "Bangla / mixed", "English"
public struct ModelFiles: Equatable, Sendable { public let recognizer: URL; public let vad: URL }  // in SpeechEngine
public struct ModelAsset: Equatable, Sendable { name: String; downloadBytes: Int64; sha256: String; unpackedBytes: Int64
  static let bangla, english, vad: ModelAsset
  static func required(for: DictationLanguage) -> [ModelAsset] }
public protocol Downloading: Sendable {
  func download(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL }  // temporary file
public enum ModelStoreError: Error, Equatable { case checksumMismatch, unpackFailed, downloadFailed }
public actor ModelStore {
  public init(directory: URL = ModelStore.defaultDirectory, downloader: any Downloading = URLSessionDownloader())
  public func files(for: DictationLanguage) -> ModelFiles?          // nil unless every file exists at its unpacked size
  public func missingDownloadBytes(for: DictationLanguage) -> Int64
  public func download(for: DictationLanguage, progress: @escaping @Sendable (Double) -> Void) async throws  // 0...1
  public func removeRecognizer(for: DictationLanguage) }
func gunzip(_ source: URL, to destination: URL) throws
```

Values (URL is `https://huggingface.co/TelegramMessenger/TinyASR/resolve/688bb321efd4609a4ff1378647faba0a6ce4e48e/models/<name>.gz`):

| Asset | name | downloadBytes | unpackedBytes | sha256 of .gz |
|---|---|---:|---:|---|
| bangla | `bn.tzf` | 35834382 | 40115488 | `acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791` |
| english | `en-ru-uk.tzf` | 33400935 | 38257705 | `5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53` |
| vad | `silero_vad.onnx` | 1936861 | 2204103 | `4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13` |

- [ ] **Step 1: Write failing tests** with a temporary directory and a fake `Downloading` that returns prepared files. Give `ModelStore` an internal initializer that takes the asset list, so tests use tiny gzipped assets.

```swift
@Test func downloadUnpacksAndReportsReady()     // files(for:) nil before, both URLs after; contents equal the originals; last progress == 1
@Test func badChecksumLeavesNothingBehind()     // throws .checksumMismatch; directory is empty
@Test func truncatedFileCountsAsMissing()       // shorten an installed file by 1 byte; files(for:) == nil, missing bytes == that asset's downloadBytes
@Test func sharedVADIsDownloadedOnce()          // download .banglaMixed then .english; fake saw the VAD URL once
@Test func cancelledDownloadLeavesNothingBehind()
@Test func manifestMatchesSpec()                // the nine numbers and three hashes above
```

- [ ] **Step 2:** Run `swift test --filter ModelStoreTests`. Expected: compile failure.
- [ ] **Step 3: Implement.** Hash with CryptoKit in chunks. Unpack with `gzopen`/`gzread`, checking `gzread` and `gzclose` results, to a temporary file in the same directory, check its size, then rename. `URLSessionDownloader` uses an ephemeral session, a download task delegate for progress, and treats any status except 200 as `.downloadFailed`.
- [ ] **Step 4: Add the opt-in network test** `realDownload`, enabled only when `TINYFLOW_NETWORK_TESTS=1`. It downloads both languages into the default directory, in parallel, and expects `files(for:)` to be non-nil for both. This also installs the models that Task 3 needs.
- [ ] **Step 5:** Run `TINYFLOW_NETWORK_TESTS=1 swift test --filter ModelStoreTests`. Expected: PASS.
- [ ] **Step 6: Commit** `feat: download, verify and store models`

---

### Task 3: Speech engine

**Files:** Create `Sources/SpeechEngine/Events.swift`, `SpeechRecognizing.swift`; modify `TinyASREngine.swift`; test `Tests/SpeechEngineTests/EventTests.swift`, `EngineTests.swift`

**Interfaces:**
- Consumes: `DictationLanguage`, `ModelFiles`
- Produces:

```swift
public struct Word: Equatable, Sendable, Decodable { text: String; start: Double; end: Double; join: Bool /* default false */ }
public enum LiveEvent: Equatable, Sendable { case commit([Word]), replace([Word]), partial(open: [Word], tail: [Word]), endOfUtterance(at: Double, probability: Double) }
public enum SpeechError: Error, Equatable { case loadFailed(String), notLoaded, sessionFailed(String), badResponse }
public protocol SpeechRecognizing: Actor {
  func load(_ files: ModelFiles) throws                 // no-op when the same files are loaded; otherwise unloads first
  func startLive(_ language: DictationLanguage) throws
  func push(_ samples: [Float]) throws -> [LiveEvent]
  func finishLive() throws -> [LiveEvent]               // also frees the session
  func cancelLive()
  func finalPass(_ samples: [Float], _ language: DictationLanguage) throws -> [Word]  // throws CancellationError when the task is cancelled
  func unload() }
public actor TinyASREngine: SpeechRecognizing
func decodeEvents(_ json: String) throws -> [LiveEvent]   // unknown event types are skipped
```

- [ ] **Step 1: Write failing decoding tests**

```swift
#expect(try decodeEvents(#"[{"type":"commit","words":[{"text":"Hello,","start":0.52,"end":0.9}]}]"#) == [.commit([Word(text: "Hello,", start: 0.52, end: 0.9, join: false)])])
#expect(try decodeEvents(#"[{"type":"partial","open":[{"text":"আমি","start":0,"end":1}],"tail":[]}]"#) == [.partial(open: [Word(text: "আমি", start: 0, end: 1, join: false)], tail: [])])
#expect(try decodeEvents(#"[{"type":"eou","at":3.1,"p":0.93},{"type":"future"}]"#) == [.endOfUtterance(at: 3.1, probability: 0.93)])
#expect(try decodeEvents("[]") == [])
// "join": true decodes as true; malformed JSON throws .badResponse
```

- [ ] **Step 2:** Run `swift test --filter SpeechEngineTests`. Expected: compile failure.
- [ ] **Step 3: Implement.** The actor uses a `DispatchSerialQueue(label:qos: .userInitiated)` as its `unownedExecutor`. Copy each returned C string before the next call. Use `tinyasr_load_file`, a 512-byte error buffer, `tinyasr_set_threads` with `hw.perflevel0.physicalcpu` (fallback 1), and beam 0. `finalPass` pushes 160,000 samples at a time, drains `tinyasr_file_next` after each, and calls `Task.checkCancellation()` between chunks. Every path frees its session or file, including `deinit`.
- [ ] **Step 4: Write engine tests**, enabled only when the models are installed (`.enabled(if:)`, so they show as skipped). A helper makes clips with `/usr/bin/say` and `/usr/bin/afconvert -f WAVE -d LEF32@16000 -c 1` in a temporary directory.

```swift
@Test func englishClip()     // voice Aman, "Please schedule the product meeting for next Monday."; finalPass text, lowercased, contains "product meeting"
@Test func banglaClip()      // voice Piya, "আজকে সকালে আমি অফিসে যাচ্ছি।"; contains "সকালে" and "অফিসে"
@Test func liveEventsArrive()// push 4,096 samples at a time; some partial or commit has words before finishLive
@Test func silenceGivesNoWords()        // 1 s of zeros: finalPass == []
@Test func emptyAndTinyInput()          // 0 and 100 samples: no throw, no words
@Test func cancelledFinalPassThrows()   // 60 s input in a task cancelled at once: CancellationError; a later finalPass works
@Test func corruptModelThrows()         // random bytes as the recognizer: .loadFailed
@Test func pushWithoutModelThrows()     // .notLoaded
```

- [ ] **Step 5:** Run `swift test --filter SpeechEngineTests`. Expected: PASS with none skipped on this Mac. If a voice is missing, report the skip.
- [ ] **Step 6: Commit** `feat: wrap TinyASR live and final recognition`

---

### Task 4: Dictation controller

**Files:** Create `Sources/TinyFlowCore/RecordingBuffer.swift`, `TranscriptAssembler.swift`, `Interfaces.swift`, `DictationController.swift`; tests `RecordingBufferTests.swift`, `TranscriptAssemblerTests.swift`, `DictationControllerTests.swift`

**Interfaces:**
- Consumes: `SpeechRecognizing`, `ModelStore` methods through `ModelProviding`
- Produces:

```swift
public final class RecordingBuffer: Sendable {             // OSAllocatedUnfairLock inside
  public init(capacity: Int = 9_600_000)
  public func append(_ samples: UnsafeBufferPointer<Float>) -> Bool   // false once full; keeps what fits
  public func samples(from index: Int) -> [Float]; public var count: Int; public var level: Float  // RMS of last append
  public func clear() }
public struct TranscriptAssembler { public private(set) var committed: String; public private(set) var tentative: String
  public var text: String; public mutating func apply(_ events: [LiveEvent]); public static func join(_ words: [Word]) -> String }
public protocol ModelProviding: Actor { files(for:), missingDownloadBytes(for:), download(for:progress:), removeRecognizer(for:) }
public enum CaptureEvent: Sendable { case samples, full, interrupted }
public enum CaptureError: Error { case noInputDevice, conversionUnavailable }
public enum MicrophonePermission: Sendable { case granted, denied, undetermined }
public protocol AudioCapturing: Actor {
  func permission() -> MicrophonePermission; func requestPermission() async -> Bool
  func start(into: RecordingBuffer) throws -> AsyncStream<CaptureEvent>; func stop() }
public enum HoldReason: Sendable { case noAccessibility, targetChanged, secureField, unsupported, unconfirmed }
public enum InsertionResult: Equatable, Sendable { case inserted, held(HoldReason) }
@MainActor public protocol TextInserting: AnyObject { func rememberTarget(); func insert(_ text: String) async -> InsertionResult }
public enum DictationState: Equatable, Sendable { case idle, modelMissing(bytes: Int64), downloading(Double), recording, finalizing, inserting, holding(HoldReason), failed(DictationFailure) }
public enum DictationFailure: Sendable { case microphoneDenied, noInputDevice, noSpeech, downloadFailed, engine }
@MainActor @Observable public final class DictationController {
  public init(recognizer:, capture:, inserter:, models:, idleUnload: Duration = .seconds(300))
  public private(set) var state: DictationState; transcript: TranscriptAssembler; level: Float; recordingStarted: Date?; isModelLoaded: Bool
  public var language: DictationLanguage   // a change while busy applies to the next dictation
  public var copyableText: String?         // unsaved held text, else the last final text
  public func toggle(); public func cancel(); public func close(); public func download(); public func markCopied() }
```

**Behaviour the tests pin:**
- Each dictation has its own ID. Any async result whose ID is no longer current is dropped. This is what makes double presses and late results safe.
- `toggle()` calls `rememberTarget()` synchronously, moves to `.recording` at once, then starts capture and model loading side by side.
- Live consumer: on each `.samples`, push `samples(from: cursor)` and advance. The stream keeps only the newest event, so a slow recognizer never builds a queue.
- `toggle()` in `.modelMissing` checks for the model again; in `.downloading` it does nothing. `cancel()` stops a download.
- Undetermined microphone permission: request it, return to `.idle`; the user presses again.
- Held text not yet copied survives later dictations. New held text is added below it after a newline.
- Releases the buffer after the final pass or cancel.

- [ ] **Step 1: Write failing buffer and assembler tests**

```swift
// Buffer: capacity 5, append 3 -> true, append 3 -> false, count 5; samples(from: 3) has 2; clear -> count 0
#expect(TranscriptAssembler.join([w("আমি"), w("যাব"), w("।", join: true)]) == "আমি যাব।")
// commit appends; a second partial replaces the first; commit clears tentative; replace overrides committed
// text joins committed and tentative with one space, and with none when either is empty
```

- [ ] **Step 2: Write failing controller tests** with fakes for all four protocols

```swift
@Test func fullLoopInsertsFinalPassText()        // live "helo", final "Hello."; inserter got ["Hello."]; state .idle; buffer empty
@Test func targetIsRememberedBeforeCapture()
@Test func emptyFinalPassUsesLiveText()
@Test func failedFinalPassUsesLiveText()
@Test func noWordsAtAllFailsWithNoSpeech()       // nothing inserted
@Test func doublePressBeforeCaptureStarts()      // fake start() suspended; toggle, toggle, resume; ends not busy; a third toggle records; capture stopped
@Test func toggleWhileFinalizingIsIgnored()
@Test func cancelWhileRecording()                // .idle, nothing inserted, capture stopped, buffer cleared
@Test func cancelWhileFinalizing()               // final pass returns later; nothing inserted
@Test func fullBufferFinalizes()
@Test func interruptionFinalizesWhatWasHeard()
@Test func noInputDeviceFails()                  // start throws -> .failed(.noInputDevice)
@Test func speechBeforeModelLoadsIsNotLost()     // load suspended; samples appended; after load, all were pushed once, in order
@Test func missingModelOffersDownload()          // .modelMissing(bytes:); capture never started; download() -> .downloading -> .idle
@Test func corruptModelIsRemovedAndOffered()     // load throws .loadFailed -> removeRecognizer called, .modelMissing
@Test func heldTextIsNotLost()                   // held "A", then held "B": copyableText == "A\nB"; then an inserted "C": still "A\nB"; markCopied, inserted "D": "D"
@Test func cancellingAfterHoldKeepsHeldText()
@Test func languageChangeWhileRecordingAppliesNext()
@Test func unloadsAfterIdle()                    // idleUnload .milliseconds(20); unloaded; not unloaded while recording
@Test func deniedMicrophone()                    // .failed(.microphoneDenied)
```

- [ ] **Step 3:** Run `swift test --filter TinyFlowCoreTests`. Expected: compile failure.
- [ ] **Step 4: Implement.** Add `OSSignposter` intervals `shortcutToFirstAudio`, `loadModel`, `finalPass` and `stopToInserted`, and one log line per dictation with durations in milliseconds, audio seconds and the outcome name.
- [ ] **Step 5:** Run `swift test --filter TinyFlowCoreTests` three times. Expected: PASS each time. Tests wait on conditions, not fixed sleeps.
- [ ] **Step 6: Commit** `feat: add dictation state machine`

---

### Task 5: Microphone capture

**Files:** Create `Sources/TinyFlow/MicrophoneCapture.swift`; test `Tests/TinyFlowTests/SampleConverterTests.swift`

**Interfaces:**
- Consumes: `AudioCapturing`, `RecordingBuffer`, `CaptureEvent`, `CaptureError`
- Produces: `actor MicrophoneCapture: AudioCapturing`; `final class SampleConverter { init(from: AVAudioFormat) throws; func convert(_ buffer: AVAudioPCMBuffer, into: RecordingBuffer) -> Bool }`

- [ ] **Step 1: Write failing converter tests**

```swift
// For 48 kHz stereo, 44.1 kHz mono and 24 kHz mono: feed 1 s of a 440 Hz sine in 1,024-frame buffers.
// Expect 15,500...16,000 samples out, peak amplitude within 5% of the input's, all values in -1...1.
@Test(arguments: [(48_000.0, 2), (44_100.0, 1), (24_000.0, 1)]) func convertsTo16kMono(rate: Double, channels: UInt32)
@Test func zeroSampleRateThrows()   // no input device: .noInputDevice
```

- [ ] **Step 2:** Run `swift test --filter SampleConverterTests`. Expected: compile failure.
- [ ] **Step 3: Implement.** `SampleConverter` reuses one output buffer. Before `installTap`, throw `.noInputDevice` if the input format has a zero sample rate or channel count, because `installTap` would otherwise raise an Objective-C exception. The tap closure must be `@Sendable` and not isolated to any actor; it only converts, appends and yields. Use a tap buffer of 1,024 frames and `AsyncStream` with `.bufferingNewest(1)`; `.full` and `.interrupted` end the stream. Yield `.interrupted` on `AVAudioEngineConfigurationChange`. `stop()` removes the tap, stops the engine and can be called twice.
- [ ] **Step 4:** Run `swift test --filter SampleConverterTests`. Expected: PASS.
- [ ] **Step 5: Commit** `feat: capture microphone audio as 16 kHz mono`

---

### Task 6: Text insertion

**Files:** Create `Sources/TinyFlowCore/InsertionPolicy.swift`, `Sources/TinyFlow/AccessibilityInserter.swift`; test `Tests/TinyFlowCoreTests/InsertionPolicyTests.swift`

**Interfaces:**
- Consumes: `TextInserting`, `InsertionResult`, `HoldReason`
- Produces:

```swift
public struct TargetSnapshot<Element: Equatable>: Equatable { public let pid: pid_t; public let element: Element? }
public enum InsertionPolicy {
  /// nil means go ahead
  public static func holdReason<E>(trusted: Bool, start: TargetSnapshot<E>?, now: TargetSnapshot<E>?, secure: Bool) -> HoldReason?
  /// The range the inserted text should occupy, in UTF-16 units
  public static func expectedRange(selectionStart: Int, text: String) -> NSRange
  public static func confirm(expected: String, readBack: String?) -> InsertionResult }
@MainActor final class AccessibilityInserter: TextInserting { static var isTrusted: Bool; static func promptForTrust() }
```

- [ ] **Step 1: Write failing tests**

```swift
// holdReason: untrusted -> .noAccessibility (checked first); secure -> .secureField
// different pid, different element, nil start, nil now, or nil element on either side -> .targetChanged
// same pid and element -> nil
#expect(InsertionPolicy.expectedRange(selectionStart: 4, text: "ক্ষমা 👍") == NSRange(location: 4, length: 8))
// confirm: equal -> .inserted; canonically equivalent "ড়" forms -> .inserted; nil or different -> .held(.unconfirmed)
```

- [ ] **Step 2:** Run `swift test --filter InsertionPolicyTests`. Expected: compile failure.
- [ ] **Step 3: Implement both files.** In `AccessibilityInserter`:
  - Set a 1 second messaging timeout on every element. Make the insertion's Accessibility calls off the main thread.
  - `rememberTarget()` takes the frontmost app's process ID synchronously (ignoring TinyFlow itself) and reads the focused element in a background task that `insert` awaits.
  - Secure means `IsSecureEventInputEnabled()` or the subrole `AXSecureTextField`.
  - Read the selection's start, set `kAXSelectedTextAttribute`, then read back with `kAXStringForRangeParameterizedAttribute`.
  - If the attribute is not settable or setting it returns an error: `.held(.unsupported)`, except a timeout (`.cannotComplete`), which is `.held(.unconfirmed)`.
- [ ] **Step 4:** Run `swift test --filter InsertionPolicyTests`. Expected: PASS.
- [ ] **Step 5: Commit** `feat: insert text through Accessibility`

---

### Task 7: The app

**Files:** Create `Sources/TinyFlow/TinyFlowApp.swift`, `AppDelegate.swift`, `HotKey.swift`, `HUDPanel.swift`, `HUDView.swift`, `MenuView.swift`, `Support/Info.plist`, `scripts/build-app.sh`; test `Tests/TinyFlowTests/HotKeyTests.swift`, `HUDPanelTests.swift`

**Interfaces:**
- Consumes: everything above
- Produces: `@MainActor final class HotKey { init?(keyCode: UInt32, modifiers: UInt32, action: @escaping @MainActor () -> Void); func unregister() }`; `build/TinyFlow.app`

- [ ] **Step 1: Write failing tests**

```swift
// HotKey: registering an unusual combination (F19 + all modifiers) succeeds; unregister, then registering again succeeds
// HUDPanel: canBecomeKey == false, canBecomeMain == false, styleMask contains .nonactivatingPanel, level == .floating
```

- [ ] **Step 2:** Run `swift test --filter TinyFlowTests`. Expected: compile failure.
- [ ] **Step 3: Implement the shell.**
  - `HotKey` uses `RegisterEventHotKey` with `kEventHotKeyExclusive`. Option+Space is registered at launch. Esc is registered only in `.recording` and `.finalizing`.
  - `HUDPanel` joins all Spaces and full-screen apps, and sits near the bottom centre of the screen with the pointer. Its hosting view accepts the first click. It is created at launch, so showing it is fast, and hidden in `.idle`. A `shortcutToHUD` signpost interval runs from the hotkey callback to the panel being ordered front.
  - `HUDView` by state: recording (red dot, time, level bars, language, Cancel, live text with tentative words dimmed, showing the latest lines); finalizing ("Finishing…", Cancel); model missing ("Download Bangla / mixed model (38 MB)", using the actual size); downloading (progress); holding (reason, text, Copy, Close); failed (message, Close, and a System Settings button for a denied microphone). The elapsed time and level refresh only while recording.
  - Hold messages: no Accessibility "Allow TinyFlow in Accessibility settings to insert text."; target changed "You switched away, so nothing was inserted."; secure field "TinyFlow doesn't type into password fields."; unsupported "This app doesn't accept direct insertion. Copy the text instead."; unconfirmed "The text may already have been inserted. Check before pasting."
  - Failure messages: "No speech heard."; "No microphone found."; "TinyFlow needs microphone access."; "The download failed. Try again."; "Speech recognition failed."
  - `MenuView` in a `MenuBarExtra`: Start/Stop Dictation, the two languages with a checkmark, model status (Not downloaded / Ready / Loaded), Copy Last Dictation, Accessibility status (opens Settings when off), a line when Option+Space could not be registered, Quit. Language is saved in `UserDefaults`.
  - Ask for Accessibility at the first dictation after the microphone is granted, at most once per launch.
- [ ] **Step 4: Write `Support/Info.plist`** with `LSUIElement` true, `LSMinimumSystemVersion` 14.0, the bundle identifier, and `NSMicrophoneUsageDescription` "TinyFlow turns your speech into text on this Mac. Audio is never saved or sent anywhere."
- [ ] **Step 5: Write `scripts/build-app.sh [--identity NAME]`:** run `build-tinyasr.sh`, `swift build -c release --arch arm64`, assemble `build/TinyFlow.app` with the licence files in Resources, and sign with the given identity, or ad hoc (`-`) by default.
- [ ] **Step 6:** Run `swift test` and `scripts/build-app.sh && codesign --verify --strict build/TinyFlow.app`. Expected: PASS, and no output from `codesign`.
- [ ] **Step 7:** Open the app. Check that the process stays alive for 10 seconds, that the log has no errors (`log show --last 1m --predicate 'process == "TinyFlow"'`), and that it has no Dock icon.
- [ ] **Step 8: Commit** `feat: add menu bar app, HUD and global shortcut`

---

### Task 8: Acceptance, measurements and docs

**Files:** Create `docs/measurements.md`, `LICENSE`, `THIRD_PARTY_NOTICES.md`, `README.md`

- [ ] **Step 1: Write the licence files and README.** MIT for TinyFlow. Notices for TinyASR (Apache-2.0, code and models, full text), Silero VAD (MIT) and YODAS v3 (CC BY 3.0). The README covers building, permissions, what goes over the network, the Option+Space takeover, and the mixed-speech limits found in testing.
- [ ] **Step 2: Measure what needs no user:** app size (`du -sk`), idle CPU (process CPU time over 30 seconds), and the final pass on 10 and 60 second clips through an engine test that prints its timings.
- [ ] **Step 3: Ask the user to grant permissions and try it with their own voice,** using this checklist:
  1. TextEdit, Bangla / mixed, then English: live text appears and the final text lands at the cursor.
  2. Esc while recording: nothing is inserted.
  3. Switch apps before stopping: the HUD keeps the text, and Copy works.
  4. Turn Accessibility off: the HUD keeps the text.
  5. Wi-Fi off: dictation still works.
  6. Unplug or disconnect a headset while recording: what was said so far is finalized.
  7. With the models folder temporarily renamed: the HUD offers the download, shows progress, and dictation then works.
- [ ] **Step 4: During that session,** read shortcut-to-HUD, shortcut-to-first-audio and stop-to-inserted times from the signposts, and memory with `footprint` while dictating, after 5 idle minutes, and 5 minutes after that.
- [ ] **Step 5: Write `docs/measurements.md`:** each spec target, the measured value, the machine, the method, and whether it was met. Mark anything not measured as not measured.
- [ ] **Step 6:** Search the app's log from the session for a phrase the user dictated. Expected: no match.
- [ ] **Step 7: Run `swift test` once more and commit** `docs: add measurements, licences and README`
