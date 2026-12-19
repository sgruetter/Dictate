<div align="center">
  <img src="docs/assets/app-icon.png" alt="Dictate app icon" width="112" height="112" />

  <h1>Dictate</h1>

  <p><strong>Fast, private voice dictation for macOS — right at your cursor.</strong></p>

  <p>
    Press a key, speak naturally, and drop clean text into any app, browser, editor, or terminal.<br />
    100% local on Apple Silicon — no cloud, no account, and no subscription.
  </p>

  <p>
    <a href="https://github.com/sgruetter/dictate/releases/latest"><strong>Download Latest Release</strong></a>
    &nbsp;·&nbsp;
    Requires macOS 15+ on Apple Silicon
  </p>
</div>

---

## Why Dictate

- **Instant and 100% private.** Speech recognition runs on-device via Apple Silicon CoreML. Your voice never leaves your Mac.
- **Works everywhere you type.** Transcribed text inserts directly at your cursor in native apps, web apps, IDEs, and terminals without wiping your clipboard.
- **Zero-friction setup.** Open Dictate, press your shortcut, and it automatically downloads the default local speech model and notifies you the moment it is ready.
- **One shortcut, two ways to speak.** Default **Auto** mode adapts to how you press: tap once for hands-free dictation, or hold to speak and release to paste. Prefer one style? Switch to **Hold** or **Toggle**, and press **Escape** anytime to cancel.
- **Multi-keyboard support.** Use different shortcuts on different keyboards. Bind dedicated keys (including single modifiers, key combos, or bare function keys like `F1`–`F20`) to your built-in MacBook keyboard and each external or mechanical keyboard, with default fallback shortcuts for any other keyboard.
- **Clean output, not raw speech.** Strip filler words automatically and add custom vocabulary so names, brands, and technical terms always come out spelled your way.
- **Choose the model that fits.** Starts with fast **Parakeet TDT v3** (25 European languages, automatic detection), with one-click switching to **Parakeet TDT v2** (English) or **Whisper** models (99 languages).
- **Native and quiet.** Built in Swift 6 as a lightweight menu-bar app with a floating HUD that never steals focus, automatic idle memory unloading, and quiet automatic updates.

---

## Getting Started

1. Download `Dictate-<version>-arm64.dmg` from [GitHub Releases](https://github.com/sgruetter/dictate/releases/latest).
2. Open the disk image and drag **Dictate.app** into **Applications**.
3. Launch **Dictate** — a microphone icon appears in your menu bar.
4. Click the menu-bar icon and select **Start Dictation** (or press **Right Option**), then grant **Microphone** and **Accessibility** access when prompted.

Dictate automatically downloads and prepares **Parakeet TDT v3** on first use. After that, press your shortcut anywhere and start talking.

> Want separate keys for an external keyboard? Open **Settings -> General -> Shortcuts** and add rules under **Per-Keyboard Shortcuts**. macOS Input Monitoring is requested only when you add keyboard-specific shortcuts.

---

## Privacy by Design

- **Local transcription only.** All audio capture and speech-to-text inference run on your Mac.
- **Minimal network access.** Dictate connects online only to download open-source speech models from Hugging Face (stored locally in `~/Library/Application Support/Dictate/Models`) and to check GitHub Releases for app updates (which you can turn off in Settings).
- **Clipboard and password safety.** Pasting restores your previous clipboard, marks temporary writes as transient for clipboard managers, skips concealed password-manager items, and refuses to paste during macOS Secure Input.
- **Ephemeral history.** The last 10 transcripts stay in memory only unless you opt in to saving them locally (`0600` owner-only permissions, wiped immediately when turned off or cleared).

---

## Build from Source

Requires macOS 15+ on Apple Silicon and Xcode with Swift 6.2 or newer:

```bash
make check    # Format check, strict lint, unit tests, and debug build
make install  # Build, sign, and install to /Applications/Dictate.app
make dmg      # Build a versioned .dmg and SHA-256 checksum
```

For architecture details, release signing, and notarization, see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) and [docs/SIGNING-AND-RELEASE.md](docs/SIGNING-AND-RELEASE.md).

## License

MIT License — see [LICENSE](LICENSE) and [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
