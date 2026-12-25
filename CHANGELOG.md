# Changelog

All notable changes to Dictate are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and Dictate adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.7.4] - 2026-12-25

### Fixed

- **Stopped repeated phrase loops during dictation**: Restored Whisper timestamp rules when custom vocabulary or continuous dictation context is active, and filtered corrupted-timestamp and repeated-phrase decoder loops so unfinished sentences no longer repeat at the end of a transcript.

## [0.7.3] - 2026-12-22

### Fixed

- **Stopped "Thank you." and vocabulary hallucinations on quiet pauses and background noise**: Tightened speech detection to require sustained vocal-formant energy—ignoring low-frequency desk/key thumps, typing clicks, ambient noise drift, and breaths—and added per-segment Whisper confidence and timestamp verification so non-speech spans never insert phantom "Thank you." phrases while real spoken "Thank you." remains intact.

## [0.7.2] - 2026-12-21

### Changed

- **Settings starts fresh on General**: Closing and reopening **Settings...** now resets selection back to **General** at the top of the sidebar, while direct shortcuts such as **Vocabulary...** still open their target tab.

## [0.7.1] - 2026-12-21

### Added

- **Start dictating again without waiting**: You can now start a new dictation immediately while the previous one is still finishing transcription—the earlier dictation completes and pastes in order in the background (or waits for its original app if you switched windows) while your new dictation starts recording right away.
- **Quick Vocabulary shortcut in the menu bar**: Added a **Vocabulary...** item directly to the menu-bar menu so you can jump straight to custom terms without navigating Settings.

### Changed

- **Seamless deferred pasting after switching windows**: If you switch to another window right after stopping a long dictation while the final words finish transcribing, Dictate now quietly waits up to 60 seconds and pastes the remaining text automatically as soon as you return to the original app.
- **Direct one-click paste from history**: Renamed the menu-bar history menu to **Paste Transcript**—selecting any saved transcript now pastes it directly into your active cursor instead of only copying it to the clipboard.

### Fixed

- **Typing or switching windows no longer aborts dictation**: Once dictation is underway, pressing keys (such as `Cmd+Tab`, arrow keys, or typing) no longer cancels an active session—only `Escape` aborts dictation, while immediate symbol/accent chords on a single modifier still work normally.
- **Floating pill waveform stays visible across window switches**: The floating dictation pill now keeps showing the live waveform when switching windows or spaces and reveals the cancel `X` button only while your pointer is actually hovering over it.

## [0.7.0] - 2026-12-21

### Added

- **Continuous transcription for long dictations**: Dictate now transcribes and inserts completed sentences in the background while you keep speaking, keeping your work visible and saved in the target app and cutting the wait time when you stop.
- **Pause-aware sentence continuity**: Thinking pauses mid-sentence stay connected as one continuous sentence instead of inserting premature full stops, and long uninterrupted sentences flush cleanly without artificial breaks.
- **Focus-safe incremental pasting**: During a long dictation, Dictate pins incremental inserts to the app where you started—buffering text if you briefly switch windows to check a reference and pasting it automatically when you return, or copying any remaining text to the clipboard if you finish in another app.

## [0.6.0] - 2026-12-20

### Changed

- **Curated model lineup with clear strengths**: Narrowed local models to three best-in-class choices—**Whisper Large v3 Turbo** (`Most Accurate`), **Parakeet Ultra** (`Fastest`), and **Whisper Small** (`Compact`)—so every model supports custom vocabulary and each row clearly shows what it is best for.
- **Cleaner Models and Settings layout**: Aligned model action controls into a consistent column, folded loaded status into quiet row metadata, and removed the redundant Settings sidebar status footer.
- **Automatic activation after download**: Downloading a model in **Settings -> Models** now activates and prepares it automatically once finished, while previously downloaded models remain ready to switch back to with **Use**.

### Fixed

- **Clearer shortcut hints**: Notifications and Settings prompts now show a single shortcut—preferring your connected external keyboard's binding when active and falling back to your default shortcut—instead of appending misleading `+1` counts.

## [0.5.0] - 2026-12-20

### Added

- **Configurable transcript history**: Choose how many recent transcripts Dictate keeps—from **Off** up to **1,000** (default 10) in **Settings -> General**. Turning history **Off** discards every dictation right after pasting, clears any saved history, and hides the **Transcripts** menu.
- **Full transcript previews**: Hover over any shortened or multi-line entry in the **Transcripts** menu to read the full text before copying.

### Changed

