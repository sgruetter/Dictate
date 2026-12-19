import AppKit
import DictateCore
import Observation
import QuartzCore
import SwiftUI

private final class NonActivatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
@Observable
final class HUDHoverState {
    var isHovered = false
}

/// Tracks pointer hover even while Dictate is an inactive background app so the non-activating HUD
/// reveals its cancel button reliably without stealing focus.
private final class HoverTrackingView: NSView {
    var onHoverChange: ((Bool) -> Void)?
    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        _ = event
        onHoverChange?(true)
    }

    override func mouseExited(with event: NSEvent) {
        _ = event
        onHoverChange?(false)
    }
}

@MainActor
final class RecordingHUDController {
    private static let fadeDuration: TimeInterval = 0.16

    private let coordinator: DictationCoordinator
    private let hoverState = HUDHoverState()
    private let panel: NonActivatingHUDPanel
    private let hostingView: NSHostingView<RecordingPillView>
    private let glassContainerView: NSView?
    private var isObserving = false
    private var observationGeneration: UInt64 = 0
    private var visibilityAnimationToken: UInt64 = 0
    private var isFadingOut = false
    private var pendingShowTask: Task<Void, Never>?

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
                hoverState: hoverState,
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

        let rootContainer = HoverTrackingView(frame: NSRect(x: 0, y: 0, width: 240, height: 48))
        let state = hoverState
        rootContainer.onHoverChange = { isHovered in
            state.isHovered = isHovered
        }

        if #available(macOS 26.0, *) {
            hostingView.autoresizingMask = [.width, .height]

            let glassView = NSGlassEffectView(frame: NSRect(x: 0, y: 0, width: 240, height: 48))
            glassView.autoresizingMask = [.width, .height]
            glassView.style = .regular
            glassView.cornerRadius = 24
            glassView.contentView = hostingView

            rootContainer.addSubview(glassView)
            panel.contentView = rootContainer
            self.glassContainerView = glassView
        } else {
            hostingView.autoresizingMask = [.width, .height]
            hostingView.frame = rootContainer.bounds
            rootContainer.addSubview(hostingView)
            panel.contentView = rootContainer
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
        visibilityAnimationToken &+= 1
        pendingShowTask?.cancel()
        pendingShowTask = nil
        isFadingOut = false
        hoverState.isHovered = false
        panel.alphaValue = 0
        panel.orderOut(nil)
    }

    private func observeVisibility(generation: UInt64) {
        guard isObserving, observationGeneration == generation else {
            return
        }
        let shouldShow = withObservationTracking {
            _ = coordinator.session.phase
            _ = coordinator.transientNotice
            _ = coordinator.canRetryLastFailure
            return coordinator.isHUDVisible
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observeVisibility(generation: generation)
            }
        }

        pendingShowTask?.cancel()
        pendingShowTask = nil

        if !shouldShow {
            fadeOutPanel()
            return
        }

        // Defer layout measurement by one main-actor turn so SwiftUI finishes rendering the updated pill body.
        pendingShowTask = Task { @MainActor [weak self] in
            guard let self,
                !Task.isCancelled,
                self.isObserving,
                self.observationGeneration == generation,
                self.coordinator.isHUDVisible
            else {
                return
            }
            self.pendingShowTask = nil
            self.showPanel()
        }
    }

    private func showPanel() {
        if !coordinator.session.phase.isUnderway {
            hoverState.isHovered = false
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
        case .starting, .listening, .stopping:
            minWidth = 84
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
        let targetFrame = NSRect(origin: origin, size: NSSize(width: width, height: height))
        let bounds = NSRect(origin: .zero, size: NSSize(width: width, height: height))
        let wasVisible = panel.isVisible

        if panel.frame != targetFrame {
            panel.setFrame(targetFrame, display: wasVisible)
        }

        if #available(macOS 26.0, *), let glassView = glassContainerView as? NSGlassEffectView {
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
        } else {
            hostingView.frame = bounds
        }

        fadeInPanel(wasVisible: wasVisible)
    }

    private static func makeSineTiming() -> CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.37, 0.0, 0.63, 1.0)
    }

    private func fadeInPanel(wasVisible: Bool) {
        isFadingOut = false
        visibilityAnimationToken &+= 1
        let token = visibilityAnimationToken

        if !wasVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            panel.displayIfNeeded()
            CATransaction.flush()
            // Commit alpha 0 before starting the fade-in so AppKit does not coalesce the reveal.
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.visibilityAnimationToken == token else {
                        return
                    }
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = Self.fadeDuration
                        context.timingFunction = Self.makeSineTiming()
                        self.panel.animator().alphaValue = 1
                    }
                }
            }
            return
        }

        panel.orderFrontRegardless()
        guard panel.alphaValue < 0.99 else {
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeDuration
            context.timingFunction = Self.makeSineTiming()
            panel.animator().alphaValue = 1
        }
    }

    private func fadeOutPanel() {
        pendingShowTask?.cancel()
        pendingShowTask = nil
        hoverState.isHovered = false
        guard panel.isVisible, !isFadingOut else {
            return
        }
        isFadingOut = true
        visibilityAnimationToken &+= 1
        let token = visibilityAnimationToken
        NSAnimationContext.runAnimationGroup(
            { context in
                context.duration = Self.fadeDuration
                context.timingFunction = Self.makeSineTiming()
                panel.animator().alphaValue = 0
            },
            completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.visibilityAnimationToken == token else {
                        return
                    }
                    self.isFadingOut = false
                    self.panel.orderOut(nil)
                }
            }
        )
    }

    private func activeScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        for screen in NSScreen.screens where NSMouseInRect(mouseLocation, screen.frame, false) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }
}
