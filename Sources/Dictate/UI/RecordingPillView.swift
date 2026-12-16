import DictateCore
import SwiftUI

struct RecordingPillView: View {
    let coordinator: DictationCoordinator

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
        .padding(8)
    }

    private var listeningPill: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Color.red)
                .frame(width: 9, height: 9)

            AudioLevelBarsView(level: coordinator.audioLevel)
                .frame(width: 44, height: 18)

            Text(coordinator.session.phase == .starting ? "Starting..." : "Listening")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)

            Button {
                coordinator.cancelDictation()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Cancel dictation (Escape)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
    }

    private var transcribingPill: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)

            Text("Transcribing...")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
    }

    private func errorPill(message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)

            Text(message)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2)
                .frame(maxWidth: 280, alignment: .leading)

            if coordinator.canRetryLastFailure {
                Button("Retry") {
                    coordinator.retryLastFailedTranscription()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            Button("Dismiss") {
                coordinator.dismissError()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
        )
    }

    private func noticePill(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)

            Text(message)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2)
                .frame(maxWidth: 320, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
    }
}

private struct AudioLevelBarsView: View {
    let level: Float
    private let weights: [CGFloat] = [0.45, 0.72, 0.95, 1.0, 0.88, 0.65, 0.42]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(weights.enumerated()), id: \.offset) { _, weight in
                let scaled = max(0.18, min(1.0, CGFloat(level) * weight))
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color.accentColor)
                    .frame(width: 3, height: 18 * scaled)
            }
        }
        .animation(.easeOut(duration: 0.08), value: level)
    }
}
