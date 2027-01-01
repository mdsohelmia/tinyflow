# TinyFlow dictation prototype: design

Date: 2027-01-02. Status: approved 2027-01-02.

## Intent

TinyFlow is an open-source, native macOS alternative to Wispr Flow: fast, accurate, fully offline dictation in Bangla,
English and mixed Bangla-English speech, with as little CPU, memory, disk and dependency cost as possible.

This document covers only the first deliverable, a working prototype of the core loop:

1. Launch TinyFlow.
2. Press Option+Space.
3. Capture microphone audio.
4. Send audio to TinyASR.
5. Show live Bangla or English text.
6. Run a final recognition pass.
7. Insert the text into TextEdit.

## Goals

- The loop above works reliably, in Bangla/mixed mode and in English mode.
- Every subsystem that later phases build on (audio, ASR, insertion, models) is separate and testable.
- Real numbers exist for the performance targets below.

## Non-goals for the prototype

MLX or any LLM, the pasteboard/Cmd+V insertion fallback, the Swift text-processing engine, custom vocabulary, history and SQLite, a settings window, custom
shortcuts, push-to-talk, pause, automatic language detection, paragraph splitting (tinypar), Intel Macs, notarization
and a DMG, the 350-utterance benchmark. The LLM research report comes after the prototype is stable.

## Anti-goals

- Inserting text into a window the user did not mean.
- Losing a dictation because insertion failed.
- Audio or transcript text reaching disk, logs or the network.
- Any background process, or measurable CPU use, while idle.

## Verified facts about TinyASR

Checked on 2027-01-02 on an Apple M4, macOS 27.3, by building commit `82df8aaa266baacd80f54f80459028dd24e55b31` and
calling its C API. The speech was synthetic (macOS `say`): one English, one Bangla and two mixed clips of 4 to 6
seconds. Treat these as indications, not benchmarks.

- The build command is `cargo build --release --features c-api --target aarch64-apple-darwin`. There are no crate
  dependencies. A small dead-stripped C program using it was 1.2 MB.
- Input is mono Float32 at 16 kHz in [-1, 1]. Calls block, and objects are not thread-safe.
- Each session or file pass takes exactly one language. There is no combined Bangla+English model.
- `bn.tzf` (language `bn`) and `en-ru-uk.tzf` (language `en`) both need `silero_vad.onnx`.
- Live text: `tinyasr_session_new`, `_push`, `_finish`, `_free`. Push and finish return JSON events: `commit`,
  `partial` (`open` + `tail`), `replace` and `eou`. The string is valid only until the object's next call.
- Final pass: `tinyasr_file_new`, `_push`, `_finish`, `_next` until NULL, `_free`. Returns JSON arrays of words.
- Join words with a space, except before a word with `"join": true`.
- Model load took 114 to 219 ms. Final passes took 38 to 186 ms.
- Process memory was 114 to 184 MB in the probe, which also loaded TinyLID.
- After `tinyasr_free`, the process footprint did not fall within the test. Repeated load/unload cycles did not grow,
  so memory is reused rather than leaked.
- The Bangla model transcribed the English clip with one spelling error. In mixed speech it wrote English words in Bangla
  script, garbled "database migration", and dropped "pull request টা review".

## Approaches considered

| Approach | Trade-off |
|---|---|
| **1. Live text, then a final pass after stop (chosen)** | Simple. Keeps the recording in memory (3.84 MB per minute). Adds a wait after stop that grows with length. |
| 2. Live and final pass running together | Shorter wait and no full recording kept, but more CPU while speaking and harder to get right. |
| 3. Live text only | Simplest and fastest, but drops the second pass. |

Approach 1 was chosen because most dictations are short. The final pass sits behind its own interface, so moving to 2
later does not affect the rest of the app.

## Decisions made by the user

- Platform and stack: native macOS, Swift 6, SwiftUI with AppKit, AVAudioEngine, TinyASR as a Rust static library
  through its C API, OSLog. No Electron, Tauri, Python or cloud services.
