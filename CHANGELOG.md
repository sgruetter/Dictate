# Changelog

All notable changes to Dictate are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and Dictate adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.2.3] - 2026-12-19

### Changed

- Reorganized Settings with a dedicated `Shortcuts` sidebar tab, clickable shortcut pills that record directly without a separate `Record` button, shorter section guidance, and automatic background refresh with all manual Refresh buttons removed.

### Fixed

- Fixed the Settings titlebar scrolling overlap by using `NSHostingController` and a visible unified toolbar backdrop.
- Fixed Vocabulary replacement text-field alignment inside the grouped form and prevented clipping of the sidebar status footer.

## [0.2.2] - 2026-12-19

### Changed

- Simplified the menu-bar menu by removing `Shortcut Mode` and `Copy Last Transcript`, renaming `Recent Transcripts` to `Transcripts`, and adding a colored status indicator dot matching Settings.

## [0.2.1] - 2026-12-19

### Changed

- Hide the menu-bar update item when no update is available and show a single `Install Update` action when a new version is ready.
- Publish GitHub Release notes directly from `CHANGELOG.md`.

## [0.2.0] - 2026-12-19

### Added

- Per-keyboard and multi-shortcut dictation triggers with `Default (Any Keyboard)` fallback, bare `F1`–`F20` support, and on-demand Input Monitoring permission.
- Automatic and manual in-app updates via Sparkle 2 using signed GitHub Releases (`appcast.xml`).
- Automatic Settings presentation on the `Permissions` pane when dictation starts with missing Microphone or Accessibility access.

### Changed

- Updated the floating HUD and Settings window to macOS Liquid Glass (`NSGlassEffectView` on macOS 26+, sidebar `NavigationSplitView`, and unified toolbar).

### Fixed

- Reliably bring the Settings window and update dialog to the foreground with focus across Spaces and tiling window managers (such as OmniWM).

## [0.1.0] - 2026-12-17

### Added

- Initial Apple Silicon macOS 15+ menu-bar dictation app with local CoreML speech recognition (`Parakeet TDT v3`, `Parakeet TDT v2`, and `Whisper` models).
- Global hotkey triggers (`Auto`, `Hold`, and `Toggle` modes with `Escape` cancel), non-activating floating HUD, filler-word removal, custom vocabulary, microphone selection, silence auto-stop, and idle model unloading.
- Privacy-first clipboard insertion with restoration, transient pasteboard markers, Secure Input detection, and opt-in recent transcript history.
- Signed and double-notarized DMG packaging via GitHub Actions.

[0.2.3]: https://github.com/sgruetter/dictate/compare/v0.2.2...v0.2.3
[0.2.2]: https://github.com/sgruetter/dictate/compare/v0.2.1...v0.2.2
[0.2.1]: https://github.com/sgruetter/dictate/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/sgruetter/dictate/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/sgruetter/dictate/releases/tag/v0.1.0
