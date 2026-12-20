<div align="center">
  <img src="docs/assets/app-icon.png" alt="Dictate app icon" width="112" height="112" />

  <h1>Dictate</h1>

  <p>
    Local voice dictation for macOS that pastes text directly at your cursor.<br />
    Runs on Apple Silicon with no cloud, no account, and no subscription.
  </p>

  <p>
    <a href="https://github.com/sgruetter/dictate/releases/latest"><strong>Download Latest Release</strong></a>
    &nbsp;·&nbsp;
    Requires macOS 15+ on Apple Silicon
  </p>
</div>

---

## What It Does

- **Fully local.** Speech recognition runs on-device on Apple Silicon CoreML. No account, no subscription, and no telemetry.
- **Simple to use anywhere.** Press your shortcut, speak, and release (or tap again). Text is pasted into any app, browser, editor, or terminal without overwriting your clipboard.
- **Flexible shortcuts.** Use `Auto` (tap for hands-free, hold to speak), `Hold`, or `Toggle`, and press `Escape` anytime to cancel. Bind single modifiers, key combos, or `F1`–`F20` globally or per keyboard.
- **Easy to tailor to your setup.** Pick from three curated local models (**Whisper Large v3 Turbo**, **Parakeet Ultra**, and **Whisper Small**), choose a microphone and language, add custom vocabulary, and toggle filler removal, auto-punctuation, or spoken formatting commands.
- **Lightweight menu-bar app.** Runs quietly in the background with a small floating HUD that does not steal focus, automatic idle model unloading, and optional signed updates.

---

## Getting Started

1. Download `Dictate-<version>-arm64.dmg` from [GitHub Releases](https://github.com/sgruetter/dictate/releases/latest).
2. Open the disk image and drag **Dictate.app** into **Applications**.
3. Launch **Dictate** from Applications to show the microphone icon in the menu bar.
4. Press **Right Option** (or click **Start Dictation** in the menu bar) and grant **Microphone** and **Accessibility** access when prompted.

Dictate downloads and prepares **Whisper Large v3 Turbo** automatically on first use. Open **Settings** from the menu bar to adjust shortcuts, models, language, vocabulary, or audio preferences.

---

## Privacy

- **Local audio only.** Capture and transcription run on your Mac. Audio never leaves the device and is never written to disk; any in-memory retry buffer after a failed transcription is zeroed when cleared or after 5 minutes.
- **Minimal network access.** No telemetry, analytics, or crash reporting. Dictate connects online only to download open-source models from Hugging Face (into `~/Library/Application Support/Dictate/Models`) and to check GitHub Releases for signed updates (configurable in **Settings -> About**).
- **On-demand permissions.** Microphone and Accessibility are requested only when dictation starts; optional Input Monitoring is requested only if you add per-keyboard shortcuts.
- **Clipboard safety.** Pasting restores prior clipboard contents, marks temporary writes as transient, skips concealed password-manager items, and refuses to paste during macOS Secure Input.
- **Optional local history.** Transcript history defaults to 10 entries in memory, can be set to **Off** so nothing is retained after pasting (or up to 1,000 entries), and is only written to disk if you opt in (`0600` permissions, deleted immediately when turned off or cleared).

---

## Build from Source

Requires macOS 15+ on Apple Silicon and Xcode with Swift 6.2 or newer:

```bash
make check    # Format check, strict lint, changelog check, unit tests, and debug build
make install  # Build, sign, and install to /Applications/Dictate.app
make dmg      # Build a versioned .dmg and SHA-256 checksum
```

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/SIGNING-AND-RELEASE.md](docs/SIGNING-AND-RELEASE.md), and [SECURITY.md](SECURITY.md) for details.

## License

MIT License — see [LICENSE](LICENSE) and [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
