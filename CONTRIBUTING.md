# Contributing

Contributions are welcome. Keep changes focused, headless-tested, and compliant with the repository's Swift 6 engineering standards.

## Prerequisites

- macOS 15 or newer on Apple Silicon (`arm64`)
- Xcode with Swift 6.2 or newer (no Homebrew tools required)

## Development Workflow

1. Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) and [docs/SWIFT-STANDARDS.md](docs/SWIFT-STANDARDS.md) before modifying code.
2. Keep domain logic inside `Sources/DictateCore/` without `AppKit`, `SwiftUI`, `AVFoundation`, `FluidAudio`, or `WhisperKit` imports.
3. Add Swift Testing (`import Testing`) coverage in `Tests/DictateCoreTests/` for every new behavior or bug fix.
4. Format and verify before opening a pull request:
   ```bash
   make format
   make check
   ```

All pull requests must pass `make check` with zero compiler warnings, zero strict `swift-format` lint errors, and all unit tests green.