- **Cleaner menu bar and status**: The menu-bar icon now subtly dims whenever Dictate is not ready (such as during a download, model setup, or missing permissions) and stays crisp when ready. The menu-bar menu shows status only when your attention is needed, removes extra shortcut and count labels, and leaves software updates in **Settings -> About**. The Settings sidebar footer now shows a clean status indicator that jumps straight to **Models** or **Permissions** when clicked.
- **Faster transition to pasted text**: The floating dictation pill now begins fading out as soon as transcription finishes and pasting starts, handing off smoothly into your inserted text.

## [0.4.0] - 2026-12-19

### Added

- **About view in Settings**: See your installed version, release date, software update controls, What's New release notes, and quick links to GitHub in one place.

### Changed

- **Refined Settings experience**: Updated Settings to feel right at home alongside macOS System Settings, with native Liquid Glass styling, a fixed sidebar where labels and model names stay fully readable, clearer typography throughout, and software updates consolidated under **About**.
- **Redesigned floating dictation indicator**: Replaced the volume bar with a symmetrical, centered pill that reacts live across 7 speech frequency bands and adapts smoothly to both quiet and loud microphones. It fades cleanly in and out, transitions into a subtle wave while transcribing without changing size, and reveals a cancel button when you hover over it.

### Fixed

- **No more phantom text on silence**: Releasing your dictation shortcut without speaking no longer inserts stray phrases like "Thank you." Dictate now ignores silence, steady background hum, and brief key clicks before transcribing.
- **Steady menu-bar icon**: The menu-bar icon stays locked in place instead of shifting slightly when switching between idle, listening, and transcribing states.

## [0.3.0] - 2026-12-19

### Added

- Added `Parakeet Ultra` and `Cohere Transcribe 2.0 Nano` (with `.clean` stutter-removal decoding) to the local model catalog.
- Added decode-time custom vocabulary support: plain vocabulary terms guide `Whisper` via `promptTokens` and `Parakeet Ultra`/`TDT v3` via `setCustomVocabulary`, and restore exact casing post-transcription.
- Added an `Add space after dictation` option in General Settings (enabled by default) that appends a trailing space when pasting so consecutive dictations separate cleanly.
- Added a `Test Vocabulary` scratchpad field in Vocabulary Settings with inline `Dictate` and `Clear` controls and live exact-term match feedback.
- Added opt-out **Auto-punctuate sentences** (terminal punctuation for multi-word clauses plus English and German question-mark repair) and **Spoken formatting commands** (breaks, bullet and ordered lists including inline `1. … 2. …`, unambiguous EN/DE punctuation, brackets, quotes, symbols, `all caps`, and `scratch that` / `streich das` self-corrections, plus a collapsible command reference) in General Settings, alongside conservative stuttered function-word deduplication in filler removal.

### Changed

- Made `Whisper Large v3 Turbo` the default recommended model for higher multilingual, accented-speech, and custom-vocabulary accuracy.
- Preload and compile the active model in the background at app startup, on download, and on model selection (showing `Preparing…` while warming up) so the first dictation transcribes without a cold-load delay.
- Updated the floating overlay to a compact pill during recording (gray pulsating dot while initializing, red dot once live) and a compact circular loading indicator during transcription, and fixed Liquid Glass overlay sizing on macOS 26+ so pills no longer clip or lose horizontal padding.
- Simplified the Custom Vocabulary settings form to a single plain-term input while preserving backward compatibility for existing spoken-phrase overrides.

### Fixed

- Replaced per-session `AVAudioEngine` capture with an input-only CoreAudio `AUHAL` unit and mastering-quality resampling to eliminate ~600 ms startup delays and clipped sentence beginnings when output and input devices differ (such as AirPlay + USB microphone).
- Removed manual 1-second digital zero-padding in `FluidAudioEngine` that caused hallucinated words on short utterances, and fixed Parakeet model deletion paths to match FluidAudio's actual folder names.
- Terminated Whisper vocabulary `promptTokens` with a period so custom vocabulary hints no longer bias Whisper to omit sentence-ending punctuation.
- Aligned Settings hint copy with macOS System Settings conventions by placing control descriptions directly beneath their labels and left-aligning section footers.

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

[0.5.0]: https://github.com/sgruetter/dictate/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/sgruetter/dictate/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/sgruetter/dictate/compare/v0.2.3...v0.3.0
[0.2.3]: https://github.com/sgruetter/dictate/compare/v0.2.2...v0.2.3
[0.2.2]: https://github.com/sgruetter/dictate/compare/v0.2.1...v0.2.2
[0.2.1]: https://github.com/sgruetter/dictate/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/sgruetter/dictate/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/sgruetter/dictate/releases/tag/v0.1.0
