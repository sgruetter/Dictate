import DictateCore
import Testing

@Suite("ShortcutInputMatcher and HIDKeyCorrelator")
struct ShortcutInputMatcherTests {
    private static let builtIn = KeyboardDevice(name: "Apple Internal Keyboard", isBuiltIn: true)
    private static let nuphy = KeyboardDevice(
        name: "NuPhy Air75 V2-2",
        isBuiltIn: false,
        vendorID: 6_645,
        productID: 12_870
    )
    private static let otherExternal = KeyboardDevice(
        name: "Keychron Q1",
        isBuiltIn: false,
        vendorID: 13_364,
        productID: 272
    )

    @Test("Per-keyboard rules override Any Keyboard fallback while unconfigured keyboards still use fallback")
    func overrideFallbackPrecedence() {
        let bindings: [ShortcutBinding] = [
            ShortcutBinding(scope: .anyKeyboard, shortcut: .singleModifier(.rightOption)),
            ShortcutBinding(
                scope: .specific(Self.nuphy),
                shortcut: .keyCombo(keyCode: 0x31, modifiers: [.option], keyLabel: "Space")
            ),
        ]
        var matcher = ShortcutInputMatcher(bindings: bindings, keyboardIdentificationEnabled: true)

        // Pressing Right Option on NuPhy does NOT fire because NuPhy has its own override rule.
        let nuphyRightOption = matcher.process(
            RawKeyboardEvent(
                kind: .flagsChanged,
                keyCode: ModifierKeyKind.rightOption.keyCode,
                rawModifiers: [.option],
                timestamp: .milliseconds(10),
                keyboardID: Self.nuphy.id
            )
        )
        #expect(nuphyRightOption == .none)

        // Pressing Option + Space on NuPhy fires and swallows the Space key.
        let nuphyComboDown = matcher.process(
            RawKeyboardEvent(
                kind: .keyDown(isAutorepeat: false),
                keyCode: 0x31,
                rawModifiers: [.option],
                timestamp: .milliseconds(20),
                keyboardID: Self.nuphy.id
            )
        )
        #expect(
            nuphyComboDown
                == ShortcutMatchResult(
                    emittedEvent: .shortcutDown(at: .milliseconds(20), isSingleModifier: false),
                    shouldSwallow: true
                )
        )

