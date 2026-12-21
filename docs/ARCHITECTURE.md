# Architecture

`Dictate` splits pure dictation logic (`DictateCore`) from macOS integration and UI (`Dictate`) so state machines, gesture timing, text pipelines, and coordination run deterministically in headless tests.

## Module Boundaries

- **`Sources/DictateCore/`**: Pure Swift 6 domain library (`Foundation` and `Observation` only). Owns model catalog metadata, language rules, settings persistence, the session state machine, shortcut gesture detection, local text post-processing, protocol seams, and `DictationCoordinator`.
- **`Sources/Dictate/`**: macOS executable target (`SwiftUI`, `AppKit`, `AVFoundation`, `AudioToolbox`, `CoreAudio`, `Carbon`, `IOKit`, `QuartzCore`, `ServiceManagement`, `UserNotifications`, `FluidAudio`, `WhisperKit`, `Sparkle`). Implements the `DictateCore` protocols and renders the menu bar menu, floating pill HUD, and Settings window.
- **`Tests/DictateCoreTests/`**: Headless Swift Testing suite targeting `DictateCore` with injected fakes and controllable clocks.

## Core Data Flow

1. **Shortcut Trigger (`CGEventShortcutMonitor` -> `ShortcutInputMatcher` -> `ShortcutGestureEngine`)**:
   - Captures global keyboard and modifier events through `CGEventTap` without activating the app.
   - Supports multiple shortcuts across an `Any Keyboard` fallback group and `Per-Keyboard` rules bound to specific internal or external keyboards. When a keyboard has specific shortcuts configured, only its shortcuts apply on that keyboard (`Any Keyboard` acts as a fallback for unconfigured keyboards).
   - Supports standard key combinations (for example, `Option + Space`), bare function keys (`F1`–`F20`), and single modifier keys (default Right Option).
   - When per-keyboard shortcuts are configured and macOS Input Monitoring permission is granted, pairs `CGEventTap` with an on-demand `IOHIDManager` observer (`KeyboardHIDMonitor` + `HIDKeyCorrelator`) to attribute keypresses to their source keyboard. Users without per-keyboard shortcuts are never prompted for Input Monitoring, and if Input Monitoring is missing or revoked, per-keyboard shortcuts pause while `Any Keyboard` shortcuts stay active.
   - Pressing another key within 300 ms while holding a single modifier cancels the accidental modifier trigger so accented characters and symbols continue to work; once dictation is established, only `Escape` cancels so switching windows, navigating, or typing never aborts dictation.
   - Supports three global trigger modes:
     - `auto` (default): A tap shorter than 300 ms toggles hands-free recording; holding 300 ms or longer stops recording on release.
     - `hold`: Records while held and stops on release.
     - `toggle`: One press starts recording and the next press stops it.
   - Pressing any valid shortcut for the pressed keyboard stops an active hands-free session, and pressing `Escape` on any keyboard cancels the session and discards audio without inserting text.

2. **Session Lifecycle (`DictationSessionMachine` + `DictationCoordinator`)**:
   - Explicit phases: `idle`, `starting`, `listening`, `stopping`, and `error(String)`.
   - Every start and teardown increments a monotonic `run` token so late async callbacks from an older session cannot mutate or paste into a newer run.
   - Stopping a live capture waits a 250 ms stop-tail before closing the audio stream so the final syllable reaches the recognizer, and passes the captured PCM through `SpeechAudioGate` to skip silent, steady-hum, or brief key-click captures before transcription. Starting a new dictation while a previous session is still finishing promotes the earlier finalization to a serialized background queue (draining stop-tail audio immediately if needed) so you can start speaking right away without losing or reordering text.
   - During long sessions (5 seconds or more of uncommitted audio, then continuing once 3 seconds remain), `ContinuousTranscriptionSession` runs periodic background transcription passes using `LocalAgreement-2` stabilization, committing and trimming completed sentences once subsequent speech confirms the boundary (with a 24-second clause-level fallback that omits forced terminal punctuation so thinking pauses and long sentences stay unbroken).
   - Configurable silence auto-stop (off, 30 s, 60 s, or 120 s) prevents runaway recordings in toggle mode.
   - Configurable idle model unload timer (0, 5, 15, or 60 minutes, or never) releases CoreML memory after inactivity.
   - Failed transcriptions retain the captured 16 kHz PCM samples in memory for one-click retry and zero them with `memset_s` on retry, dismissal, shutdown, or after 5 minutes.
   - Triggering dictation before any local model is downloaded selects the recommended model (`Whisper Large v3 Turbo`), downloads and preloads it automatically, requests any missing Microphone or Accessibility permissions on demand (never at launch), and posts native macOS `UserNotifications` banners when download starts and when dictation is ready.

3. **Audio Capture (`AVAudioCaptureService`)**:
   - Captures microphone input through an input-only CoreAudio `AUHAL` unit (output bus disabled so macOS never builds an output-coupled aggregate device such as AirPlay + USB mic), optionally binds a user-selected CoreAudio input device UID, and converts audio via a mastering-quality `AVAudioConverter` to 16 kHz mono `Float32` PCM samples. Supports non-destructive snapshots and prefix trimming (zeroing discarded PCM with `SecureMemory.zero`) so long continuous sessions keep memory bounded.
   - Runs a zero-allocation 256-point FFT (`VoiceSpectrumAnalyzer`) on the render stream to emit peak-held 7-band speech spectrum samples and broadband RMS levels; `DictationCoordinator` normalizes the 7 bands via `AudioMeterNormalizer` for the pill HUD and uses broadband RMS for silence auto-stop.

