# VoiceInk

A native macOS menu bar app for voice-to-text transcription. Three modes:

- **Type at cursor** — Hold a shortcut, speak, release. Audio is streamed to [Mistral Voxtral](https://mistral.ai/) over WebSocket and the finalized text is typed at the current cursor position. ~$0.003/min, ~200 ms latency, auto-detects language.
- **Record** — Press a shortcut to start recording, press again to stop. Audio is uploaded to [Gladia Solaria-1](https://gladia.io/) and the result is saved as Markdown with speaker diarization and timestamps. ~$0.55/hr, 100+ languages.
- **Upload** — Press a shortcut to open a file picker, pick an audio file, and Gladia returns a diarized Markdown transcript to the same save path.

Built in Swift 6 / SwiftUI. Menu bar only (no Dock icon). No Xcode required — compiled with Swift Package Manager.

## Why Mistral and Gladia

At the time of writing, Mistral Voxtral is the best realtime speech-to-text for French (2.9% WER, ~200 ms latency) and Gladia Solaria-1 is the best batch transcription service for diarized, multilingual audio (100+ languages, pyannoteAI Precision-2 diarization, strong on noisy audio). Both offer a **free tier** generous enough to get started without a credit card — pricing only kicks in once you're using the app regularly.

## Requirements

- macOS 14 (Sonoma) or later
- Swift 6.0+ (Xcode Command Line Tools)
- An Apple Development or Developer ID signing identity (required — macOS only persists Accessibility/Microphone permissions for signed binaries)
- API keys:
  - [Mistral API key](https://console.mistral.ai/) for *Type at cursor*
  - [Gladia API key](https://app.gladia.io/) for *Record* and *Upload*

## Build & Install

```bash
git clone https://github.com/leolehenaff/VoiceInk.git
cd VoiceInk
./bundle.sh
open VoiceInk.app
```

`bundle.sh` runs `swift build -c release`, assembles the `.app` bundle, and signs it with the first available signing identity. To override the identity:

```bash
SIGNING_IDENTITY="Apple Development: Your Name (TEAMID)" ./bundle.sh
```

On first launch, macOS will prompt for **Microphone** access and you'll need to grant **Accessibility** access manually in System Settings → Privacy & Security → Accessibility (required for *Type at cursor*).

## Configure

Open VoiceInk from the menu bar → **Settings…** and fill in:

- Mistral API key (for *Type at cursor*)
- Gladia API key (for *Record* and *Upload*)
- Language — used by *Record* and *Upload*; *Type at cursor* ignores it and uses Mistral's auto-detection
- Transcript save path — defaults to `~/Documents/VoiceInk/Transcripts`; files are written there as `transcription-YYYY-MM-DD_HH-mm-ss.md`
- Backup audio path — optional `.wav` archive for *Record* mode only, disabled by default; when enabled it defaults to `~/Documents/VoiceInk/Recordings`
- Shortcuts — one configurable shortcut per mode (defaults: `⌥⌘R`, `⌥⇧⌘R`, `⌥⌘U`)
- Launch at login (optional)

API keys are stored in the macOS Keychain.

## Usage

**Type at cursor** (Mistral live, push-to-talk)

1. Hold the *Type at cursor* shortcut — menu bar icon turns red, recording starts.
2. Speak.
3. Release the shortcut — the finalized text is typed at the cursor.

**Record** (Gladia batch, toggle)

1. Press the *Record* shortcut — recording starts.
2. Press it again to stop.
3. The audio is uploaded to Gladia. When processing is done, a Markdown transcript is written to `<transcript-save-path>/transcription-<timestamp>.md` with speakers and timestamps.
4. If backup storage is enabled, the original `.wav` recording is also copied to `<backup-audio-path>/recording-<timestamp>.wav`.

**Upload** (Gladia batch from file)

1. Press the *Upload* shortcut (or use the menu bar item) — a file picker opens.
2. Pick an audio file (WAV, MP3, M4A, FLAC, OGG, WEBM).
3. The result is written to the same `<transcript-save-path>/transcription-<timestamp>.md`.

## Architecture

Provider-based — adding or swapping a transcription backend takes ~5 minutes. The protocols live in `Sources/VoiceInk/Transcription/TranscriptionProvider.swift` and the DI seams in `Sources/VoiceInk/Support/Testability.swift`.

```
AudioCapture ─▶ TranscriptionProvider ─▶ OutputHandler
              ├─ MistralProvider (WebSocket, live)  ├─ KeyboardOutput (CGEvent typing)
              └─ GladiaProvider  (REST, batch)      └─ FileOutput (Markdown + diarization)
```

## Development

```bash
swift build            # debug build
swift test             # run tests (Swift Testing framework)
swift build -c release # release build
```

Dependencies are managed by SPM. Only runtime dependency: [`KeyboardShortcuts`](https://github.com/sindresorhus/KeyboardShortcuts) (sindresorhus, MIT).

## Project Layout

```
Sources/VoiceInk/
├── App/           # @main entry, MenuBarExtra, AppState (state machine), permissions
├── Audio/         # AVAudioEngine capture → PCM 16kHz mono chunks
├── Transcription/ # Provider protocols + Mistral (live) + Gladia (batch)
├── Output/        # KeyboardOutput (CGEvent typing), FileOutput (Markdown)
├── UI/            # SwiftUI views (menu bar + settings)
├── Security/      # Keychain storage for API keys
└── Settings/      # SettingsManager
Tests/VoiceInkTests/   # Swift Testing, with DI mocks
Resources/Info.plist   # LSUIElement, NSMicrophoneUsageDescription
bundle.sh              # Assembles + signs the .app
```

## Known Limitations

- The Mistral Voxtral realtime WebSocket protocol is only partially documented; the provider uses permissive decoding and logs unknown messages.
- *Type at cursor* ignores the configured language and relies on Mistral's auto-detection.
- No auto-update mechanism yet.

## Contributing

See [`CONTRIBUTING.md`](CONTRIBUTING.md). For security issues, see [`SECURITY.md`](SECURITY.md).

## License

[MIT](LICENSE) © Léo Le Henaff
