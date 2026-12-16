import AppKit
import DictateCore
import Observation
import SwiftUI

private final class NonActivatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class RecordingHUDController {
    private let coordinator: DictationCoordinator
    private let panel: NonActivatingHUDPanel
    private let hostingView: NSHostingView<RecordingPillView>
    private var isObserving = false
    private var observationGeneration: UInt64 = 0

    init(coordinator: DictationCoordinator) {
        self.coordinator = coordinator
        let hostingView = NSHostingView(rootView: RecordingPillView(coordinator: coordinator))
        hostingView.sizingOptions = .intrinsicContentSize
        self.hostingView = hostingView

        let panel = NonActivatingHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 56),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = hostingView
        self.panel = panel
    }

    func startObserving() {
        guard !isObserving else {
            return
        }
        isObserving = true
        observationGeneration &+= 1
        observeVisibility(generation: observationGeneration)
    }

    func stopObserving() {
        isObserving = false
        observationGeneration &+= 1
        panel.orderOut(nil)
    }

    private func observeVisibility(generation: UInt64) {
        guard isObserving, observationGeneration == generation else {
            return
        }
        let shouldShow = withObservationTracking {
            let phase = coordinator.session.phase
            let notice = coordinator.transientNotice
            _ = coordinator.canRetryLastFailure
            return phase.isPillVisible || notice != nil
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observeVisibility(generation: generation)
            }
        }

        // Defer layout measurement by one main-actor turn so SwiftUI finishes rendering the updated pill body.
        Task { @MainActor [weak self] in
            guard let self, self.isObserving, self.observationGeneration == generation else {
                return
            }
            self.updatePanel(visible: shouldShow)
        }
    }

    private func updatePanel(visible: Bool) {
        guard visible else {
            panel.orderOut(nil)
            return
        }
        guard let screen = activeScreen() else {
            return
        }

        hostingView.layoutSubtreeIfNeeded()
        let fittingSize = hostingView.fittingSize
        let width = max(fittingSize.width, 160)
        let height = max(fittingSize.height, 48)
        let visibleFrame = screen.visibleFrame
        let origin = NSPoint(
            x: visibleFrame.midX - (width / 2),
            y: visibleFrame.minY + 28
        )
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
        panel.orderFrontRegardless()
    }

    private func activeScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        for screen in NSScreen.screens where NSMouseInRect(mouseLocation, screen.frame, false) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }
}
