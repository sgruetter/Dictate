import AppKit
import DictateCore
import SwiftUI

private enum MenuStatusTone {
    case working
    case error
    case inactive

    var color: NSColor {
        switch self {
        case .working:
            return .systemBlue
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
            if let banner = statusBanner {
                Label {
                    Text(banner.text)
                } icon: {
                    Image(nsImage: MenuStatusDotCache.image(for: banner.tone))
                }
            }

            if coordinator.hasMissingPermissions {
                Button("Grant Missing Permissions...") {
                    coordinator.requestOpenSettings(tab: .permissions)
                }
            }

            if hasTopBannerSection {
                Divider()
            }

            Button(primaryActionTitle) {
                coordinator.toggleDictationManually()
            }
            .disabled(!coordinator.session.phase.canStart && !coordinator.session.phase.isUnderway)

            if coordinator.session.phase.isUnderway {
                Button("Cancel Dictation") {
                    coordinator.cancelDictation()
                }
            }

            if coordinator.canRetryLastFailure {
                Button("Retry Last Transcription") {
                    coordinator.retryLastFailedTranscription()
                }
            }

            if coordinator.settings.transcriptHistoryLimit.isEnabled {
                Menu("Paste Transcript") {
                    if coordinator.recentTranscripts.isEmpty {
                        Text("No transcripts")
                    } else {
                        ForEach(coordinator.recentTranscripts) { entry in
                            transcriptMenuItem(for: entry)
                        }

                        Divider()

                        Button("Clear Transcripts") {
                            coordinator.clearRecentTranscripts()
                        }
                    }
                }
            }

            Divider()

            Button("Vocabulary...") {
                coordinator.requestOpenSettings(tab: .vocabulary)
            }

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

    private var hasTopBannerSection: Bool {
        statusBanner != nil || coordinator.hasMissingPermissions
    }

    private var statusBanner: (text: String, tone: MenuStatusTone)? {
        switch coordinator.session.phase {
        case .error(let message):
            return ("Error: \(message)", .error)
        case .stopping:
            if coordinator.isLoadingModelForTranscription {
                return ("Loading \(coordinator.activeModel.displayName)...", .working)
            }
            return nil
        case .starting, .listening:
            return nil
        case .idle:
            switch coordinator.activeModelStatus {
            case .downloading(let progress):
                let percent = Int((progress * 100).rounded())
                return ("Downloading \(coordinator.activeModel.displayName) (\(percent)%)...", .working)
            case .preparing:
                return ("Preparing \(coordinator.activeModel.displayName)...", .working)
            case .failed(let message):
                return ("Model error: \(message)", .error)
            case .notDownloaded:
                guard !coordinator.hasMissingPermissions else {
                    return nil
                }
                return ("Model not downloaded", .inactive)
            case .downloaded, .loaded:
                return nil
            }
        }
    }

    private var primaryActionTitle: String {
        coordinator.session.phase.isUnderway ? "Stop Dictation" : "Start Dictation"
    }

    @ViewBuilder
    private func transcriptMenuItem(for entry: RecentTranscript) -> some View {
        let preview = entry.menuPreview()
        let button = Button(preview) {
            coordinator.pasteTranscript(entry)
        }
        if let tooltip = entry.menuTooltip(preview: preview) {
            button.help(tooltip)
        } else {
            button
        }
    }
}
