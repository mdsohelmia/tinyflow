<p align="center"><img src="docs/logo.png" width="480" alt="TinyFlow"></p>

# TinyFlow

Offline voice dictation for macOS in Bangla, English and mixed Bangla-English speech. Press Option+Space, speak, press it
again, and the text appears where you were typing. Recognition runs on your Mac with
[TinyASR](https://github.com/dkaraush/tinyasr).

This is an early prototype. It is tested with TextEdit. Other apps may show the text with a Copy button instead of
inserting it.

## Build

Needs macOS 14 or later on Apple silicon, Xcode and [Rust](https://rustup.rs).

```bash
scripts/build-app.sh
open build/TinyFlow.app
```

The first build fetches TinyASR's source at a pinned commit. Without a signing identity the app is signed ad hoc, and
macOS may ask for Accessibility permission again after each rebuild. To avoid that, pass
`--identity "Your certificate name"`.

Run the tests with `scripts/build-tinyasr.sh && swift test`. Tests of the real recognizer are skipped until the models are
installed, either by the app or with `TINYFLOW_NETWORK_TESTS=1 swift test --filter realDownload`.

## Use

- **Option+Space** starts and stops dictation. While TinyFlow runs, other apps don't receive this shortcut.
- **Esc** cancels while recording or finishing.
- Choose **Bangla / mixed** or **English** in the menu bar. Each needs one download of about 35 to 38 MB.
- A recording stops by itself after 10 minutes.
- If you switch to another window or field before the text is ready, TinyFlow keeps it instead of inserting it. Copy it from
  the panel, or later with Copy Text That Wasn't Inserted in the menu.

## Permissions

- **Microphone**, to hear you.
- **Accessibility**, to insert text into other apps. Without it you can still dictate and copy the text.

## Privacy

Audio and text stay in memory and are never written to disk, logged or sent anywhere. The only network request is a model
download from Hugging Face, when you click Download.

## Known limits

- In Bangla / mixed mode, English words come out in Bangla script ("ফিচারটা ডিপ্লয়").
- In early tests with a synthetic voice, some English terms in mixed sentences were misheard or dropped.
- English mode does not recognize Bangla.

Measurements are in [docs/measurements.md](docs/measurements.md).

## Licence

TinyFlow's code is [MIT](LICENSE). TinyASR and its models are Apache 2.0. See
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