4. **Local Speech Engines (`CompositeSpeechEngine`)**:
   - **`WhisperKitEngine` (Whisper Large v3 Turbo, Whisper Small)**: Downloads and loads CoreML Whisper bundles under `~/Library/Application Support/Dictate/Models/whisper/`. Supports 99+ languages with either auto-detect or an explicit ISO-639-1 language hint, enables `suppressBlank`, and injects custom vocabulary terms as `promptTokens` into the decoder.
   - **`FluidAudioEngine` (Parakeet Ultra)**: Downloads and loads CoreML bundles on the Apple Neural Engine under `~/Library/Application Support/Dictate/Models/parakeet/`. Auto-detects across 25 European languages and applies decode-time custom vocabulary biasing.
   - Each backend warms up its CoreML pipeline on load to avoid first-utterance compilation delay; `DictationCoordinator` preloads the selected model in the background at app launch, on download, and on selection (unless `Unload idle model` is set to `Right after dictation`), automatically activates a model once its download finishes, and `CompositeSpeechEngine` coalesces concurrent loads so dictation joins any in-flight preload.

5. **Local Text Post-Processing (`DictationTextPipeline`)**:
   - Runs optional filler-word and function-word stutter removal, optional spoken formatting commands (line/paragraph breaks, bullet and ordered lists including inline `1. … 2. …` splitting, unambiguous EN/DE punctuation, brackets, quotes, symbols, `all caps`, and `scratch that` self-corrections), and optional deterministic sentence punctuation and English/German question-mark repair before applying custom vocabulary replacements and canonical casing so exact spelling (such as `SwiftPM`, `PostgreSQL`, or `AGENTS.md`) is preserved.
   - Formats the cleaned transcript for insertion, optionally appending a trailing space (enabled by default) so consecutive dictations separate cleanly while keeping recent-transcript history trimmed.

6. **Universal Text Insertion (`PasteboardTextInserter`)**:
   - Refuses to paste or touch the clipboard while macOS Secure Input is active.
   - Snapshots non-sensitive `NSPasteboard.general` items (skipping concealed, 1Password, transient, and auto-generated entries) and records `changeCount`.
   - Writes the transcript string alongside `org.nspasteboard.TransientType` and `org.nspasteboard.AutoGeneratedType` so clipboard managers ignore the transient write.
   - Posts synthetic `Cmd+V` key-down and key-up events through `CGEvent` (`.cghidEventTap`).
   - Restores the previous clipboard contents after 150 ms if `changeCount` has not been altered by the user in the meantime.
   - If Accessibility permission is absent, leaves the transcript on the clipboard and signals a fallback status instead of dropping the text.
   - Serializes clipboard writes and pins mid-session incremental pastes to the frontmost app active when dictation started; if the user temporarily switches windows, committed chunks buffer until focus returns, and if dictation stops while another app is focused after earlier chunks were pasted, the remaining tail waits silently for up to 60 seconds and pastes automatically once focus returns to the original app while the full dictation is recorded as one combined entry in `recentTranscripts`.
   - Retains configurable recent transcripts in memory (default `10`, selectable from `Off` up to `1,000`) for one-click pasting from the `Paste Transcript` menu (with full-text hover tooltips) and clearing from the menu bar, hiding the menu when set to `Off`, with an opt-in setting (off by default) to persist them locally in `recent-transcripts.json` with `0600` file permissions and delete the file immediately when disabled, turned off, or cleared.

7. **UI Surface (`MenuBarExtra` + `RecordingHUDController` + `SettingsWindowController` + `SettingsView`)**:
   - Runs as a menu bar agent (`LSUIElement = true`) with no Dock icon, rendering fixed-width template menu-bar icons that dim when Dictate is idle and not ready and showing a status row in the menu only when attention or progress is needed.
   - Displays a borderless, floating, non-activating `NSPanel` (`canJoinAllSpaces`, `fullScreenAuxiliary`) backed by `NSGlassEffectView` on macOS 26+ (with `.ultraThinMaterial` fallback on macOS 15) centered near the bottom of the active screen for active sessions, errors, and transient notices. Uses a fixed-size symmetrical 7-bar pill (pulsing dots while starting, live 7-band spectrum while listening, traveling wave while transcribing, hover-to-cancel via `.activeAlways` tracking), fading out smoothly as pasting begins before clipboard restoration completes.
   - Presents Settings in a resizable `NavigationSplitView` window managed by `SettingsWindowController` with a fixed non-collapsible sidebar and an `About` tab (`AboutSettingsView` + `ChangelogParser`) displaying bundled `CHANGELOG.md` release notes, GitHub links, and software update controls, opening `Permissions` automatically when dictation starts with missing Microphone or Accessibility access.
   - Integrates Sparkle 2 behind the `SoftwareUpdating` protocol (`SparkleSoftwareUpdater`) for manual and scheduled signed updates from GitHub Releases (`appcast.xml`) using `SUPublicEDKey` configured in `Config/Info.plist`.
