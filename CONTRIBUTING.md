# Contributing to VoiceInk

Thanks for your interest! VoiceInk is a small macOS menu bar app for voice-to-text, built with SwiftPM and Swift Testing. Contributions are welcome — this guide covers the essentials.

## Development setup

```bash
git clone https://github.com/leolehenaff/VoiceInk.git
cd VoiceInk
swift build              # debug
swift test               # run the test suite
./bundle.sh              # produce signed VoiceInk.app
```

Requirements:
- macOS 14 (Sonoma) or later
- Swift 6.0+ (Xcode Command Line Tools is enough — no Xcode project needed)
- An Apple Development or Developer ID signing identity (required because macOS only persists Accessibility/Microphone permissions for signed binaries)

## Running tests

```bash
swift test                         # run all tests
swift test --filter GladiaProvider # run a single suite
swift test --enable-code-coverage  # collect coverage data
```

The test suite uses [Swift Testing](https://developer.apple.com/xcode/swift-testing/) (not XCTest). CI runs `swift build` + `swift test` on every push and PR — see `.github/workflows/ci.yml`.

## Architecture

```
AudioCapture ─▶ TranscriptionProvider ─▶ OutputHandler
              ├─ MistralProvider (WebSocket, live)
              └─ GladiaProvider  (REST, batch)
```

The code is **provider-based** — adding a new transcription backend should mean writing one file that implements `TranscriptionProvider` or `BatchTranscriptionProvider` (see `Sources/VoiceInk/Transcription/TranscriptionProvider.swift`), plus wiring it in `AppState.makeLiveProvider` / `makeBatchProvider`.

Dependencies are injected via protocols defined in `Sources/VoiceInk/Support/Testability.swift` (`HTTPSession`, `OutputFileStoring`, `DateProviding`, etc.) so they can be mocked in tests. Please keep this pattern when adding new components.

## Pull request checklist

Before opening a PR:

- [ ] `swift build` succeeds without warnings
- [ ] `swift test` passes (all 23+ tests)
- [ ] New code is covered by a test when it's business logic (providers, parsing, state machine). UI/SwiftUI and system-I/O code (AVAudioEngine, CGEvent) is exempt.
- [ ] Logs use `os.Logger`, not `print()`
- [ ] Keep diffs focused — one concern per PR

Commit messages follow the style of the existing log: imperative, capitalized, no `type:` prefix, ≤70 char subject. Example: `Add retry support to Gladia polling`.

## Adding a provider

1. Define a new file under `Sources/VoiceInk/Transcription/`
2. Conform to `TranscriptionProvider` (live) or `BatchTranscriptionProvider` (batch)
3. Take an injectable `HTTPSession` in the initializer so it can be mocked
4. Add tests under `Tests/VoiceInkTests/` using `MockHTTPSession` (see `GladiaProviderTests.swift` for the pattern)
5. Wire it as a factory in `AppState.init(...)` and expose a settings field if it needs an API key

## Don't commit

- API keys, OAuth tokens, or any secrets
- `.env` files (already in `.gitignore`)
- `Certificats.p12` or other signing material
- Real audio recordings or generated transcript artifacts
- Build artifacts (`.build/`, `VoiceInk.app/` — already gitignored)
- `DerivedData/`, `.xcodeproj/`, or IDE-specific files

If you accidentally commit a secret, rotate it immediately — a force-push won't remove it from git history caches.

## Reporting security issues

Do **not** open a public issue for security vulnerabilities. See [`SECURITY.md`](SECURITY.md).

## License

By contributing, you agree that your contributions will be licensed under the MIT License.
