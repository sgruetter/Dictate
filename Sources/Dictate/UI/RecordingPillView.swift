import DictateCore
import SwiftUI

struct RecordingPillView: View {
    let coordinator: DictationCoordinator
    let usesSystemGlassSurface: Bool

    init(coordinator: DictationCoordinator, usesSystemGlassSurface: Bool = false) {
        self.coordinator = coordinator
        self.usesSystemGlassSurface = usesSystemGlassSurface
    }

    var body: some View {
        Group {
            switch coordinator.session.phase {
            case .starting, .listening:
                listeningPill
            case .stopping:
                transcribingPill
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

    private var listeningPill: some View {
        HStack(spacing: 11) {
            LiveRecordingDot(isActive: coordinator.session.phase == .listening)

            AudioLevelBarsView(level: coordinator.audioLevel)
                .frame(width: 46, height: 18)

            Text(coordinator.session.phase == .starting ? "Starting…" : "Listening")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(.primary)

            Button {
                coordinator.cancelDictation()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Cancel dictation (Escape)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .modifier(FallbackCapsuleSurfaceModifier(enabled: !usesSystemGlassSurface))
    }

    private var transcribingPill: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)

            Text("Transcribing…")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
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

private struct LiveRecordingDot: View {
    let isActive: Bool
    @State private var isPulsing = false

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.red.opacity(0.28))
                .frame(width: 15, height: 15)
                .scaleEffect(isActive && isPulsing ? 1.18 : 0.72)
                .opacity(isActive ? 1 : 0)

            Circle()
                .fill(Color.red)
                .frame(width: 8.5, height: 8.5)
        }
        .frame(width: 15, height: 15)
        .onAppear {
            updatePulse(active: isActive)
        }
        .onChange(of: isActive) { _, active in
            updatePulse(active: active)
        }
    }

    private func updatePulse(active: Bool) {
        guard active else {
            isPulsing = false
            return
        }
        withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
            isPulsing = true
        }
    }
}

private struct AudioLevelBarsView: View {
    let level: Float
    private let weights: [CGFloat] = [0.42, 0.72, 0.94, 1.0, 0.88, 0.66, 0.40]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(weights.enumerated()), id: \.offset) { _, weight in
                let scaled = max(0.20, min(1.0, CGFloat(level) * weight))
                Capsule(style: .continuous)
                    .fill(Color.accentColor.gradient)
                    .frame(width: 3.5, height: 18 * scaled)
            }
        }
        .animation(.spring(duration: 0.14, bounce: 0.15), value: level)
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
