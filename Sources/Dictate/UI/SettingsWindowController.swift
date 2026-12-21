import AppKit
import DictateCore
import Observation
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let coordinator: DictationCoordinator
    private var window: NSWindow?
    private var focusReinforcementTask: Task<Void, Never>?
    private var isObserving = false
    private var observationGeneration: UInt64 = 0
    private var lastHandledRequestCount: UInt64 = 0

    init(coordinator: DictationCoordinator) {
        self.coordinator = coordinator
        self.lastHandledRequestCount = coordinator.settingsPresentationRequestCount
        super.init()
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
        focusReinforcementTask?.cancel()
        focusReinforcementTask = nil
        discardCurrentWindow()
    }

    func windowWillClose(_ notification: Notification) {
        guard let closedWindow = notification.object as? NSWindow, closedWindow === window else {
            return
        }
        focusReinforcementTask?.cancel()
        focusReinforcementTask = nil
        closedWindow.delegate = nil
        window = nil
        coordinator.selectedSettingsTab = .general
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
        let targetWindow = resolveWindowForPresentation()
        bringToForeground(targetWindow)

        // Menu-bar dismissal and tiling window managers can return focus to the previous app on the next tick.
        focusReinforcementTask?.cancel()
        focusReinforcementTask = Task { @MainActor [weak self, weak targetWindow] in
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled,
                let self,
                let targetWindow,
                self.window === targetWindow,
                targetWindow.isVisible
            else {
                return
            }
            if !NSApplication.shared.isActive || !targetWindow.isKeyWindow {
                self.bringToForeground(targetWindow)
            }
        }
    }

    private func bringToForeground(_ targetWindow: NSWindow) {
        NSApplication.shared.unhide(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        if targetWindow.isMiniaturized {
            targetWindow.deminiaturize(nil)
        }
        targetWindow.orderFrontRegardless()
        targetWindow.makeKeyAndOrderFront(nil)
    }

    private func resolveWindowForPresentation() -> NSWindow {
        if let existing = window {
            if existing.isMiniaturized {
                existing.deminiaturize(nil)
            }
            // Recreate if the window was parked off-screen by a workspace manager or lives on another Space.
            if existing.isVisible, existing.isOnActiveSpace, isMostlyVisibleOnAnyScreen(existing.frame) {
                return existing
            }
            discardCurrentWindow()
        }
        return makeWindow()
    }

    private func discardCurrentWindow() {
        guard let existing = window else {
            return
        }
        existing.delegate = nil
        existing.orderOut(nil)
        existing.close()
        window = nil
    }

    private func makeWindow() -> NSWindow {
        let hostingController = NSHostingController(rootView: SettingsView(coordinator: coordinator))
        let created = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 790, height: 610),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        created.title = "Dictate Settings"
        created.toolbarStyle = .unified
        if #available(macOS 26.0, *) {
            created.titlebarSeparatorStyle = .none
        } else {
            created.titlebarSeparatorStyle = .automatic
        }
        created.isReleasedWhenClosed = false
        created.collectionBehavior.insert(.moveToActiveSpace)
        created.minSize = NSSize(width: 730, height: 520)
        created.contentViewController = hostingController
        created.setContentSize(NSSize(width: 790, height: 610))
        created.delegate = self
        center(created, on: activeScreen())
        window = created
        return created
    }

    private func isMostlyVisibleOnAnyScreen(_ frame: NSRect) -> Bool {
        let windowArea = frame.width * frame.height
        guard windowArea > 0 else {
            return false
        }
        for screen in NSScreen.screens {
            let intersection = frame.intersection(screen.visibleFrame)
            if !intersection.isNull, (intersection.width * intersection.height) >= windowArea * 0.5 {
                return true
            }
        }
        return false
    }

    private func center(_ targetWindow: NSWindow, on screen: NSScreen?) {
        guard let visibleFrame = screen?.visibleFrame else {
            targetWindow.center()
            return
        }
        let size = targetWindow.frame.size
        let origin = NSPoint(
            x: round(visibleFrame.midX - (size.width / 2)),
            y: round(visibleFrame.midY - (size.height / 2))
        )
        targetWindow.setFrameOrigin(origin)
    }

    private func activeScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        for screen in NSScreen.screens where NSMouseInRect(mouseLocation, screen.frame, false) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }
}
