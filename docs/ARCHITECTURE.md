# Architecture

`Dictate` splits pure dictation logic (`DictateCore`) from macOS integration and UI (`Dictate`) so state machines, gesture timing, text pipelines, and coordination run deterministically in headless tests.

## Module Boundaries

- **`Sources/DictateCore/`**: Pure Swift 6 domain library (`Foundation` and `Observation` only). Owns model catalog metadata, language rules, settings persistence, the session state machine, shortcut gesture detection, local text post-processing, protocol seams, and `DictationCoordinator`.
- **`Sources/Dictate/`**: macOS executable target (`SwiftUI`, `AppKit`, `AVFoundation`, `CoreAudio`, `Carbon`, `ServiceManagement`, `FluidAudio`, `WhisperKit`). Implements the `DictateCore` protocols and renders the menu bar menu, floating pill HUD, and Settings window.
- **`Tests/DictateCoreTests/`**: Headless Swift Testing suite targeting `DictateCore` with injected fakes and controllable clocks.

## Core Data Flow

1. **Shortcut Trigger (`CGEventShortcutMonitor` -> `ShortcutInputMatcher` -> `ShortcutGestureEngine`)**:
   - Captures global keyboard and modifier events through `CGEventTap` without activating the app.
   - Supports multiple shortcuts across a `Default (Any Keyboard)` fallback group and `Per-Keyboard Shortcuts` bound to specific internal or external keyboards. When a keyboard has specific shortcuts configured, only its shortcuts apply on that keyboard (`Any Keyboard` acts as a fallback for unconfigured keyboards).
   - Supports standard key combinations (for example, `Option + Space`), bare function keys (`F1`–`F20`), and single modifier keys (default Right Option).
   - When per-keyboard shortcuts are configured and macOS Input Monitoring permission is granted, pairs `CGEventTap` with an on-demand `IOHIDManager` observer (`KeyboardHIDMonitor` + `HIDKeyCorrelator`) to attribute keypresses to their source keyboard. Users without per-keyboard shortcuts are never prompted for Input Monitoring, and if Input Monitoring is missing or revoked, per-keyboard shortcuts pause while `Any Keyboard` shortcuts stay active.
   - Pressing any other key while holding a single modifier cancels the modifier trigger so accented characters and normal shortcuts continue to work.
   - Supports three global trigger modes:
     - `auto` (default): A tap shorter than 300 ms toggles hands-free recording; holding 300 ms or longer stops recording on release.
     - `hold`: Records while held and stops on release.
     - `toggle`: One press starts recording and the next press stops it.
   - Pressing any valid shortcut for the pressed keyboard stops an active hands-free session, and pressing `Escape` on any keyboard cancels the session and discards audio without inserting text.

2. **Session Lifecycle (`DictationSessionMachine` + `DictationCoordinator`)**:
   - Explicit phases: `idle`, `starting`, `listening`, `stopping`, and `error(String)`.
   - Every start and teardown increments a monotonic `run` token so late async callbacks from an older session cannot mutate or paste into a newer run.
   - Stopping a live capture waits a 250 ms stop-tail before closing the audio stream so the final syllable reaches the recognizer.
   - Configurable silence auto-stop (off, 30 s, 60 s, or 120 s) prevents runaway recordings in toggle mode.
   - Configurable idle model unload timer (0, 5, 15, or 60 minutes, or never) releases CoreML memory after inactivity.
   - Failed transcriptions retain the captured 16 kHz PCM samples in memory for one-click retry until dismissed or replaced by a new session.
   - Triggering dictation before any local model is downloaded selects the recommended model (`Whisper Large v3 Turbo`), downloads and preloads it automatically, requests any missing Microphone or Accessibility permissions on demand (never at launch), and posts native macOS `UserNotifications` banners when download starts and when dictation is ready.

3. **Audio Capture (`AVAudioCaptureService`)**:
   - Captures microphone input through an input-only CoreAudio `AUHAL` unit (output bus disabled so macOS never builds an output-coupled aggregate device such as AirPlay + USB mic), optionally binds a user-selected CoreAudio input device UID, and converts audio via a mastering-quality `AVAudioConverter` to 16 kHz mono `Float32` PCM samples.
   - Publishes 7-band speech spectrum samples (`VoiceSpectrumAnalyzer` + `AudioMeterNormalizer`) and broadband RMS levels to drive the pill meter, silence auto-stop detector, and pre-transcription speech gate (`SpeechAudioGate`).

