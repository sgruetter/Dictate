import AppKit
import Carbon.HIToolbox
import DictateCore
import SwiftUI

struct ShortcutRecorderView: View {
    let coordinator: DictationCoordinator
    @State private var isCapturing = false
    @State private var pendingModifier: ModifierKeyKind?
    @State private var eventMonitor: Any?
    @State private var suspendSyncTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(isCapturing ? "Press shortcut or tap a modifier..." : coordinator.settings.shortcut.displayString)
                    .font(.system(.body, design: .rounded).weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isCapturing ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.12))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(isCapturing ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: 1)
                    )

                Button(isCapturing ? "Cancel" : "Record") {
                    if isCapturing {
                        stopCapturing()
                    } else {
                        startCapturing()
                    }
                }
            }

            HStack(spacing: 6) {
                Text("Presets:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                presetButton("Right Option", shortcut: .singleModifier(.rightOption))
                presetButton("Fn / Globe", shortcut: .singleModifier(.function))
                presetButton(
                    "⌥ Space",
                    shortcut: .keyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option], keyLabel: "Space")
                )
            }
        }
        .onDisappear {
            stopCapturing()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            stopCapturing()
        }
    }

    private func presetButton(_ title: String, shortcut: ShortcutDescriptor) -> some View {
        Button(title) {
            stopCapturing()
            coordinator.updateSettings { $0.shortcut = shortcut }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func startCapturing() {
        stopCapturing()
        isCapturing = true
        pendingModifier = nil
        syncRecordingState(true)

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            handleCapturedEvent(event)
            return nil
        }
    }

    private func stopCapturing() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        pendingModifier = nil
        if isCapturing {
            isCapturing = false
            syncRecordingState(false)
        }
    }

    private func syncRecordingState(_ recording: Bool) {
        let previous = suspendSyncTask
        suspendSyncTask = Task { @MainActor in
            await previous?.value
            await coordinator.setShortcutRecording(recording)
        }
    }

    private func handleCapturedEvent(_ event: NSEvent) {
        let keyCode = event.keyCode
        let rawModifiers = Self.keyModifiers(from: event.modifierFlags)
        let modifiers = ShortcutDescriptor.normalizedModifiers(rawModifiers, forKeyCode: keyCode)

        if event.type == .keyDown {
            pendingModifier = nil
            if keyCode == UInt16(kVK_Escape), modifiers.isEmpty {
                stopCapturing()
                return
            }
            guard !modifiers.isEmpty else {
                return
            }
            let label = Self.keyLabel(for: event)
            let shortcut = ShortcutDescriptor.keyCombo(keyCode: keyCode, modifiers: modifiers, keyLabel: label)
            coordinator.updateSettings { $0.shortcut = shortcut }
            stopCapturing()
            return
        }

        if event.type == .flagsChanged {
            guard let modifierKind = ModifierKeyKind.from(keyCode: keyCode) else {
                pendingModifier = nil
                return
            }
            if rawModifiers == modifierKind.modifierFlag {
                pendingModifier = modifierKind
            } else if rawModifiers.isEmpty, pendingModifier == modifierKind {
                coordinator.updateSettings { $0.shortcut = .singleModifier(modifierKind) }
                stopCapturing()
            } else {
                pendingModifier = nil
            }
        }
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
        switch Int(event.keyCode) {
        case kVK_Space:
            return "Space"
        case kVK_Return:
            return "Return"
        case kVK_Tab:
            return "Tab"
        case kVK_Delete:
            return "Delete"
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
