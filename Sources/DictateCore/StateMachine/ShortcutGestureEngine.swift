import Foundation

public enum ShortcutInputEvent: Equatable, Sendable {
    case shortcutDown(at: Duration, isSingleModifier: Bool)
    case shortcutUp(at: Duration)
    case otherKeyPressed(at: Duration)
    case modifierReleasedExternally
    case escapePressed
}

public enum ShortcutAction: Equatable, Sendable {
    case none
    case start
    case stop
    case cancel
}

/// Resolves `auto`, `hold`, and `toggle` shortcut gestures, including single-modifier chord cancellation.
public struct ShortcutGestureEngine: Sendable {
    public static let autoHoldThreshold: Duration = .milliseconds(300)
    /// Cancels a single-modifier trigger only when another key is chorded immediately (for example,
    /// `Option + 8` or `Option + e`); once dictation is established, only Escape cancels.
    public static let singleModifierChordCancelWindow: Duration = .milliseconds(300)

    private struct ActivePress: Sendable {
        let pressedAt: Duration
        let isSingleModifier: Bool
        let startedDictation: Bool
        var chordedWithOtherKey: Bool
    }

    private var activePress: ActivePress?

    public init() {}

    public mutating func reset() {
        activePress = nil
    }

    /// Call when a dictation session ends externally (for example, silence auto-stop or error)
    /// so key repeat or key release from the same press does not restart dictation.
    public mutating func noteSessionEndedExternally() {
        guard var press = activePress else {
            return
        }
        press.chordedWithOtherKey = true
        activePress = press
    }

    public mutating func handle(
        _ event: ShortcutInputEvent,
        mode: ShortcutTriggerMode,
        isUnderway: Bool,
        canStart: Bool,
        canCancel: Bool? = nil
    ) -> ShortcutAction {
        switch event {
        case .escapePressed:
            activePress = nil
            return (canCancel ?? isUnderway) ? .cancel : .none

        case .modifierReleasedExternally:
            activePress = nil
            return .none

        case .otherKeyPressed(let timestamp):
            guard var press = activePress, press.isSingleModifier else {
                return .none
            }
            let elapsed = timestamp - press.pressedAt
            guard elapsed < Self.singleModifierChordCancelWindow else {
                return .none
            }
            let shouldCancel = press.startedDictation && !press.chordedWithOtherKey && isUnderway
            press.chordedWithOtherKey = true
            activePress = press
            return shouldCancel ? .cancel : .none

        case .shortcutDown(let timestamp, let isSingleModifier):
            // Ignore key repeats while the shortcut is already held.
            guard activePress == nil else {
                return .none
            }

            switch mode {
            case .toggle:
                if isUnderway {
                    activePress = ActivePress(
                        pressedAt: timestamp,
                        isSingleModifier: isSingleModifier,
                        startedDictation: false,
                        chordedWithOtherKey: false
                    )
                    return .stop
                }
                guard canStart else {
                    return .none
                }
                activePress = ActivePress(
                    pressedAt: timestamp,
                    isSingleModifier: isSingleModifier,
                    startedDictation: true,
                    chordedWithOtherKey: false
                )
                return .start

            case .hold:
                guard canStart else {
                    return .none
                }
                activePress = ActivePress(
                    pressedAt: timestamp,
                    isSingleModifier: isSingleModifier,
                    startedDictation: true,
                    chordedWithOtherKey: false
                )
                return .start

            case .auto:
                if isUnderway {
                    // A prior short tap started hands-free dictation; the next press stops it.
                    activePress = ActivePress(
                        pressedAt: timestamp,
                        isSingleModifier: isSingleModifier,
                        startedDictation: false,
                        chordedWithOtherKey: false
                    )
                    return .stop
                }
                guard canStart else {
                    return .none
                }
                activePress = ActivePress(
                    pressedAt: timestamp,
                    isSingleModifier: isSingleModifier,
                    startedDictation: true,
                    chordedWithOtherKey: false
                )
                return .start
            }

        case .shortcutUp(let timestamp):
            guard let press = activePress else {
                return .none
            }
            activePress = nil

            guard press.startedDictation, !press.chordedWithOtherKey, isUnderway else {
                return .none
            }

            switch mode {
            case .toggle:
                return .none
            case .hold:
                return .stop
            case .auto:
                let heldDuration = timestamp - press.pressedAt
                return heldDuration >= Self.autoHoldThreshold ? .stop : .none
            }
        }
    }
}
