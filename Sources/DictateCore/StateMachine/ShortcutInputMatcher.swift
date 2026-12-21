import Foundation

public enum RawKeyboardEventKind: Equatable, Sendable {
    case keyDown(isAutorepeat: Bool)
    case keyUp
    case flagsChanged
}

public struct RawKeyboardEvent: Equatable, Sendable {
    public let kind: RawKeyboardEventKind
    public let keyCode: UInt16
    public let rawModifiers: KeyModifiers
    public let timestamp: Duration
    public let keyboardID: String?

    public init(
        kind: RawKeyboardEventKind,
        keyCode: UInt16,
        rawModifiers: KeyModifiers,
        timestamp: Duration,
        keyboardID: String? = nil
    ) {
        self.kind = kind
        self.keyCode = keyCode
        self.rawModifiers = rawModifiers
        self.timestamp = timestamp
        self.keyboardID = keyboardID
    }
}

public struct ShortcutMatchResult: Equatable, Sendable {
    public let emittedEvent: ShortcutInputEvent?
    public let shouldSwallow: Bool

    public init(emittedEvent: ShortcutInputEvent?, shouldSwallow: Bool) {
        self.emittedEvent = emittedEvent
        self.shouldSwallow = shouldSwallow
    }

    public static let none = ShortcutMatchResult(emittedEvent: nil, shouldSwallow: false)
}

/// Evaluates raw keyboard events against configured per-keyboard and fallback (`Any Keyboard`) bindings.
public struct ShortcutInputMatcher: Sendable {
    private static let escapeKeyCode: UInt16 = 0x35

    private enum ActiveBinding: Equatable, Sendable {
        case singleModifier(ModifierKeyKind)
        case keyCombo(keyCode: UInt16, modifiers: KeyModifiers)
    }

    public private(set) var bindings: [ShortcutBinding]
    public private(set) var keyboardIdentificationEnabled: Bool
    private var activeBinding: ActiveBinding?

    public init(
        bindings: [ShortcutBinding] = DictationSettings.defaultShortcutBindings,
        keyboardIdentificationEnabled: Bool = false
    ) {
        self.bindings = bindings
        self.keyboardIdentificationEnabled = keyboardIdentificationEnabled
    }

    public mutating func update(bindings: [ShortcutBinding], keyboardIdentificationEnabled: Bool) {
        self.bindings = bindings
        self.keyboardIdentificationEnabled = keyboardIdentificationEnabled
        self.activeBinding = nil
    }

    public mutating func setKeyboardIdentificationEnabled(_ enabled: Bool) {
        guard keyboardIdentificationEnabled != enabled else {
            return
        }
        keyboardIdentificationEnabled = enabled
        activeBinding = nil
    }

    public mutating func resetPressedState() {
        activeBinding = nil
    }

    /// Returns the shortcuts that apply to `keyboardID` using override fallback semantics:
    /// if a keyboard has specific bindings (and identification is enabled), only those apply;
    /// otherwise `Any Keyboard` bindings apply.
    public func eligibleBindings(for keyboardID: String?) -> [ShortcutBinding] {
        guard keyboardIdentificationEnabled, let keyboardID else {
            return bindings.filter { !$0.scope.isSpecific }
        }
        let specific = bindings.filter { $0.scope.keyboardID == keyboardID }
        if !specific.isEmpty {
            return specific
        }
        return bindings.filter { !$0.scope.isSpecific }
    }

    /// Returns `true` only when resolving the physical keyboard could change the outcome of `process(_:)`.
    public func needsKeyboardID(
        forKind kind: RawKeyboardEventKind,
        keyCode: UInt16,
        rawModifiers: KeyModifiers
    ) -> Bool {
        guard keyboardIdentificationEnabled, activeBinding == nil, !bindings.isEmpty else {
            return false
        }
        let modifiers = ShortcutDescriptor.normalizedModifiers(rawModifiers, forKeyCode: keyCode)
        switch kind {
        case .flagsChanged:
            for binding in bindings {
                guard case .singleModifier(let modifierKind) = binding.shortcut else {
                    continue
                }
                if keyCode == modifierKind.keyCode, rawModifiers == modifierKind.modifierFlag {
                    return true
                }
            }
            return false

        case .keyDown:
            if keyCode == Self.escapeKeyCode, modifiers.isEmpty {
                return false
            }
            for binding in bindings {
                guard case .keyCombo(let targetKeyCode, let targetModifiers, _) = binding.shortcut else {
                    continue
                }
                if keyCode == targetKeyCode, modifiers == targetModifiers {
                    return true
                }
            }
            return false

        case .keyUp:
            return false
        }
    }

