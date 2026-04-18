# Security Policy

## Reporting a vulnerability

Please report security vulnerabilities privately through **[GitHub Security Advisories](https://github.com/leolehenaff/VoiceInk/security/advisories/new)**.

Do **not** open a public issue, discussion, or pull request for security reports — public disclosure before a fix is available puts users at risk.

When reporting, include:
- A description of the issue and its potential impact
- Steps to reproduce (a proof-of-concept is appreciated but not required)
- Affected version or commit hash
- Your environment (macOS version, architecture)

Expect an acknowledgement within 7 days. A fix timeline will be agreed with you based on severity.

## Supported versions

VoiceInk is pre-1.0 and maintained on a best-effort basis. Security fixes will be released on the `main` branch; there is no long-term support branch.

## Scope

**In scope:**
- Arbitrary code execution via crafted audio files, transcription responses, or API responses
- Credential exposure (Mistral/Gladia API keys leaked to logs, telemetry, or files)
- Keychain handling bugs in `Security/KeychainStore.swift`
- Injection issues in transcript or backup output paths
- Abuse of `CGEvent` typing (`Output/KeyboardOutput.swift`) to bypass AX trust checks
- Audio capture bugs that could leak or persist audio unexpectedly, including optional backup recordings

**Out of scope:**
- Denial-of-service against your own API quota (Mistral/Gladia rate limits)
- Issues in upstream dependencies (`sindresorhus/KeyboardShortcuts`) — report those upstream
- Social engineering, phishing, or physical attacks on your Mac
- Missing permission prompts on macOS versions older than 14 (unsupported)

## Credential handling

API keys (Mistral, Gladia) are stored in the **macOS Keychain** via `Security/KeychainStore.swift`. They are never written to disk in plaintext, logged, or transmitted to any third party beyond the respective API endpoints. If you believe this is not the case, it is a vulnerability — please report it.

## Network endpoints

VoiceInk only talks to:
- `wss://api.mistral.ai/*` (live transcription, when enabled)
- `https://api.gladia.io/*` (batch transcription, when enabled)

There is no telemetry, analytics, crash reporting, or auto-update channel.
