import AppKit
import Carbon.HIToolbox
import DictateCore
import SwiftUI

enum ShortcutPreset {
    static let all: [(title: String, shortcut: ShortcutDescriptor)] = [
        ("Right Option", .singleModifier(.rightOption)),
        ("Left Option", .singleModifier(.leftOption)),
        ("Right Command", .singleModifier(.rightCommand)),
        ("Fn / Globe", .singleModifier(.function)),
        ("⌥ Space", .keyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option], keyLabel: "Space")),
        ("F18", .keyCombo(keyCode: UInt16(kVK_F18), modifiers: [], keyLabel: "F18")),
    ]

    static func nextAvailable(forScopeKey scopeKey: String, existing: [ShortcutBinding]) -> ShortcutDescriptor? {
        let used = Set(existing.filter { $0.scope.matchKey == scopeKey }.map(\.shortcut))
        for candidate in all where !used.contains(candidate.shortcut) {
            return candidate.shortcut
        }
        for keyCode in [
            UInt16(kVK_F13), UInt16(kVK_F14), UInt16(kVK_F15), UInt16(kVK_F16), UInt16(kVK_F17), UInt16(kVK_F19),
            UInt16(kVK_F20),
        ] {
            let label = ShortcutDescriptor.functionKeyLabel(for: keyCode) ?? "Key \(keyCode)"
            let descriptor = ShortcutDescriptor.keyCombo(keyCode: keyCode, modifiers: [], keyLabel: label)
            if !used.contains(descriptor) {
                return descriptor
            }
        }
        return nil
    }
}

struct ShortcutCaptureParser {
    private var pendingModifier: ModifierKeyKind?

    mutating func reset() {
        pendingModifier = nil
    }

    enum Outcome {
        case ignored
        case cancelled
        case captured(ShortcutDescriptor)
    }

    mutating func handle(_ event: NSEvent) -> Outcome {
        let keyCode = event.keyCode
        let rawModifiers = Self.keyModifiers(from: event.modifierFlags)
        let modifiers = ShortcutDescriptor.normalizedModifiers(rawModifiers, forKeyCode: keyCode)

        if event.type == .keyDown {
            pendingModifier = nil
            if keyCode == UInt16(kVK_Escape), modifiers.isEmpty {
                return .cancelled
            }
            if modifiers.isEmpty, !ShortcutDescriptor.isStandaloneAllowed(keyCode: keyCode) {
                return .ignored
            }
            let label = Self.keyLabel(for: event)
            return .captured(.keyCombo(keyCode: keyCode, modifiers: modifiers, keyLabel: label))
        }

        if event.type == .flagsChanged {
            guard let modifierKind = ModifierKeyKind.from(keyCode: keyCode) else {
                pendingModifier = nil
                return .ignored
            }
            if rawModifiers == modifierKind.modifierFlag {
                pendingModifier = modifierKind
            } else if rawModifiers.isEmpty, pendingModifier == modifierKind {
                pendingModifier = nil
                return .captured(.singleModifier(modifierKind))
            } else {
                pendingModifier = nil
            }
        }

        return .ignored
    }

    private static func keyModifiers(from flags: NSEvent.ModifierFlags) -> KeyModifiers {
        var result: KeyModifiers = []
        if flags.contains(.control) {
            result.insert(.control)
        }
        if flags.contains(.option) {
            result.insert(.option)
        }
        if flags.contains(.shift) {
            result.insert(.shift)
        }
        if flags.contains(.command) {
            result.insert(.command)
        }
        if flags.contains(.function) {
            result.insert(.function)
        }
        return result
    }

    private static func keyLabel(for event: NSEvent) -> String {
        if let functionLabel = ShortcutDescriptor.functionKeyLabel(for: event.keyCode) {
            return functionLabel
        }
        switch Int(event.keyCode) {
        case kVK_Space:
            return "Space"
        case kVK_Return:
            return "Return"
        case kVK_Tab:
            return "Tab"
        case kVK_Delete:
            return "Delete"
        case kVK_ForwardDelete:
            return "⌦"
        case kVK_Home:
            return "Home"
        case kVK_End:
            return "End"
        case kVK_PageUp:
            return "PgUp"
        case kVK_PageDown:
            return "PgDn"
        case kVK_Help:
            return "Help"
        case kVK_UpArrow:
            return "↑"
        case kVK_DownArrow:
            return "↓"
        case kVK_LeftArrow:
            return "←"
        case kVK_RightArrow:
            return "→"
        default:
            if let chars = event.charactersIgnoringModifiers?.trimmingCharacters(in: .whitespacesAndNewlines),
                !chars.isEmpty
            {
                return chars.uppercased()
            }
            return "Key \(event.keyCode)"
        }
    }
}

struct ShortcutBindingRowView: View {
    let shortcut: ShortcutDescriptor
    let isCapturing: Bool
    let onToggleCapture: () -> Void
    let onSelectPreset: (ShortcutDescriptor) -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onToggleCapture) {
                Text(isCapturing ? "Press shortcut (Esc to cancel)…" : shortcut.displayString)
                    .font(.system(.callout, design: .rounded).weight(.medium))
                    .foregroundStyle(isCapturing ? Color.accentColor : Color.primary)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isCapturing ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(
                                isCapturing ? Color.accentColor : Color.primary.opacity(0.14),
                                lineWidth: isCapturing ? 1.5 : 0.75
                            )
                    )
            }
            .buttonStyle(.plain)
            .animation(.easeOut(duration: 0.14), value: isCapturing)
            .help(isCapturing ? "Press Esc or click to cancel" : "Click to record a new shortcut")

            Menu {
                ForEach(ShortcutPreset.all, id: \.title) { preset in
                    Button(preset.title) {
                        onSelectPreset(preset.shortcut)
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Choose a preset shortcut")

            Button(role: .destructive, action: onRemove) {
                Image(systemName: "minus.circle.fill")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Remove shortcut")
        }
    }
}
