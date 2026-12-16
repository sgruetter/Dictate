import DictateCore
import Testing

@Suite("ShortcutGestureEngine")
struct ShortcutGestureEngineTests {
    @Test("Auto mode short tap keeps dictation running until second tap")
    func autoModeShortTapToggles() {
        var engine = ShortcutGestureEngine()

        let down1 = engine.handle(
            .shortcutDown(at: .milliseconds(0)),
            mode: .auto,
            isSingleModifier: true,
            isUnderway: false,
            canStart: true
        )
        #expect(down1 == .start)

        // Release after 120 ms (< 300 ms threshold): stay listening.
        let up1 = engine.handle(
            .shortcutUp(at: .milliseconds(120)),
            mode: .auto,
            isSingleModifier: true,
            isUnderway: true,
            canStart: false
        )
        #expect(up1 == .none)

        // Second press stops dictation.
        let down2 = engine.handle(
            .shortcutDown(at: .milliseconds(2_000)),
            mode: .auto,
            isSingleModifier: true,
            isUnderway: true,
            canStart: false
        )
        #expect(down2 == .stop)
    }

    @Test("Auto mode hold at or above 300 ms stops on release")
    func autoModeHoldStopsOnRelease() {
        var engine = ShortcutGestureEngine()

        let down = engine.handle(
            .shortcutDown(at: .milliseconds(100)),
            mode: .auto,
            isSingleModifier: true,
            isUnderway: false,
            canStart: true
        )
        #expect(down == .start)

        let up = engine.handle(
            .shortcutUp(at: .milliseconds(400)),
            mode: .auto,
            isSingleModifier: true,
            isUnderway: true,
            canStart: false
        )
        #expect(up == .stop)
    }

    @Test("Hold mode stops immediately on release regardless of hold length")
    func holdModeAlwaysStopsOnRelease() {
        var engine = ShortcutGestureEngine()

        let down = engine.handle(
            .shortcutDown(at: .milliseconds(0)),
            mode: .hold,
            isSingleModifier: false,
            isUnderway: false,
            canStart: true
        )
        #expect(down == .start)

        let up = engine.handle(
            .shortcutUp(at: .milliseconds(50)),
            mode: .hold,
            isSingleModifier: false,
            isUnderway: true,
            canStart: false
        )
        #expect(up == .stop)
    }

    @Test("Toggle mode ignores release even after a long hold")
    func toggleModeIgnoresRelease() {
        var engine = ShortcutGestureEngine()

        let down = engine.handle(
            .shortcutDown(at: .milliseconds(0)),
            mode: .toggle,
            isSingleModifier: false,
            isUnderway: false,
            canStart: true
        )
        #expect(down == .start)

        let up = engine.handle(
            .shortcutUp(at: .milliseconds(1_500)),
            mode: .toggle,
            isSingleModifier: false,
            isUnderway: true,
            canStart: false
        )
        #expect(up == .none)
    }

    @Test("Single modifier cancels dictation when chorded with another key")
    func singleModifierCancelsOnOtherKey() {
        var engine = ShortcutGestureEngine()

        let down = engine.handle(
            .shortcutDown(at: .milliseconds(0)),
            mode: .auto,
            isSingleModifier: true,
            isUnderway: false,
            canStart: true
        )
        #expect(down == .start)

        // Pressing another key while Right Option is down cancels dictation so accents still work.
        let chord = engine.handle(
            .otherKeyPressed,
            mode: .auto,
            isSingleModifier: true,
            isUnderway: true,
            canStart: false
        )
        #expect(chord == .cancel)

        // Releasing Right Option afterwards emits nothing.
        let up = engine.handle(
            .shortcutUp(at: .milliseconds(500)),
            mode: .auto,
            isSingleModifier: true,
            isUnderway: false,
            canStart: true
        )
        #expect(up == .none)
    }

    @Test("Key repeat events while held are ignored and external stop does not restart")
    func keyRepeatAndExternalEndAreSafe() {
        var engine = ShortcutGestureEngine()

        #expect(
            engine.handle(
                .shortcutDown(at: .milliseconds(0)),
                mode: .hold,
                isSingleModifier: false,
                isUnderway: false,
                canStart: true
            ) == .start
        )

        engine.noteSessionEndedExternally()

        // Key repeat arriving after silence auto-stop must not restart dictation.
        #expect(
            engine.handle(
                .shortcutDown(at: .milliseconds(500)),
                mode: .hold,
                isSingleModifier: false,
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
                isSingleModifier: true,
                isUnderway: false,
                canStart: true
            ) == .none
        )

        #expect(
            engine.handle(
                .escapePressed,
                mode: .auto,
                isSingleModifier: true,
                isUnderway: true,
                canStart: false
            ) == .cancel
        )

        // Escape also cancels while stopping/transcribing when canCancel is true.
        #expect(
            engine.handle(
                .escapePressed,
                mode: .auto,
                isSingleModifier: true,
                isUnderway: false,
                canStart: false,
                canCancel: true
            ) == .cancel
        )
    }
}
