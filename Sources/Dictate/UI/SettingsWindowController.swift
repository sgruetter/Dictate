import AppKit
import DictateCore
import Observation
import SwiftUI

@MainActor
final class SettingsWindowController {
    private let coordinator: DictationCoordinator
    private var window: NSWindow?
    private var isObserving = false
    private var observationGeneration: UInt64 = 0
    private var lastHandledRequestCount: UInt64 = 0

    init(coordinator: DictationCoordinator) {
        self.coordinator = coordinator
        self.lastHandledRequestCount = coordinator.settingsPresentationRequestCount
    }

    func startObserving() {
        guard !isObserving else {
            return
        }
        isObserving = true
        lastHandledRequestCount = coordinator.settingsPresentationRequestCount
        observationGeneration &+= 1
        observePresentationRequests(generation: observationGeneration)
    }

    func stopObserving() {
        isObserving = false
        observationGeneration &+= 1
        window?.orderOut(nil)
    }

    private func observePresentationRequests(generation: UInt64) {
        guard isObserving, observationGeneration == generation else {
            return
        }
        let currentCount = withObservationTracking {
            coordinator.settingsPresentationRequestCount
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observePresentationRequests(generation: generation)
            }
        }

        guard currentCount != lastHandledRequestCount else {
            return
        }
        lastHandledRequestCount = currentCount
        presentWindow()
    }

    private func presentWindow() {
        let targetWindow = makeOrReuseWindow()
        NSApplication.shared.activate()
        targetWindow.orderFrontRegardless()
        targetWindow.makeKeyAndOrderFront(nil)
    }

    private func makeOrReuseWindow() -> NSWindow {
        if let existing = window {
            return existing
        }
        let hostingView = NSHostingView(rootView: SettingsView(coordinator: coordinator))
        let created = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        created.title = "Dictate Settings"
        created.titlebarAppearsTransparent = true
        created.toolbarStyle = .unified
        created.isMovableByWindowBackground = true
        created.isReleasedWhenClosed = false
        created.minSize = NSSize(width: 700, height: 500)
        created.contentView = hostingView
        created.setContentSize(NSSize(width: 760, height: 560))
        created.center()
        window = created
        return created
    }
}
