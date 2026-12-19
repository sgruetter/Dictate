import AppKit
import DictateCore
import SwiftUI

struct MenuBarView: View {
    let coordinator: DictationCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(statusLine)
                .font(.caption)
                .foregroundStyle(.secondary)

            if coordinator.hasMissingPermissions {
                Button("Grant Missing Permissions...") {
                    coordinator.requestOpenSettings(tab: .permissions)
                }
            }

            if let availableVersion = coordinator.updateCapabilities.availableUpdateVersion {
                Button("Install Update (v\(availableVersion))…") {
                    coordinator.checkForUpdates()
                }
            }

            Divider()

            Button(primaryActionTitle) {
                coordinator.toggleDictationManually()
            }
            .disabled(!coordinator.session.phase.canStart && !coordinator.session.phase.isUnderway)

            if coordinator.session.phase.isUnderway {
                Button("Cancel Dictation (Esc)") {
                    coordinator.cancelDictation()
                }
            }

            if coordinator.canRetryLastFailure {
                Button("Retry Last Transcription") {
                    coordinator.retryLastFailedTranscription()
                }
            }

            Button("Copy Last Transcript") {
                coordinator.copyLastTranscript()
            }
            .disabled(coordinator.lastTranscript == nil)

            Menu(recentTranscriptsTitle) {
                if coordinator.recentTranscripts.isEmpty {
                    Text("No recent transcripts")
                } else {
                    ForEach(coordinator.recentTranscripts) { entry in
                        Button(entry.menuPreview()) {
                            coordinator.copyTranscript(entry)
                        }
                    }

                    Divider()

                    Button("Clear Recent Transcripts") {
                        coordinator.clearRecentTranscripts()
                    }
                }
            }

            Divider()

            Menu("Shortcut Mode (\(coordinator.settings.shortcutMode.displayName))") {
                ForEach(ShortcutTriggerMode.allCases, id: \.self) { mode in
                    Button {
                        coordinator.updateSettings { $0.shortcutMode = mode }
                    } label: {
                        if coordinator.settings.shortcutMode == mode {
                            Label(mode.displayName, systemImage: "checkmark")
                        } else {
                            Text(mode.displayName)
                        }
                    }
                }
            }

            Button(updateMenuTitle) {
                coordinator.checkForUpdates()
            }
            .disabled(!coordinator.updateCapabilities.canCheckForUpdates)

            Button("Settings...") {
                coordinator.requestOpenSettings()
            }
            .keyboardShortcut(",", modifiers: .command)

            Divider()

            Button("Quit Dictate") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
    }

    private var statusLine: String {
        switch coordinator.session.phase {
        case .idle:
            let modelStatus = coordinator.modelStatuses[coordinator.activeModel.id] ?? .notDownloaded
            if case .downloading(let progress) = modelStatus {
                let percent = Int((progress * 100).rounded())
                return "Downloading \(coordinator.activeModel.displayName) (\(percent)%)..."
            }
            if !coordinator.permissions.accessibilityGranted || coordinator.permissions.microphone != .granted {
                return "Permissions needed — click Start Dictation to allow"
            }
            if coordinator.needsInputMonitoringPermission {
                return "Input Monitoring needed for per-keyboard shortcuts"
            }
            if modelStatus.isReadyLocally {
                return "Ready — \(coordinator.activeModel.displayName)"
            }
            if let shortcutLabel = coordinator.settings.primaryShortcutDisplayString {
                return "Ready — press \(shortcutLabel) to download model"
            }
            return "Ready — click Start Dictation to download model"
        case .starting:
            return "Starting microphone..."
        case .listening:
            return "Listening..."
        case .stopping:
            return "Transcribing locally..."
        case .error(let message):
            return "Error: \(message)"
        }
    }

    private var recentTranscriptsTitle: String {
        let count = coordinator.recentTranscripts.count
        return count == 0 ? "Recent Transcripts" : "Recent Transcripts (\(count))"
    }

    private var primaryActionTitle: String {
        let baseTitle = coordinator.session.phase.isUnderway ? "Stop Dictation" : "Start Dictation"
        guard let shortcutLabel = coordinator.settings.primaryShortcutDisplayString else {
            return baseTitle
        }
        return "\(baseTitle) (\(shortcutLabel))"
    }

    private var updateMenuTitle: String {
        if let availableVersion = coordinator.updateCapabilities.availableUpdateVersion {
            return "Update Available (v\(availableVersion))…"
        }
        return "Check for Updates…"
    }
}
