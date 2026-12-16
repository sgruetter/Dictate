import DictateCore
import SwiftUI

struct SettingsView: View {
    let coordinator: DictationCoordinator

    var body: some View {
        TabView {
            GeneralSettingsTab(coordinator: coordinator)
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }

            ModelsSettingsView(coordinator: coordinator)
                .tabItem {
                    Label("Models", systemImage: "waveform")
                }

            VocabularySettingsView(coordinator: coordinator)
                .tabItem {
                    Label("Vocabulary", systemImage: "text.book.closed")
                }

            PermissionsSettingsTab(coordinator: coordinator)
                .tabItem {
                    Label("Permissions", systemImage: "lock.shield")
                }
        }
        .frame(width: 620, height: 500)
    }
}

private struct GeneralSettingsTab: View {
    let coordinator: DictationCoordinator

    var body: some View {
        Form {
            Section("Shortcut") {
                LabeledContent("Global shortcut") {
                    ShortcutRecorderView(coordinator: coordinator)
                }

                Picker(
                    "Shortcut mode",
                    selection: Binding(
                        get: { coordinator.settings.shortcutMode },
                        set: { mode in
                            coordinator.updateSettings { $0.shortcutMode = mode }
                        }
                    )
                ) {
                    ForEach(ShortcutTriggerMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Text(coordinator.settings.shortcutMode.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Audio & Memory") {
                HStack {
                    Picker(
                        "Microphone",
                        selection: Binding(
                            get: { coordinator.settings.selectedMicrophoneUID ?? "" },
                            set: { uid in
                                coordinator.updateSettings { $0.selectedMicrophoneUID = uid.isEmpty ? nil : uid }
                            }
                        )
                    ) {
                        Text("System Default").tag("")
                        ForEach(coordinator.availableMicrophones) { mic in
                            Text(mic.isDefault ? "\(mic.name) (Default)" : mic.name).tag(mic.uid)
                        }
                        if let savedUID = coordinator.settings.selectedMicrophoneUID,
                            !savedUID.isEmpty,
                            !coordinator.availableMicrophones.contains(where: { $0.uid == savedUID })
                        {
                            Text("Unavailable Microphone").tag(savedUID)
                        }
                    }

                    Button {
                        Task {
                            await coordinator.refreshEnvironment()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("Refresh microphones")
                }

                Picker(
                    "Stop after silence",
                    selection: Binding(
                        get: { coordinator.settings.silenceAutoStop },
                        set: { option in
                            coordinator.updateSettings { $0.silenceAutoStop = option }
                        }
                    )
                ) {
                    ForEach(SilenceAutoStopOption.allCases, id: \.self) { option in
                        Text(option.displayName).tag(option)
                    }
                }

                Picker(
                    "Unload idle model",
                    selection: Binding(
                        get: { coordinator.settings.modelUnloadDelay },
                        set: { option in
                            coordinator.updateSettings { $0.modelUnloadDelay = option }
                        }
                    )
                ) {
                    ForEach(ModelUnloadOption.allCases, id: \.self) { option in
                        Text(option.displayName).tag(option)
                    }
                }

                Toggle(
                    "Play start and stop sound effects",
                    isOn: Binding(
                        get: { coordinator.settings.playSounds },
                        set: { enabled in
                            coordinator.updateSettings { $0.playSounds = enabled }
                        }
                    )
                )
            }

            Section("Startup & Privacy") {
                Toggle(
                    "Launch Dictate at login",
                    isOn: Binding(
                        get: { coordinator.settings.launchAtLogin },
                        set: { enabled in
                            coordinator.updateSettings { $0.launchAtLogin = enabled }
                        }
                    )
                )

                Toggle(
                    "Save recent transcripts across restarts",
                    isOn: Binding(
                        get: { coordinator.settings.persistRecentTranscripts },
                        set: { enabled in
                            coordinator.updateSettings { $0.persistRecentTranscripts = enabled }
                        }
                    )
                )
                Text(
                    "Off by default. Stores up to 10 recent transcripts locally with owner-only file permissions. Turning this off deletes the saved file."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task {
            await coordinator.refreshEnvironment()
        }
    }
}

private struct PermissionsSettingsTab: View {
    let coordinator: DictationCoordinator

    var body: some View {
        Form {
            Section("Required Permissions") {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Microphone")
                            .font(.headline)
                        Text("Captures speech locally for on-device transcription. Audio never leaves this Mac.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    permissionBadge(isGranted: coordinator.permissions.microphone == .granted)
                    if coordinator.permissions.microphone != .granted {
                        Button("Allow") {
                            Task {
                                if coordinator.permissions.microphone == .notDetermined {
                                    await coordinator.requestMicrophonePermission()
                                } else {
                                    await coordinator.openMicrophoneSettings()
                                }
                            }
                        }
                        .controlSize(.small)
                    }
                }

                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Accessibility")
                            .font(.headline)
                        Text("Required for the global shortcut and pasting transcribed text at your cursor.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    permissionBadge(isGranted: coordinator.permissions.accessibilityGranted)
                    if !coordinator.permissions.accessibilityGranted {
                        Button("Grant") {
                            Task {
                                await coordinator.requestAccessibilityPermission()
                                await coordinator.openAccessibilitySettings()
                            }
                        }
                        .controlSize(.small)
                    }
                }
            }

            Section {
                Button("Refresh Permission Status") {
                    Task {
                        await coordinator.refreshEnvironment()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task {
            await coordinator.refreshEnvironment()
        }
    }

    private func permissionBadge(isGranted: Bool) -> some View {
        Label(
            isGranted ? "Granted" : "Not Granted",
            systemImage: isGranted ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
        )
        .font(.caption.weight(.medium))
        .foregroundStyle(isGranted ? .green : .orange)
    }
}
