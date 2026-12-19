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
    private let glassContainerView: NSView?
    private var isObserving = false
    private var observationGeneration: UInt64 = 0

    init(coordinator: DictationCoordinator) {
        self.coordinator = coordinator
        let usesSystemGlass: Bool
        if #available(macOS 26.0, *) {
            usesSystemGlass = true
        } else {
            usesSystemGlass = false
        }

        let hostingView = NSHostingView(
            rootView: RecordingPillView(
                coordinator: coordinator,
                usesSystemGlassSurface: usesSystemGlass
            )
        )
        // Required so `intrinsicContentSize` and `fittingSize` report SwiftUI's ideal size inside NSGlassEffectView.
        hostingView.sizingOptions = .intrinsicContentSize
        self.hostingView = hostingView

        let panel = NonActivatingHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 48),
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

        if #available(macOS 26.0, *) {
            hostingView.autoresizingMask = [.width, .height]

            let glassView = NSGlassEffectView(frame: NSRect(x: 0, y: 0, width: 240, height: 48))
            glassView.autoresizingMask = [.width, .height]
            glassView.style = .regular
            glassView.cornerRadius = 24
            glassView.contentView = hostingView

            let rootContainer = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 48))
            rootContainer.addSubview(glassView)
            panel.contentView = rootContainer
            self.glassContainerView = glassView
        } else {
            panel.contentView = hostingView
            self.glassContainerView = nil
        }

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

        hostingView.invalidateIntrinsicContentSize()
        hostingView.layoutSubtreeIfNeeded()
        let intrinsic = hostingView.intrinsicContentSize
        let fallback = hostingView.fittingSize
        let measuredWidth = intrinsic.width > 0 ? intrinsic.width : fallback.width
        let measuredHeight = intrinsic.height > 0 ? intrinsic.height : fallback.height
        let minWidth: CGFloat
        switch coordinator.session.phase {
        case .stopping:
            minWidth = 44
        case .starting, .listening:
            minWidth = 116
        case .error, .idle:
            minWidth = 160
        }
        let width = ceil(max(measuredWidth, minWidth))
        let height = ceil(max(measuredHeight, 44))
        let visibleFrame = screen.visibleFrame
        let origin = NSPoint(
            x: round(visibleFrame.midX - (width / 2)),
            y: round(visibleFrame.minY + 32)
        )
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)

        if #available(macOS 26.0, *), let glassView = glassContainerView as? NSGlassEffectView {
            let bounds = NSRect(origin: .zero, size: NSSize(width: width, height: height))
            glassView.frame = bounds
            hostingView.frame = bounds

            let isError: Bool
            if case .error = coordinator.session.phase {
                isError = true
            } else {
                isError = false
            }
            glassView.cornerRadius = isError ? 18 : (height / 2)
            glassView.tintColor = isError ? NSColor.systemOrange.withAlphaComponent(0.14) : nil
        }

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
