import AppKit
import DictateCore
import SwiftUI

@MainActor
final class AppRuntime {
    let coordinator: DictationCoordinator
    let hudController: RecordingHUDController
    let settingsWindowController: SettingsWindowController
    private var hasBootstrapped = false
    private var isShuttingDown = false
    private var workspaceActivationObserver: (any NSObjectProtocol)?

    init() {
        let layout = ModelStorageLayout()
        let dependencies = DictationCoordinatorDependencies(
            settingsStore: JSONSettingsStore(),
            transcriptStore: JSONRecentTranscriptStore(),
            audioCapture: AVAudioCaptureService(),
            speechEngine: CompositeSpeechEngine(layout: layout),
            textInserter: PasteboardTextInserter(),
            shortcutMonitor: CGEventShortcutMonitor(),
            soundPlayer: SystemSoundPlayer(),
            permissions: MacOSPermissionService(),
            launchAtLogin: LaunchAtLoginService(),
            notifications: MacOSUserNotificationService(),
            softwareUpdater: SparkleSoftwareUpdater()
        )
        let coordinator = DictationCoordinator(dependencies: dependencies)
        self.coordinator = coordinator
        self.hudController = RecordingHUDController(coordinator: coordinator)
        self.settingsWindowController = SettingsWindowController(coordinator: coordinator)
    }

    func startIfNeeded() {
        guard !hasBootstrapped else {
            return
        }
        hasBootstrapped = true
        hudController.startObserving()
        settingsWindowController.startObserving()
        installWorkspaceActivationObserver()
        Task {
            await coordinator.bootstrap()
        }
    }

    func shutdownOnce() async {
        guard !isShuttingDown else {
            return
        }
        isShuttingDown = true
        if let observer = workspaceActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            workspaceActivationObserver = nil
        }
        hudController.stopObserving()
        settingsWindowController.stopObserving()
        await coordinator.shutdown()
    }

    private func installWorkspaceActivationObserver() {
        guard workspaceActivationObserver == nil else {
            return
        }
        let selfPID = ProcessInfo.processInfo.processIdentifier
        workspaceActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                app.processIdentifier != selfPID
            else {
                return
            }
            let target = InsertionTargetApp(
                processIdentifier: app.processIdentifier,
                localizedName: app.localizedName
            )
            Task { @MainActor [weak self] in
                self?.coordinator.handleTargetAppActivated(target)
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let runtime = AppRuntime()

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = notification
        NSApplication.shared.setActivationPolicy(.accessory)
        runtime.startIfNeeded()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { @MainActor in
            await runtime.shutdownOnce()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@MainActor
private enum MenuBarIconCache {
    private struct Key: Hashable {
        let symbolName: String
        let dimmed: Bool
    }

    private static let canvasSize = NSSize(width: 18, height: 18)
    private static var images: [Key: NSImage] = [:]

    static func image(named symbolName: String, dimmed: Bool) -> NSImage {
        let key = Key(symbolName: symbolName, dimmed: dimmed)
        if let cached = images[key] {
            return cached
        }
        let size = canvasSize
        let fraction: CGFloat = dimmed ? 0.45 : 1.0
        // Render every menu-bar symbol into the same fixed-size canvas so NSStatusItem width never shifts on state changes.
        let fixedImage = NSImage(size: size, flipped: false) { rect in
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            guard
                let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                    .withSymbolConfiguration(config)
            else {
                return false
            }
            let symbolSize = symbol.size
            let drawRect = NSRect(
                x: round((rect.width - symbolSize.width) / 2),
                y: round((rect.height - symbolSize.height) / 2),
                width: symbolSize.width,
                height: symbolSize.height
            )
            symbol.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: fraction)
            return true
        }
        fixedImage.isTemplate = true
        images[key] = fixedImage
        return fixedImage
    }
}

private struct MenuBarLabelView: View {
    let coordinator: DictationCoordinator

    var body: some View {
        Image(nsImage: MenuBarIconCache.image(named: iconName, dimmed: isDimmed))
            .accessibilityLabel("Dictate")
    }

    private var iconName: String {
        switch coordinator.session.phase {
        case .idle:
            return "mic"
        case .starting, .listening:
            return "mic.fill"
        case .stopping:
            return "waveform"
        case .error:
            return "exclamationmark.triangle"
        }
    }

    private var isDimmed: Bool {
        coordinator.session.phase == .idle && !coordinator.isReadyForDictation
    }
}

@main
struct DictateApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(coordinator: appDelegate.runtime.coordinator)
        } label: {
            MenuBarLabelView(coordinator: appDelegate.runtime.coordinator)
        }
        .menuBarExtraStyle(.menu)
    }
}
