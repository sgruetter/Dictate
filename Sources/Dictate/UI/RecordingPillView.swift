import DictateCore
import SwiftUI

struct RecordingPillView: View {
    let coordinator: DictationCoordinator
    let hoverState: HUDHoverState
    let usesSystemGlassSurface: Bool

    init(
        coordinator: DictationCoordinator,
        hoverState: HUDHoverState = HUDHoverState(),
        usesSystemGlassSurface: Bool = false
    ) {
        self.coordinator = coordinator
        self.hoverState = hoverState
        self.usesSystemGlassSurface = usesSystemGlassSurface
    }

    var body: some View {
        Group {
            switch coordinator.session.phase {
            case .starting, .listening, .stopping:
                activityPill
            case .error(let message):
                errorPill(message: message)
            case .idle:
                if let notice = coordinator.transientNotice {
                    noticePill(message: notice)
                }
            }
        }
        .padding(usesSystemGlassSurface ? 0 : 8)
    }

    private var activityPill: some View {
        let phase = coordinator.session.phase
        let isUnderway = phase.isUnderway
        let showCancel = isUnderway && hoverState.isHovered
        let mode: ActivityBarsMode
        switch phase {
        case .starting:
            mode = .starting
        case .listening:
            mode = .listening
        case .stopping:
            mode = .processing
        case .idle, .error:
            mode = .starting
        }

        let accessibilityLabel: String
        switch phase {
        case .starting:
            accessibilityLabel = "Starting dictation. Cancel dictation."
        case .listening:
            accessibilityLabel = "Listening. Cancel dictation."
        case .stopping:
            accessibilityLabel = coordinator.isLoadingModelForTranscription ? "Loading model" : "Transcribing"
        case .idle, .error:
            accessibilityLabel = "Dictate"
        }

        return Button {
            if isUnderway {
                coordinator.cancelDictation()
            }
        } label: {
            ZStack {
                ActivityBarsView(
                    mode: mode,
                    bands: phase == .listening ? coordinator.audioBands : .zero
                )
                .frame(width: 48, height: 18)
                .opacity(showCancel ? 0 : 1)
                .scaleEffect(showCancel ? 0.86 : 1)

                Image(systemName: "xmark")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .opacity(showCancel ? 1 : 0)
                    .scaleEffect(showCancel ? 1 : 0.86)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isUnderway)
        .animation(.easeInOut(duration: 0.14), value: showCancel)
        .accessibilityLabel(accessibilityLabel)
        .help(
            isUnderway
                ? "Cancel dictation (Escape)"
                : (coordinator.isLoadingModelForTranscription ? "Loading model" : "Transcribing")
        )
        .modifier(FallbackCapsuleSurfaceModifier(enabled: !usesSystemGlassSurface))
    }

    private func errorPill(message: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15))
                .symbolRenderingMode(.multicolor)

            Text(message)
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(2)
                .frame(maxWidth: 280, alignment: .leading)

            HStack(spacing: 6) {
                if coordinator.canRetryLastFailure {
                    Button("Retry") {
                        coordinator.retryLastFailedTranscription()
                    }
                    .modifier(GlassOrBorderedProminentButtonModifier())
                    .controlSize(.small)
                }

                Button("Dismiss") {
                    coordinator.dismissError()
                }
                .modifier(GlassOrBorderedButtonModifier())
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .modifier(FallbackErrorSurfaceModifier(enabled: !usesSystemGlassSurface))
    }

    private func noticePill(message: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 15))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.green)

            Text(message)
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(2)
                .frame(maxWidth: 320, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .modifier(FallbackCapsuleSurfaceModifier(enabled: !usesSystemGlassSurface))
    }
}

private enum ActivityBarsMode: Equatable {
    case starting
    case listening
    case processing
}

private struct ActivityBarsView: View {
    private static let barWidth: CGFloat = 3.5
    private static let barMaxHeight: CGFloat = 18
    private static let minScale: CGFloat = 0.20
    private static let wavePeriodSeconds: Double = 1.05
    private static let wavePhaseStep: Double = 0.55

    let mode: ActivityBarsMode
    let bands: AudioSpectrumBands
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isStartingPulseDimmed = false

    var body: some View {
        TimelineView(.animation(paused: mode != .processing)) { context in
            let elapsed = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3.5) {
                ForEach(0..<AudioSpectrumBands.count, id: \.self) { index in
                    Capsule(style: .continuous)
                        .fill(barFill)
                        .frame(width: Self.barWidth, height: barHeight(for: index, elapsed: elapsed))
                        .opacity(barOpacity(for: index, elapsed: elapsed))
                }
            }
        }
        .animation(.spring(duration: 0.12, bounce: 0.10), value: bands)
        .animation(.easeInOut(duration: 0.18), value: mode)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) {
                isStartingPulseDimmed = true
            }
        }
    }

    private var barFill: AnyShapeStyle {
        switch mode {
        case .starting:
            return AnyShapeStyle(Color.secondary)
        case .listening:
            return AnyShapeStyle(Color.accentColor.gradient)
        case .processing:
            return AnyShapeStyle(Color.primary)
        }
    }

    private func processingWave(for index: Int, elapsed: Double) -> Double {
        let angle = (elapsed * 2.0 * .pi / Self.wavePeriodSeconds) - (Double(index) * Self.wavePhaseStep)
        return pow(0.5 * (sin(angle) + 1.0), 1.6)
    }

    private func barHeight(for index: Int, elapsed: Double) -> CGFloat {
        let baseHeight = Self.barMaxHeight * Self.minScale
        switch mode {
        case .starting:
            return baseHeight
        case .listening:
            let normalized = min(1.0, max(0, CGFloat(bands[index])))
            let scaled = Self.minScale + (1.0 - Self.minScale) * normalized
            return Self.barMaxHeight * scaled
        case .processing:
            guard !reduceMotion else {
                return baseHeight
            }
            let wave = CGFloat(processingWave(for: index, elapsed: elapsed))
            return baseHeight + (4.8 * wave)
        }
    }

    private func barOpacity(for index: Int, elapsed: Double) -> Double {
        switch mode {
        case .starting:
            return isStartingPulseDimmed ? 0.42 : 0.88
        case .listening:
            return 1.0
        case .processing:
            let wave = processingWave(for: index, elapsed: elapsed)
            return 0.30 + (0.68 * wave)
        }
    }
}

private struct FallbackCapsuleSurfaceModifier: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
        } else {
            content
        }
    }
}

private struct FallbackErrorSurfaceModifier: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
                )
        } else {
            content
        }
    }
}

private struct GlassOrBorderedButtonModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.buttonStyle(.glass)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

private struct GlassOrBorderedProminentButtonModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.buttonStyle(.glassProminent)
        } else {
            content.buttonStyle(.borderedProminent)
        }
    }
}
