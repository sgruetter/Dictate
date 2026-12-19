import Foundation

public enum ShortcutTriggerMode: String, CaseIterable, Codable, Hashable, Sendable {
    case auto
    case hold
    case toggle

    public var displayName: String {
        switch self {
        case .auto:
            return "Auto"
        case .hold:
            return "Hold"
        case .toggle:
            return "Toggle"
        }
    }

    public var summary: String {
        switch self {
        case .auto:
            return "Tap to start and stop, or hold while speaking."
        case .hold:
            return "Hold the shortcut while speaking and release to paste."
        case .toggle:
            return "Press once to start and press again to stop."
        }
    }
}

public enum ModifierKeyKind: String, CaseIterable, Codable, Hashable, Sendable {
    case rightOption
    case leftOption
    case rightCommand
    case leftCommand
    case rightControl
    case leftControl
    case rightShift
    case leftShift
    case function

    // Carbon virtual key codes from HIToolbox/Events.h.
    public var keyCode: UInt16 {
        switch self {
        case .rightOption:
            return 0x3D
        case .leftOption:
            return 0x3A
        case .rightCommand:
            return 0x36
        case .leftCommand:
            return 0x37
        case .rightControl:
            return 0x3E
        case .leftControl:
            return 0x3B
        case .rightShift:
            return 0x3C
        case .leftShift:
            return 0x38
        case .function:
            return 0x3F
        }
    }

    public var modifierFlag: KeyModifiers {
        switch self {
        case .rightOption, .leftOption:
            return .option
        case .rightCommand, .leftCommand:
            return .command
        case .rightControl, .leftControl:
            return .control
        case .rightShift, .leftShift:
            return .shift
        case .function:
            return .function
        }
    }

    public var displayName: String {
        switch self {
        case .rightOption:
            return "Right Option"
        case .leftOption:
            return "Left Option"
        case .rightCommand:
            return "Right Command"
        case .leftCommand:
            return "Left Command"
        case .rightControl:
            return "Right Control"
        case .leftControl:
            return "Left Control"
        case .rightShift:
            return "Right Shift"
        case .leftShift:
            return "Left Shift"
        case .function:
            return "Fn / Globe"
        }
    }

    public static func from(keyCode: UInt16) -> ModifierKeyKind? {
        allCases.first { $0.keyCode == keyCode }
    }
}

public struct KeyModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let control = KeyModifiers(rawValue: 1 << 0)
    public static let option = KeyModifiers(rawValue: 1 << 1)
    public static let shift = KeyModifiers(rawValue: 1 << 2)
    public static let command = KeyModifiers(rawValue: 1 << 3)
    public static let function = KeyModifiers(rawValue: 1 << 4)

    public var displaySymbols: String {
        var result = ""
        if contains(.function) {
            result += "Fn "
        }
        if contains(.control) {
            result += "⌃"
        }
        if contains(.option) {
            result += "⌥"
        }
        if contains(.shift) {
            result += "⇧"
        }
        if contains(.command) {
            result += "⌘"
        }
        return result
    }
}

public enum ShortcutDescriptor: Codable, Hashable, Sendable {
    case singleModifier(ModifierKeyKind)
    case keyCombo(keyCode: UInt16, modifiers: KeyModifiers, keyLabel: String)

    // Carbon virtual key codes from HIToolbox/Events.h for F1-F20.
    private static let functionKeyLabels: [UInt16: String] = [
        0x7A: "F1",
        0x78: "F2",
        0x63: "F3",
        0x76: "F4",
        0x60: "F5",
        0x61: "F6",
        0x62: "F7",
        0x64: "F8",
        0x65: "F9",
        0x6D: "F10",
        0x67: "F11",
        0x6F: "F12",
        0x69: "F13",
        0x6B: "F14",
        0x71: "F15",
        0x6A: "F16",
        0x40: "F17",
        0x4F: "F18",
        0x50: "F19",
        0x5A: "F20",
    ]

    // macOS implicitly sets the secondary Fn modifier flag on navigation and function keys.
    private static let implicitFunctionKeyCodes: Set<UInt16> = Set(functionKeyLabels.keys).union([
        0x72,  // Help
        0x73,  // Home
        0x74,  // Page Up
        0x75,  // Forward Delete
        0x77,  // End
        0x79,  // Page Down
        0x7B,  // Left Arrow
        0x7C,  // Right Arrow
        0x7D,  // Down Arrow
        0x7E,  // Up Arrow
    ])

    public static func functionKeyLabel(for keyCode: UInt16) -> String? {
        functionKeyLabels[keyCode]
    }

    public static func isStandaloneAllowed(keyCode: UInt16) -> Bool {
        functionKeyLabels[keyCode] != nil
    }

    public static func normalizedModifiers(_ modifiers: KeyModifiers, forKeyCode keyCode: UInt16) -> KeyModifiers {
        guard implicitFunctionKeyCodes.contains(keyCode) else {
            return modifiers
        }
        var adjusted = modifiers
        adjusted.remove(.function)
        return adjusted
    }

    public static let defaultShortcut: ShortcutDescriptor = .singleModifier(.rightOption)

    public var isSingleModifier: Bool {
        if case .singleModifier = self {
            return true
        }
        return false
    }

    public var displayString: String {
        switch self {
        case .singleModifier(let modifier):
            return modifier.displayName
        case .keyCombo(_, let modifiers, let keyLabel):
            return "\(modifiers.displaySymbols)\(keyLabel)"
        }
    }
}