    public mutating func process(_ event: RawKeyboardEvent) -> ShortcutMatchResult {
        let modifiers = ShortcutDescriptor.normalizedModifiers(event.rawModifiers, forKeyCode: event.keyCode)

        if case .keyDown = event.kind, event.keyCode == Self.escapeKeyCode,
            modifiers.isEmpty || activeBinding != nil
        {
            activeBinding = nil
            return ShortcutMatchResult(emittedEvent: .escapePressed, shouldSwallow: false)
        }

        if let active = activeBinding {
            return processWhileActive(active, event: event, normalizedModifiers: modifiers)
        }

        let candidates = eligibleBindings(for: event.keyboardID)
        guard !candidates.isEmpty else {
            return .none
        }

        switch event.kind {
        case .flagsChanged:
            for binding in candidates {
                guard case .singleModifier(let modifierKind) = binding.shortcut else {
                    continue
                }
                if event.keyCode == modifierKind.keyCode, event.rawModifiers == modifierKind.modifierFlag {
                    activeBinding = .singleModifier(modifierKind)
                    return ShortcutMatchResult(
                        emittedEvent: .shortcutDown(at: event.timestamp, isSingleModifier: true),
                        shouldSwallow: false
                    )
                }
            }
            return .none

        case .keyDown(let isAutorepeat):
            for binding in candidates {
                guard case .keyCombo(let targetKeyCode, let targetModifiers, _) = binding.shortcut else {
                    continue
                }
                if event.keyCode == targetKeyCode, modifiers == targetModifiers {
                    if !isAutorepeat {
                        activeBinding = .keyCombo(keyCode: targetKeyCode, modifiers: targetModifiers)
                        return ShortcutMatchResult(
                            emittedEvent: .shortcutDown(at: event.timestamp, isSingleModifier: false),
                            shouldSwallow: true
                        )
                    }
                    return ShortcutMatchResult(emittedEvent: nil, shouldSwallow: true)
                }
            }
            return .none

        case .keyUp:
            return .none
        }
    }

    private mutating func processWhileActive(
        _ active: ActiveBinding,
        event: RawKeyboardEvent,
        normalizedModifiers: KeyModifiers
    ) -> ShortcutMatchResult {
        switch active {
        case .singleModifier(let modifierKind):
            switch event.kind {
            case .flagsChanged:
                let isFlagDown = event.rawModifiers.contains(modifierKind.modifierFlag)
                if !isFlagDown {
                    activeBinding = nil
                    if event.keyCode == modifierKind.keyCode {
                        return ShortcutMatchResult(
                            emittedEvent: .shortcutUp(at: event.timestamp),
                            shouldSwallow: false
                        )
                    }
                    return ShortcutMatchResult(
                        emittedEvent: .modifierReleasedExternally,
                        shouldSwallow: false
                    )
                }
                if event.keyCode == modifierKind.keyCode {
                    return .none
                }
                return ShortcutMatchResult(
                    emittedEvent: .otherKeyPressed(at: event.timestamp),
                    shouldSwallow: false
                )

            case .keyDown:
                if !event.rawModifiers.contains(modifierKind.modifierFlag) {
                    activeBinding = nil
                    return ShortcutMatchResult(
                        emittedEvent: .modifierReleasedExternally,
                        shouldSwallow: false
                    )
                }
                return ShortcutMatchResult(
                    emittedEvent: .otherKeyPressed(at: event.timestamp),
                    shouldSwallow: false
                )

            case .keyUp:
                return .none
            }

        case .keyCombo(let targetKeyCode, let targetModifiers):
            switch event.kind {
            case .keyDown:
                if event.keyCode == targetKeyCode, normalizedModifiers == targetModifiers {
                    return ShortcutMatchResult(emittedEvent: nil, shouldSwallow: true)
                }
                return .none

            case .keyUp:
                if event.keyCode == targetKeyCode {
                    activeBinding = nil
                    return ShortcutMatchResult(
                        emittedEvent: .shortcutUp(at: event.timestamp),
                        shouldSwallow: true
                    )
                }
                return .none

            case .flagsChanged:
                if !normalizedModifiers.isSuperset(of: targetModifiers) {
                    activeBinding = nil
                    return ShortcutMatchResult(
                        emittedEvent: .shortcutUp(at: event.timestamp),
                        shouldSwallow: false
                    )
                }
                return .none
            }
        }
    }
}