4. **Local Speech Engines (`CompositeSpeechEngine`)**:
   - **`WhisperKitEngine` (Whisper Large v3 Turbo, Small, Base, Tiny)**: Downloads and loads CoreML Whisper bundles under `~/Library/Application Support/Dictate/Models/whisper/`. Supports 99+ languages with either auto-detect or an explicit ISO-639-1 language hint, and injects custom vocabulary terms as `promptTokens` into the decoder.
   - **`CohereEngine` (Cohere Transcribe 2.0 Nano)**: Downloads and loads CoreML Cohere 2.0 Nano bundles under `~/Library/Application Support/Dictate/Models/cohere/`. Supports 14 languages with auto-detect or an explicit language hint and `.clean` stutter-removal decoding on the Apple Neural Engine.
   - **`FluidAudioEngine` (Parakeet Ultra, TDT v3, and TDT v2)**: Downloads and loads CoreML bundles on the Apple Neural Engine under `~/Library/Application Support/Dictate/Models/parakeet/`. Parakeet Ultra and TDT v3 auto-detect across 25 European languages and apply decode-time custom vocabulary biasing; Parakeet TDT v2 targets English.
   - Each backend warms up its CoreML pipeline on load to avoid first-utterance compilation delay; `DictationCoordinator` preloads the selected model in the background at app launch, on download, and on selection (unless `Unload idle model` is set to `Right after dictation`), and `CompositeSpeechEngine` coalesces concurrent loads so dictation joins any in-flight preload.

5. **Local Text Post-Processing (`DictationTextPipeline`)**:
   - Runs optional filler-word and function-word stutter removal, optional spoken formatting commands (line/paragraph breaks, bullet and ordered lists including inline `1. … 2. …` splitting, unambiguous EN/DE punctuation, brackets, quotes, symbols, `all caps`, and `scratch that` self-corrections), and optional deterministic sentence punctuation and English/German question-mark repair before applying custom vocabulary replacements and canonical casing so exact spelling (such as `SwiftPM`, `PostgreSQL`, or `AGENTS.md`) is preserved.
   - Formats the cleaned transcript for insertion, optionally appending a trailing space (enabled by default) so consecutive dictations separate cleanly while keeping recent-transcript history trimmed.

6. **Universal Text Insertion (`PasteboardTextInserter`)**:
   - Saves all current `NSPasteboard.general` item representations and records `changeCount`.
   - Writes the transcript string alongside `org.nspasteboard.TransientType` and `org.nspasteboard.AutoGeneratedType` so clipboard managers ignore the transient write.
   - Posts synthetic `Cmd+V` key-down and key-up events through `CGEvent` (`.cghidEventTap`).
   - Restores the previous clipboard contents after 150 ms if `changeCount` has not been altered by the user in the meantime.
   - If Accessibility permission is absent, leaves the transcript on the clipboard and signals a fallback status instead of dropping the text.
   - Retains the last 10 transcripts in memory for one-click copy and clearing from the menu bar, with an opt-in setting (off by default) to persist them locally in `recent-transcripts.json` with `0600` file permissions and delete the file when disabled or cleared.

7. **UI Surface (`MenuBarExtra` + `RecordingHUDController` + `SettingsWindowController` + `SettingsView`)**:
   - Runs as a menu bar agent (`LSUIElement = true`) with no Dock icon.
   - Displays a borderless, floating, non-activating `NSPanel` (`canJoinAllSpaces`, `fullScreenAuxiliary`) backed by `NSGlassEffectView` on macOS 26+ (with `.ultraThinMaterial` fallback on macOS 15) centered near the bottom of the active screen during non-idle phases so focus never leaves the target editor or terminal.
   - Presents Settings in a resizable `NavigationSplitView` window managed by `SettingsWindowController`, opening and focusing the `Permissions` pane automatically when dictation starts with missing Microphone or Accessibility permissions.
   - Integrates Sparkle 2 behind the `SoftwareUpdating` protocol (`SparkleSoftwareUpdater`) for manual and scheduled signed updates from GitHub Releases (`appcast.xml`) once `SUPublicEDKey` is configured in `Config/Info.plist`.