- Option+Space toggles dictation.
- English words in mixed speech may appear in Bangla script. Vocabulary replacement comes in a later phase.
- Approach 1 above.
- Original code is MIT licensed.

## Calls made by the designer

These were shown to the user in outline, or are filled in here with the reason.

### Structure

A Swift package, built into an `.app` by a small script (no project generator needed). Minimum macOS 14, arm64 only.

| Part | Responsibility |
|---|---|
| `CTinyASR` | XCFramework holding the static library, header and module map |
| `SpeechEngine` | Swift wrapper; the only code that touches C pointers. Exposes protocols so the engine can be replaced or faked |
| `TinyFlowCore` | Dictation state machine, transcript assembly, audio buffer, model store. No UI |
| `TinyFlow` | App: menu bar, HUD, shortcut, microphone, text insertion |

A script fetches TinyASR at the pinned commit and builds the XCFramework. It must avoid a full clone: the repository is
about 2 GB. The built framework is not committed.

### Dictation states

`idle → recording → finalizing → inserting → idle`, plus `holding` (text shown in the HUD because it could not be
inserted) and `failed` (message shown in the HUD).

- Option+Space in `idle`, `holding` or `failed` starts a recording.
- The newest final text, inserted or not, stays in memory until the next one or until the app quits. "Copy Last
  Dictation" in the menu copies it.
- Held text is kept separately until it is copied or the app quits. New held text is added below it. Starting or
  cancelling another dictation does not lose it. "Copy Text That Wasn't Inserted" appears in the menu while there is any.
- Option+Space in `recording` stops and finalizes. In `finalizing` and `inserting` it is ignored.
- Esc or the HUD's Cancel button during `recording` or `finalizing` discards everything and inserts nothing. Esc is
  claimed only during those states. In `holding` and `failed`, the HUD has a Close button.
- At 10 minutes, recording stops and finalizes as if the user had pressed the shortcut.

### Audio

- AVAudioEngine input tap, converted to 16 kHz mono Float32 by AVAudioConverter.
- Capture starts at once. If the model is still loading, audio waits in the buffer and is then fed to the live session.
- The recording buffer grows in chunks up to the 10-minute cap (38.4 MB) and is released after the final pass.
- No transcription, file access or main-thread work happens in the tap callback.
- If the input device changes or disappears, stop capture and finalize what was recorded.

### Recognition

- All TinyASR calls run off the main thread, one at a time, at user-initiated priority.
- Thread count is the number of performance cores (`hw.perflevel0.physicalcpu`).
- Live: committed words are appended; each `partial` replaces the previous one; `replace` replaces everything.
- On stop, finish the live session, then run the file pass with the default beam over the whole buffer.
- If the final pass fails, use the live text. If it succeeds but finds no words, show "No speech heard" and insert
  nothing. (Changed during the build: the Bangla live session makes up "তাই" from silence.)

### Language

The menu bar offers "Bangla / mixed" (model `bn`, the default) and "English" (model `en-ru-uk`, language `en`). The
choice is remembered. A change made while dictating applies to the next dictation. Automatic detection is left out
because TinyLID gave only 0.58 confidence on a clear Bangla clip, under the 0.6 minimum its own documentation suggests.

### Models

Stored unpacked in `~/Library/Application Support/TinyFlow/Models`. Downloaded from Hugging Face repository
`TelegramMessenger/TinyASR` at revision `688bb321efd4609a4ff1378647faba0a6ce4e48e`, path `models/`:

| File | Bytes | SHA-256 of the .gz |
|---|---:|---|
| `bn.tzf.gz` | 35834382 | `acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791` |
| `en-ru-uk.tzf.gz` | 33400935 | `5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53` |
| `silero_vad.onnx.gz` | 1936861 | `4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13` |

- Nothing downloads without a click. With the model missing, Option+Space opens the HUD with a Download button showing
  the size, then progress. It does not record.
- Verify the checksum, unpack to a temporary file, then rename. A failed check deletes the download and offers a retry.
- Unpack with the system zlib. No new dependency.
- Load on first dictation and keep one model loaded. Free it after 5 idle minutes, or when the language changes. Since
  the footprint may not drop straight away, measure it again over several minutes in the app. Do not add a helper
  process to work around it in the prototype.

