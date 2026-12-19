# AGENTS.md

`Dictate` is a native Swift 6 macOS menu-bar dictation app that transcribes speech locally on Apple Silicon and pastes text at the focused cursor.

## Documentation Pointers

- **Architecture and runtime flow**: Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) before modifying module boundaries, the session state machine, shortcut gestures, audio capture, speech backends, or text insertion.
- **Swift engineering standards**: Read [docs/SWIFT-STANDARDS.md](docs/SWIFT-STANDARDS.md) before adding Swift files, concurrency primitives, tests, or static-analysis rules.
- **Signing, notarization, and DMG packaging**: Read [docs/SIGNING-AND-RELEASE.md](docs/SIGNING-AND-RELEASE.md) before changing `Config/Info.plist`, `Config/Dictate.entitlements`, or `scripts/`.

## Repository Invariants

- Keep `DictateCore` free of `AppKit`, `SwiftUI`, `AVFoundation`, `FluidAudio`, and `WhisperKit` imports so all domain logic compiles and tests headless without macOS permissions.
- Isolate every macOS hardware, permission, or model runtime call behind a `Sendable` protocol defined in `Sources/DictateCore/Protocols/`.
- Keep all targets in Swift 6 language mode with warnings treated as errors (`Package.swift`) and strict `swift-format` lint rules (`.swift-format`).
- Keep `FluidAudio` configured with `traits: []` unless a new feature explicitly requires TTS, diarization, or `NemoTextProcessing`.
- Store user-downloaded models only under `~/Library/Application Support/Dictate/Models` and never commit signing identities, credentials, or model weights.
- Keep `CHANGELOG.md` updated with a `## [Unreleased]` section whenever user-visible changes are pending, and replace that heading directly with `## [X.Y.Z] - YYYY-MM-DD` before bumping `CFBundleShortVersionString` or tagging a release so no empty `Unreleased` heading remains. Write entries for macOS end users in clear, outcome-focused Apple-style release notes (lead with user value, keep technical details brief and only when helpful), since `CHANGELOG.md` feeds both GitHub Releases and the in-app `About` view.

## Verification

Run `make check` before finishing any change. It runs format verification, strict `swift-format` linting, `CHANGELOG.md` validation (`scripts/check-changelog.sh`), the full `DictateCoreTests` suite, and a full debug build. Run `make format` to apply formatting fixes.
