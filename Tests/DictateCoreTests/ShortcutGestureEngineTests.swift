import DictateCore
import Testing

@Suite("ShortcutGestureEngine")
struct ShortcutGestureEngineTests {
    @Test("Auto mode short tap keeps dictation running until second tap")
    func autoModeShortTapToggles() {
        var engine = ShortcutGestureEngine()

        let down1 = engine.handle(
            .shortcutDown(at: .milliseconds(0), isSingleModifier: true),
            mode: .auto,
            isUnderway: false,
            canStart: true
        )
        #expect(down1 == .start)

        // Release after 120 ms (< 300 ms threshold): stay listening.
        let up1 = engine.handle(
            .shortcutUp(at: .milliseconds(120)),
            mode: .auto,
            isUnderway: true,
            canStart: false
        )
        #expect(up1 == .none)

        // Second press (including from a different shortcut) stops dictation.
        let down2 = engine.handle(
            .shortcutDown(at: .milliseconds(2_000), isSingleModifier: false),
            mode: .auto,
            isUnderway: true,
            canStart: false
        )
        #expect(down2 == .stop)
    }

    @Test("Auto mode hold at or above 300 ms stops on release")
    func autoModeHoldStopsOnRelease() {
        var engine = ShortcutGestureEngine()

        let down = engine.handle(
            .shortcutDown(at: .milliseconds(100), isSingleModifier: true),
            mode: .auto,
            isUnderway: false,
            canStart: true
        )
        #expect(down == .start)

        let up = engine.handle(
            .shortcutUp(at: .milliseconds(400)),
            mode: .auto,
            isUnderway: true,
            canStart: false
        )
        #expect(up == .stop)
    }

    @Test("Hold mode stops immediately on release regardless of hold length")
    func holdModeAlwaysStopsOnRelease() {
        var engine = ShortcutGestureEngine()

        let down = engine.handle(
            .shortcutDown(at: .milliseconds(0), isSingleModifier: false),
            mode: .hold,
            isUnderway: false,
            canStart: true
        )
        #expect(down == .start)

        let up = engine.handle(
            .shortcutUp(at: .milliseconds(50)),
            mode: .hold,
            isUnderway: true,
            canStart: false
        )
        #expect(up == .stop)
    }

    @Test("Toggle mode ignores release even after a long hold")
    func toggleModeIgnoresRelease() {
        var engine = ShortcutGestureEngine()

        let down = engine.handle(
            .shortcutDown(at: .milliseconds(0), isSingleModifier: false),
            mode: .toggle,
            isUnderway: false,
            canStart: true
        )
        #expect(down == .start)

        let up = engine.handle(
            .shortcutUp(at: .milliseconds(1_500)),
            mode: .toggle,
            isUnderway: true,
            canStart: false
        )
        #expect(up == .none)
    }

    @Test("Single modifier cancels only on an immediate chord while later keypresses never abort dictation")
    func singleModifierCancelsOnlyOnImmediateChord() {
        var engine = ShortcutGestureEngine()

        let down = engine.handle(
            .shortcutDown(at: .milliseconds(0), isSingleModifier: true),
            mode: .auto,
            isUnderway: false,
            canStart: true
        )
        #expect(down == .start)

        // Pressing another key within 300 ms while Right Option is down cancels dictation so accents/symbols still work.
        let chord = engine.handle(
            .otherKeyPressed(at: .milliseconds(120)),
            mode: .auto,
            isUnderway: true,
            canStart: false
        )
        #expect(chord == .cancel)

        // Releasing Right Option afterwards emits nothing.
        let up = engine.handle(
            .shortcutUp(at: .milliseconds(500)),
            mode: .auto,
            isUnderway: false,
            canStart: true
        )
        #expect(up == .none)

        // Once dictation is established (>= 300 ms), pressing other keys never aborts and release still stops cleanly.
        #expect(
            engine.handle(
                .shortcutDown(at: .milliseconds(1_000), isSingleModifier: true),
                mode: .auto,
                isUnderway: false,
                canStart: true
            ) == .start
        )
        #expect(
            engine.handle(
                .otherKeyPressed(at: .milliseconds(2_000)),
                mode: .auto,
                isUnderway: true,
                canStart: false
            ) == .none
        )
        #expect(
            engine.handle(
                .shortcutUp(at: .milliseconds(4_000)),
                mode: .auto,
                isUnderway: true,
                canStart: false
            ) == .stop
        )

        // A combo shortcut press does not cancel on `.otherKeyPressed`.
        #expect(
            engine.handle(
                .shortcutDown(at: .milliseconds(5_000), isSingleModifier: false),
                mode: .hold,
                isUnderway: false,
                canStart: true
            ) == .start
        )
        #expect(
            engine.handle(
                .otherKeyPressed(at: .milliseconds(5_050)),
                mode: .hold,
                isUnderway: true,
                canStart: false
            ) == .none
        )
    }

    @Test("Stale modifier release clears pressed state without aborting active dictation")
    func staleModifierReleaseKeepsDictationAlive() {
        var engine = ShortcutGestureEngine()

        #expect(
            engine.handle(
                .shortcutDown(at: .milliseconds(0), isSingleModifier: true),
                mode: .auto,
                isUnderway: false,
                canStart: true
            ) == .start
        )
        #expect(
            engine.handle(
                .modifierReleasedExternally,
                mode: .auto,
                isUnderway: true,
                canStart: false
            ) == .none
        )
        // Next shortcut press stops dictation normally instead of being treated as key repeat.
        #expect(
            engine.handle(
                .shortcutDown(at: .milliseconds(3_000), isSingleModifier: true),
                mode: .auto,
                isUnderway: true,
                canStart: false
            ) == .stop
        )
    }

    @Test("Key repeat events while held are ignored and external stop does not restart")
    func keyRepeatAndExternalEndAreSafe() {
        var engine = ShortcutGestureEngine()

        #expect(
            engine.handle(
                .shortcutDown(at: .milliseconds(0), isSingleModifier: false),
                mode: .hold,
                isUnderway: false,
                canStart: true
            ) == .start
        )

        engine.noteSessionEndedExternally()

        // Key repeat arriving after silence auto-stop must not restart dictation.
        #expect(
            engine.handle(
                .shortcutDown(at: .milliseconds(500), isSingleModifier: false),
                mode: .hold,
                isUnderway: false,
                canStart: true
            ) == .none
        )
    }

    @Test("Escape cancels active dictation and does nothing when idle")
    func escapeCancelsOnlyWhenActive() {
        var engine = ShortcutGestureEngine()

        #expect(
            engine.handle(
                .escapePressed,
                mode: .auto,
                isUnderway: false,
                canStart: true
            ) == .none
        )

        #expect(
            engine.handle(
                .escapePressed,
                mode: .auto,
                isUnderway: true,
                canStart: false
            ) == .cancel
        )

        // Escape also cancels while stopping/transcribing when canCancel is true.
        #expect(
            engine.handle(
                .escapePressed,
                mode: .auto,
                isUnderway: false,
                canStart: false,
                canCancel: true
            ) == .cancel
        )
    }
}