        let nuphyComboUp = matcher.process(
            RawKeyboardEvent(
                kind: .keyUp,
                keyCode: 0x31,
                rawModifiers: [.option],
                timestamp: .milliseconds(80),
                keyboardID: Self.nuphy.id
            )
        )
        #expect(
            nuphyComboUp
                == ShortcutMatchResult(
                    emittedEvent: .shortcutUp(at: .milliseconds(80)),
                    shouldSwallow: true
                )
        )

        // Unconfigured keyboard (Built-in) falls back to Any Keyboard (Right Option).
        let builtInDown = matcher.process(
            RawKeyboardEvent(
                kind: .flagsChanged,
                keyCode: ModifierKeyKind.rightOption.keyCode,
                rawModifiers: [.option],
                timestamp: .milliseconds(200),
                keyboardID: Self.builtIn.id
            )
        )
        #expect(
            builtInDown
                == ShortcutMatchResult(
                    emittedEvent: .shortcutDown(at: .milliseconds(200), isSingleModifier: true),
                    shouldSwallow: false
                )
        )

        // Built-in does NOT trigger NuPhy's Option + Space rule.
        matcher.resetPressedState()
        let builtInCombo = matcher.process(
            RawKeyboardEvent(
                kind: .keyDown(isAutorepeat: false),
                keyCode: 0x31,
                rawModifiers: [.option],
                timestamp: .milliseconds(300),
                keyboardID: Self.builtIn.id
            )
        )
        #expect(builtInCombo == .none)
    }

    @Test("Multiple shortcuts on the same keyboard all work, including bare function keys and modifiers")
    func multipleShortcutsPerKeyboardIncludingBareFunctionKeys() {
        let bindings: [ShortcutBinding] = [
            ShortcutBinding(
                scope: .specific(Self.nuphy),
                shortcut: .keyCombo(keyCode: 0x4F, modifiers: [], keyLabel: "F18")
            ),
            ShortcutBinding(
                scope: .specific(Self.nuphy),
                shortcut: .singleModifier(.rightCommand)
            ),
            ShortcutBinding(
                scope: .specific(Self.nuphy),
                shortcut: .keyCombo(keyCode: 0x31, modifiers: [.option], keyLabel: "Space")
            ),
        ]
        var matcher = ShortcutInputMatcher(bindings: bindings, keyboardIdentificationEnabled: true)

        // Bare F18 arrives with macOS's implicit secondary Fn flag, which is normalized away.
        let f18Down = matcher.process(
            RawKeyboardEvent(
                kind: .keyDown(isAutorepeat: false),
                keyCode: 0x4F,
                rawModifiers: [.function],
                timestamp: .milliseconds(10),
                keyboardID: Self.nuphy.id
            )
        )
        #expect(
            f18Down
                == ShortcutMatchResult(
                    emittedEvent: .shortcutDown(at: .milliseconds(10), isSingleModifier: false),
                    shouldSwallow: true
                )
        )

        // Key repeat of F18 is swallowed without emitting a second down event.
        let f18Repeat = matcher.process(
            RawKeyboardEvent(
                kind: .keyDown(isAutorepeat: true),
                keyCode: 0x4F,
                rawModifiers: [.function],
                timestamp: .milliseconds(50),
                keyboardID: Self.nuphy.id
            )
        )
        #expect(f18Repeat == ShortcutMatchResult(emittedEvent: nil, shouldSwallow: true))

        // Modifier changes while holding bare F18 do not release it.
        let unrelatedMod = matcher.process(
            RawKeyboardEvent(
                kind: .flagsChanged,
                keyCode: ModifierKeyKind.leftShift.keyCode,
                rawModifiers: [.shift],
                timestamp: .milliseconds(60),
                keyboardID: Self.nuphy.id
            )
        )
        #expect(unrelatedMod == .none)

        let f18Up = matcher.process(
            RawKeyboardEvent(
                kind: .keyUp,
                keyCode: 0x4F,
                rawModifiers: [.function],
                timestamp: .milliseconds(100),
                keyboardID: Self.nuphy.id
            )
        )
        #expect(
            f18Up
                == ShortcutMatchResult(
                    emittedEvent: .shortcutUp(at: .milliseconds(100)),
                    shouldSwallow: true
                )
        )

        // Right Command on the same keyboard also triggers cleanly.
        let rightCmdDown = matcher.process(
            RawKeyboardEvent(
                kind: .flagsChanged,
                keyCode: ModifierKeyKind.rightCommand.keyCode,
                rawModifiers: [.command],
                timestamp: .milliseconds(200),
                keyboardID: Self.nuphy.id
            )
        )
        #expect(
            rightCmdDown
                == ShortcutMatchResult(
                    emittedEvent: .shortcutDown(at: .milliseconds(200), isSingleModifier: true),
                    shouldSwallow: false
                )
        )
    }

    @Test("Disabling keyboard identification pauses per-keyboard bindings while keeping Any Keyboard active")
    func disabledInputMonitoringPausesPerKeyboardRules() {
        let bindings: [ShortcutBinding] = [
            ShortcutBinding(scope: .anyKeyboard, shortcut: .singleModifier(.rightOption)),
            ShortcutBinding(
                scope: .specific(Self.nuphy),
                shortcut: .keyCombo(keyCode: 0x4F, modifiers: [], keyLabel: "F18")
            ),
        ]
        var matcher = ShortcutInputMatcher(bindings: bindings, keyboardIdentificationEnabled: false)

        // Per-keyboard binding does not fire when Input Monitoring is unavailable.
        let f18 = matcher.process(
            RawKeyboardEvent(
                kind: .keyDown(isAutorepeat: false),
                keyCode: 0x4F,
                rawModifiers: [.function],
                timestamp: .milliseconds(10),
                keyboardID: Self.nuphy.id
            )
        )
        #expect(f18 == .none)

        // Default Any Keyboard binding still fires.
        let rightOpt = matcher.process(
            RawKeyboardEvent(
                kind: .flagsChanged,
                keyCode: ModifierKeyKind.rightOption.keyCode,
                rawModifiers: [.option],
                timestamp: .milliseconds(20),
                keyboardID: nil
            )
        )
        #expect(
            rightOpt
                == ShortcutMatchResult(
                    emittedEvent: .shortcutDown(at: .milliseconds(20), isSingleModifier: true),
                    shouldSwallow: false
                )
        )
    }

    @Test("Removing all Any Keyboard bindings prevents unconfigured keyboards from triggering")
    func emptyDefaultDisablesUnconfiguredKeyboards() {
        let bindings: [ShortcutBinding] = [
            ShortcutBinding(scope: .specific(Self.builtIn), shortcut: .singleModifier(.function))
        ]
        var matcher = ShortcutInputMatcher(bindings: bindings, keyboardIdentificationEnabled: true)

        let unconfiguredFn = matcher.process(
            RawKeyboardEvent(
                kind: .flagsChanged,
                keyCode: ModifierKeyKind.function.keyCode,
                rawModifiers: [.function],
                timestamp: .milliseconds(10),
                keyboardID: Self.otherExternal.id
            )
        )
        #expect(unconfiguredFn == .none)

        let builtInFn = matcher.process(
            RawKeyboardEvent(
                kind: .flagsChanged,
                keyCode: ModifierKeyKind.function.keyCode,
                rawModifiers: [.function],
                timestamp: .milliseconds(20),
                keyboardID: Self.builtIn.id
            )
        )
        #expect(
            builtInFn
                == ShortcutMatchResult(
                    emittedEvent: .shortcutDown(at: .milliseconds(20), isSingleModifier: true),
                    shouldSwallow: false
                )
        )
    }

    @Test("Cross-keyboard hands-free stop and Escape cancel from any keyboard work cleanly")
    func crossKeyboardStopAndEscapeCancel() throws {
        let bindings: [ShortcutBinding] = [
            ShortcutBinding(scope: .specific(Self.builtIn), shortcut: .singleModifier(.function)),
            ShortcutBinding(
                scope: .specific(Self.nuphy),
                shortcut: .keyCombo(keyCode: 0x4F, modifiers: [], keyLabel: "F18")
            ),
        ]
        var matcher = ShortcutInputMatcher(bindings: bindings, keyboardIdentificationEnabled: true)
        var engine = ShortcutGestureEngine()

        // Short tap Fn on Built-in starts hands-free auto dictation.
        let startDown = matcher.process(
            RawKeyboardEvent(
                kind: .flagsChanged,
                keyCode: ModifierKeyKind.function.keyCode,
                rawModifiers: [.function],
                timestamp: .milliseconds(0),
                keyboardID: Self.builtIn.id
            )
        )
        let startDownEvent = try #require(startDown.emittedEvent)
        #expect(engine.handle(startDownEvent, mode: .auto, isUnderway: false, canStart: true) == .start)

        let startUp = matcher.process(
            RawKeyboardEvent(
                kind: .flagsChanged,
                keyCode: ModifierKeyKind.function.keyCode,
                rawModifiers: [],
                timestamp: .milliseconds(100),
                keyboardID: Self.builtIn.id
            )
        )
        let startUpEvent = try #require(startUp.emittedEvent)
        #expect(engine.handle(startUpEvent, mode: .auto, isUnderway: true, canStart: false) == .none)

        // Pressing F18 on NuPhy stops the active dictation session.
        let stopDown = matcher.process(
            RawKeyboardEvent(
                kind: .keyDown(isAutorepeat: false),
                keyCode: 0x4F,
                rawModifiers: [.function],
                timestamp: .milliseconds(1_500),
                keyboardID: Self.nuphy.id
            )
        )
        let stopDownEvent = try #require(stopDown.emittedEvent)
        #expect(engine.handle(stopDownEvent, mode: .auto, isUnderway: true, canStart: false) == .stop)

        // Escape on an unconfigured third keyboard still cancels.
        let escapeResult = matcher.process(
            RawKeyboardEvent(
                kind: .keyDown(isAutorepeat: false),
                keyCode: 0x35,
                rawModifiers: [],
                timestamp: .milliseconds(2_000),
                keyboardID: Self.otherExternal.id
            )
        )
        #expect(escapeResult == ShortcutMatchResult(emittedEvent: .escapePressed, shouldSwallow: false))
    }

    @Test("needsKeyboardID returns false for ordinary typing keys so normal input skips HID lookup")
    func needsKeyboardIDSkipsUnmatchedTypingKeys() {
        let bindings: [ShortcutBinding] = [
            ShortcutBinding(scope: .specific(Self.builtIn), shortcut: .singleModifier(.rightOption)),
            ShortcutBinding(
                scope: .specific(Self.nuphy),
                shortcut: .keyCombo(keyCode: 0x4F, modifiers: [], keyLabel: "F18")
            ),
        ]
        let matcher = ShortcutInputMatcher(bindings: bindings, keyboardIdentificationEnabled: true)

        #expect(
            matcher.needsKeyboardID(forKind: .keyDown(isAutorepeat: false), keyCode: 0x00, rawModifiers: []) == false)
        #expect(matcher.needsKeyboardID(forKind: .keyUp, keyCode: 0x4F, rawModifiers: []) == false)
        #expect(
            matcher.needsKeyboardID(
                forKind: .flagsChanged,
                keyCode: ModifierKeyKind.rightOption.keyCode,
                rawModifiers: [.option]
            ) == true
        )
        #expect(
            matcher.needsKeyboardID(
                forKind: .keyDown(isAutorepeat: false),
                keyCode: 0x4F,
                rawModifiers: [.function]
            ) == true
        )
    }

    @Test("HIDKeyCorrelator matches exact keys, remapped modifiers, autorepeat, and rejects stale transitions")
    func hidCorrelatorMatchingBehavior() {
        var correlator = HIDKeyCorrelator()

        // Exact keyCode and direction match within window.
        correlator.record(
            HIDKeyTransition(keyboardID: Self.nuphy.id, keyCode: 0x4F, isDown: true, timestampNs: 1_000_000_000)
        )
        let exact = correlator.resolveKeyboardID(
            forKeyCode: 0x4F,
            isDown: true,
            isAutorepeat: false,
            timestampNs: 1_003_000_000
        )
        #expect(exact == Self.nuphy.id)

        // Software autorepeat reuses the keyboard that pressed the key.
        let autorepeat = correlator.resolveKeyboardID(
            forKeyCode: 0x4F,
            isDown: true,
            isAutorepeat: true,
            timestampNs: 1_500_000_000
        )
        #expect(autorepeat == Self.nuphy.id)

        // Release falls back to the stored active keyboard even without a buffered HID release.
        let release = correlator.resolveKeyboardID(
            forKeyCode: 0x4F,
            isDown: false,
            isAutorepeat: false,
            timestampNs: 1_600_000_000
        )
        #expect(release == Self.nuphy.id)

        // Remapped modifier key (Caps Lock -> Control) matches within the tight direction-only window.
        correlator.record(
            HIDKeyTransition(keyboardID: Self.builtIn.id, keyCode: 0x39, isDown: true, timestampNs: 2_000_000_000)
        )
        let remapped = correlator.resolveKeyboardID(
            forKeyCode: ModifierKeyKind.leftControl.keyCode,
            isDown: true,
            isAutorepeat: false,
            timestampNs: 2_005_000_000
        )
        #expect(remapped == Self.builtIn.id)

        // Unmapped HID keyboard usage (keyCode == nil) still correlates by direction within the tight window.
        correlator.record(
            HIDKeyTransition(keyboardID: Self.nuphy.id, keyCode: nil, isDown: true, timestampNs: 2_500_000_000)
        )
        let unmapped = correlator.resolveKeyboardID(
            forKeyCode: ModifierKeyKind.rightControl.keyCode,
            isDown: true,
            isAutorepeat: false,
            timestampNs: 2_504_000_000
        )
        #expect(unmapped == Self.nuphy.id)

        // Stale transition outside the window does not misattribute a later synthetic/unknown event.
        correlator.record(
            HIDKeyTransition(keyboardID: Self.nuphy.id, keyCode: 0x3D, isDown: true, timestampNs: 3_000_000_000)
        )
        let stale = correlator.resolveKeyboardID(
            forKeyCode: 0x3D,
            isDown: true,
            isAutorepeat: false,
            timestampNs: 3_500_000_000
        )
        #expect(stale == nil)
    }

    @Test("Single modifier keeps release tracking across keypresses and recovers cleanly if release was missed")
    func singleModifierKeepsTrackingAndRecoversMissedRelease() {
        let bindings: [ShortcutBinding] = [
            ShortcutBinding(scope: .anyKeyboard, shortcut: .singleModifier(.rightOption))
        ]
        var matcher = ShortcutInputMatcher(bindings: bindings, keyboardIdentificationEnabled: false)

        // Press Right Option, press another key while Option is still held, then release Right Option.
        let down = matcher.process(
            RawKeyboardEvent(
                kind: .flagsChanged,
                keyCode: ModifierKeyKind.rightOption.keyCode,
                rawModifiers: [.option],
                timestamp: .milliseconds(0)
            )
        )
        #expect(down.emittedEvent == .shortcutDown(at: .milliseconds(0), isSingleModifier: true))

        let whileHeld = matcher.process(
            RawKeyboardEvent(
                kind: .keyDown(isAutorepeat: false),
                keyCode: 0x30,
                rawModifiers: [.option, .command],
                timestamp: .milliseconds(1_500)
            )
        )
        #expect(whileHeld.emittedEvent == .otherKeyPressed(at: .milliseconds(1_500)))

        let up = matcher.process(
            RawKeyboardEvent(
                kind: .flagsChanged,
                keyCode: ModifierKeyKind.rightOption.keyCode,
                rawModifiers: [],
                timestamp: .milliseconds(3_000)
            )
        )
        #expect(up.emittedEvent == .shortcutUp(at: .milliseconds(3_000)))

        // If Right Option release was missed, a later keyDown without Option emits modifierReleasedExternally, never otherKeyPressed.
        _ = matcher.process(
            RawKeyboardEvent(
                kind: .flagsChanged,
                keyCode: ModifierKeyKind.rightOption.keyCode,
                rawModifiers: [.option],
                timestamp: .milliseconds(4_000)
            )
        )
        let typingAfterMissedRelease = matcher.process(
            RawKeyboardEvent(
                kind: .keyDown(isAutorepeat: false),
                keyCode: 0x04,
                rawModifiers: [],
                timestamp: .milliseconds(5_000)
            )
        )
        #expect(typingAfterMissedRelease.emittedEvent == .modifierReleasedExternally)

        // Pressing a different modifier (e.g. Command for Cmd+Tab) after a missed release also emits modifierReleasedExternally, not shortcutUp.
        _ = matcher.process(
            RawKeyboardEvent(
                kind: .flagsChanged,
                keyCode: ModifierKeyKind.rightOption.keyCode,
                rawModifiers: [.option],
                timestamp: .milliseconds(6_000)
            )
        )
        let cmdAfterMissedRelease = matcher.process(
            RawKeyboardEvent(
                kind: .flagsChanged,
                keyCode: ModifierKeyKind.leftCommand.keyCode,
                rawModifiers: [.command],
                timestamp: .milliseconds(7_000)
            )
        )
        #expect(cmdAfterMissedRelease.emittedEvent == .modifierReleasedExternally)
    }
}
