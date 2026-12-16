# Dictate

Native Swift 6 macOS menu-bar dictation app powered by local Apple Silicon CoreML models (`FluidAudio` Parakeet and `WhisperKit` Whisper). Press a global shortcut, speak, and text inserts directly at your cursor across native apps, browsers, editors, and terminals. Audio never leaves your Mac.

## Requirements

- macOS 15 or newer on Apple Silicon (`arm64`)

## Install from GitHub Releases

1. Download `Dictate-<version>-arm64.dmg` (and optional `.sha256`) from [GitHub Releases](https://github.com/sgruetter/dictate/releases).
2. Verify the checksum (optional):
   ```bash
   shasum -a 256 -c Dictate-<version>-arm64.dmg.sha256
   ```
3. Open the `.dmg` and drag **Dictate.app** into **Applications**.
4. Launch **Dictate** from Applications. A microphone icon appears in the menu bar.

## First-Time Usage

1. Click the menu-bar microphone icon and select **Start Dictation** (macOS blocks global hotkeys until Accessibility permission is granted once).
2. Allow **Microphone** and **Accessibility** permissions when prompted.
3. If no local speech model is installed yet, Dictate automatically downloads and preloads **Parakeet TDT v3** (25 European languages) from Hugging Face, posts a native macOS notification while downloading, and notifies you again once dictation is ready.
4. Press the global shortcut (default: **Right Option**) in any text field or terminal:
   - **Auto mode (default)**: Tap once to start hands-free dictation and tap again to stop, or hold while speaking and release to paste.
   - **Hold mode**: Hold to speak, release to transcribe and paste.
   - **Toggle mode**: Press to start, press again to stop.
   - Press **Escape** to cancel without inserting text.
5. Open **Settings -> Models** to switch to **Parakeet TDT v2** (English) or **Whisper** models (99 languages with explicit language selection).

## Privacy

- All audio capture and speech recognition run locally on Apple Silicon CoreML. Audio never leaves your Mac.
- Network requests occur only when downloading open-source model weights from Hugging Face into `~/Library/Application Support/Dictate/Models`.
- Pasting uses transient pasteboard markers, skips concealed password-manager clipboard items, and refuses to paste while macOS Secure Input is active.
- The last 10 transcripts stay in memory only unless you enable **Save recent transcripts across restarts** in Settings (`0600` owner-only file, deleted immediately when disabled or cleared).

## Build from Source

Requires Xcode with Swift 6.2 or newer (no Homebrew tools required):

```bash
# Verify formatting, strict lint, tests, and debug build
make check

# Build, sign, and install to /Applications/Dictate.app
make install

# Build a versioned DMG and SHA-256 checksum
make dmg
```

See [docs/SIGNING-AND-RELEASE.md](docs/SIGNING-AND-RELEASE.md) for Developer ID signing, Apple notarization, and publishing a local DMG release to GitHub via `make release-github`.

## Commands

- `make check` — verify formatting, run strict `swift-format` lint, run unit tests, and build
- `make format` — format all Swift files with `.swift-format`
- `make test` — run headless `DictateCoreTests`
- `make bundle` — assemble and sign `dist/Dictate.app`
- `make install` — assemble, sign, and install `/Applications/Dictate.app`
- `make dmg` — build `dist/Dictate-<version>-arm64.dmg` and `.sha256`
- `make release-github` — locally build, sign, notarize, tag, and publish a GitHub Release (`VERSION=v0.1.0 NOTARY_PROFILE=...`)
- `make clean` — remove build artifacts and `dist/`

## License

MIT License — see [LICENSE](LICENSE) and [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