### HUD

A floating panel near the bottom centre of the active screen. It never takes keyboard focus.

```
┌──────────────────────────────────────────────┐
│ ● 0:07  ▂▅▃▇▂   Bangla / mixed      [Cancel] │
│ আমি আজকে নতুন ফিচারটা ডিপ্লয় করেছি…          │
└──────────────────────────────────────────────┘
```

Words that may still change are dimmed. Long text shows its most recent lines. `holding` shows the text with Copy and
Close buttons.

The menu bar menu has: Start/Stop Dictation, the two languages, model status, Copy Last Dictation, Copy Text That Wasn't Inserted (when there is any), Accessibility status, Quit.

### Inserting text

The prototype uses the Accessibility API only. The Cmd+V fallback moves to the text-insertion phase, because restoring
the user's clipboard means reading it, and macOS 15.4 and later may show a permission prompt for that (per the
`NSPasteboard` header; not tested). TextEdit, the prototype's target, should not need the fallback.

1. At the start of recording, remember the frontmost app and its focused element.
2. Before inserting, check that the same app is frontmost and the same element is focused. If either element is unknown
   or they differ, go to `holding`. An app match alone is not enough: it could be another window or chat.
3. If secure input is on or the target is a password field, go to `holding`.
4. Replace the selected text in the focused element, and confirm the change when the element lets us read it.
5. If that is unsupported, fails, or cannot be confirmed, go to `holding`. When it cannot be confirmed, the HUD says the
   text may already have been inserted.

Insert exactly the recognized text, with no added spaces or newlines.

### Permissions

- Microphone: requested at the first dictation. If denied, show a message with a button to System Settings.
- Accessibility: requested at the first dictation, because the target element is read when recording starts. Without it, dictation still works and the text goes to `holding`.
- The shortcut uses `RegisterEventHotKey` with the exclusive option, which needs no extra permission. This registered
  successfully on the development Mac with ChatGPT running. While TinyFlow runs, other apps that share Option+Space stop
  receiving it; they get it back when TinyFlow quits. If registration fails, say so in the menu; the menu's Start item
  still works.

### Signing

This Mac has no signing identity. Builds are ad-hoc signed by default, so macOS may ask for Accessibility again after a
rebuild. The build script accepts an identity name. Creating a local certificate needs the user's permission first.

### Privacy

The only network request is a model download the user clicked. Logs hold states, durations and error codes, never
transcript text or audio. Audio lives only in memory.

### Licensing

MIT `LICENSE` for TinyFlow. A third-party notices file carries TinyASR (Apache-2.0, code and models), Silero VAD (MIT)
and the YODAS v3 training-data attribution (CC BY 3.0).

## Testing

- Unit tests with fakes: every state transition, transcript assembly including Bangla and `join`, buffer cap, checksum
  failure, fallback to live text, and the choice between inserting and holding.
- Integration tests against the real library and models, using clips generated locally with `say`. They are reported
  as skipped when the models are not installed.
- Manual check with a real voice in TextEdit, in both languages. This needs the user, as do the permission prompts.

## Measurements

Record with signposts and report honestly, including misses:

| Metric | Target |
|---|---:|
| Shortcut to HUD visible | under 100 ms |
| Shortcut to first audio buffer | under 150 ms |
| Idle CPU | near zero |
| App size without models | under 50 MB |
| Memory while dictating | under 200 MB |
| Stop to inserted text, 10 s clip | report only |
| Stop to inserted text, 60 s clip | report only (expected 1 to 2 s, extrapolated) |

Memory is the target most at risk.

## Done when

- The seven-step loop works in TextEdit with a real voice, in both modes.
- Cancelling, switching apps, denying Accessibility and a missing model all behave as described.
- With the network off and models installed, everything works.
- Tests pass and the measurements are written down.

## Left to the builder

Names, file layout inside each part, concurrency details, visual styling of the HUD, script details, and how the
XCFramework is assembled.
