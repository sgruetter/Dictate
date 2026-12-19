import AppKit
import DictateCore
import SwiftUI

private enum MenuStatusTone {
    case ready
    case active
    case working
    case warning
    case error
    case inactive

    var color: NSColor {
        switch self {
        case .ready:
            return .systemGreen
        case .active:
            return .systemRed
        case .working:
            return .systemBlue
        case .warning:
            return .systemOrange
        case .error:
            return .systemRed
        case .inactive:
            return .secondaryLabelColor
        }
    }
}

@MainActor
private enum MenuStatusDotCache {
    private static var images: [MenuStatusTone: NSImage] = [:]

    static func image(for tone: MenuStatusTone) -> NSImage {
        if let cached = images[tone] {
            return cached
        }
        let color = tone.color
        let dotImage = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            let diameter: CGFloat = 8
            let dotRect = NSRect(
                x: (rect.width - diameter) / 2,
                y: (rect.height - diameter) / 2,
                width: diameter,
                height: diameter
            )
            color.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            return true
        }
        dotImage.isTemplate = false
        images[tone] = dotImage
        return dotImage
    }
}

struct MenuBarView: View {
    let coordinator: DictationCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(statusLine)
            } icon: {
                Image(nsImage: MenuStatusDotCache.image(for: statusTone))
            }

            if coordinator.hasMissingPermissions {
                Button("Grant Missing Permissions...") {
                    coordinator.requestOpenSettings(tab: .permissions)
                }
            }

            if coordinator.updateCapabilities.availableUpdateVersion != nil {
                Button("Install Update") {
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

            Menu(transcriptsTitle) {
                if coordinator.recentTranscripts.isEmpty {
                    Text("No transcripts")
                } else {
                    ForEach(coordinator.recentTranscripts) { entry in
                        Button(entry.menuPreview()) {
                            coordinator.copyTranscript(entry)
                        }
                    }

                    Divider()

                    Button("Clear Transcripts") {
                        coordinator.clearRecentTranscripts()
                    }
                }
            }

            Divider()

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

    private var statusTone: MenuStatusTone {
        switch coordinator.session.phase {
        case .idle:
            let modelStatus = coordinator.modelStatuses[coordinator.activeModel.id] ?? .notDownloaded
            if modelStatus.isDownloading || modelStatus.isPreparing {
                return .working
            }
            if coordinator.hasMissingPermissions {
                return .warning
            }
            return modelStatus.isReadyLocally ? .ready : .inactive
        case .starting, .listening:
            return .active
        case .stopping:
            return .working
        case .error:
            return .error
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
            if modelStatus.isPreparing {
                return "Preparing \(coordinator.activeModel.displayName)..."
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
            return coordinator.isLoadingModelForTranscription
                ? "Loading \(coordinator.activeModel.displayName)..."
                : "Transcribing locally..."
        case .error(let message):
            return "Error: \(message)"
        }
    }

    private var transcriptsTitle: String {
        let count = coordinator.recentTranscripts.count
        return count == 0 ? "Transcripts" : "Transcripts (\(count))"
    }

    private var primaryActionTitle: String {
        let baseTitle = coordinator.session.phase.isUnderway ? "Stop Dictation" : "Start Dictation"
        guard let shortcutLabel = coordinator.settings.primaryShortcutDisplayString else {
            return baseTitle
        }
        return "\(baseTitle) (\(shortcutLabel))"
    }
}