public struct HIDKeyTransition: Equatable, Sendable {
    public let keyboardID: String
    public let keyCode: UInt16?
    public let isDown: Bool
    public let timestampNs: UInt64

    public init(
        keyboardID: String,
        keyCode: UInt16?,
        isDown: Bool,
        timestampNs: UInt64
    ) {
        self.keyboardID = keyboardID
        self.keyCode = keyCode
        self.isDown = isDown
        self.timestampNs = timestampNs
    }
}

/// Correlates raw HID device transitions with Quartz keyboard events using uptime timestamps.
public struct HIDKeyCorrelator: Sendable {
    public static let maxBufferedTransitions = 64
    public static let exactMatchWindowNs: UInt64 = 120_000_000
    public static let remappedMatchWindowNs: UInt64 = 50_000_000

    private var recentTransitions: [HIDKeyTransition] = []
    private var activeKeyboardsByKeyCode: [UInt16: String] = [:]

    public init() {}

    public mutating func reset() {
        recentTransitions.removeAll()
        activeKeyboardsByKeyCode.removeAll()
    }

    public mutating func record(_ transition: HIDKeyTransition) {
        recentTransitions.append(transition)
        if recentTransitions.count > Self.maxBufferedTransitions {
            recentTransitions.removeFirst(recentTransitions.count - Self.maxBufferedTransitions)
        }
    }

    public mutating func resolveKeyboardID(
        forKeyCode keyCode: UInt16,
        isDown: Bool,
        isAutorepeat: Bool,
        timestampNs: UInt64
    ) -> String? {
        if isAutorepeat {
            return activeKeyboardsByKeyCode[keyCode]
        }

        // Prefer an exact keyCode and press-direction match first.
        if let matchIndex = latestTransitionIndex(
            matching: { transition in
                transition.keyCode == keyCode
                    && transition.isDown == isDown
                    && Self.absDiff(transition.timestampNs, timestampNs) <= Self.exactMatchWindowNs
            }
        ) {
            let keyboardID = recentTransitions.remove(at: matchIndex).keyboardID
            updateActiveKey(keyCode, isDown: isDown, keyboardID: keyboardID)
            return keyboardID
        }

        // Fall back to a tight direction-only match for macOS-remapped modifier keys.
        if let matchIndex = latestTransitionIndex(
            matching: { transition in
                transition.isDown == isDown
                    && Self.absDiff(transition.timestampNs, timestampNs) <= Self.remappedMatchWindowNs
            }
        ) {
            let keyboardID = recentTransitions.remove(at: matchIndex).keyboardID
            updateActiveKey(keyCode, isDown: isDown, keyboardID: keyboardID)
            return keyboardID
        }

        if !isDown {
            return activeKeyboardsByKeyCode.removeValue(forKey: keyCode)
        }

        return nil
    }

    private func latestTransitionIndex(matching predicate: (HIDKeyTransition) -> Bool) -> Int? {
        for index in recentTransitions.indices.reversed() where predicate(recentTransitions[index]) {
            return index
        }
        return nil
    }

    private mutating func updateActiveKey(_ keyCode: UInt16, isDown: Bool, keyboardID: String) {
        if isDown {
            activeKeyboardsByKeyCode[keyCode] = keyboardID
        } else {
            activeKeyboardsByKeyCode.removeValue(forKey: keyCode)
        }
    }

    private static func absDiff(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
        lhs >= rhs ? lhs - rhs : rhs - lhs
    }
}
