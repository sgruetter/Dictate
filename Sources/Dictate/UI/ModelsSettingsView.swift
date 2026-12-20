import AppKit
import DictateCore
import SwiftUI

struct ModelsSettingsView: View {
    let coordinator: DictationCoordinator
    private let storageLayout = ModelStorageLayout()

    var body: some View {
        Form {
            Section("Language") {
                if coordinator.activeModel.supportsLanguageHint {
                    Picker(
                        selection: Binding(
                            get: { coordinator.settings.languageCode },
                            set: { code in
                                coordinator.updateSettings { $0.languageCode = code }
                            }
                        )
                    ) {
                        ForEach(DictationLanguage.selectableOptions(for: coordinator.activeModel)) { option in
                            Text(option.displayName).tag(option.code)
                        }
                    } label: {
                        Text("Dictation language")
                        Text(languageSubtitle)
                    }
                } else {
                    LabeledContent {
                        Text(
                            coordinator.activeModel.supportedLanguageCodes.count == 1
                                ? coordinator.activeModel.languageBadge
                                : "Auto-detect"
                        )
                    } label: {
                        Text("Dictation language")
                        Text(languageSubtitle)
                    }
                }
            }

            Section("Models") {
                ForEach(SpeechModelCatalog.all) { model in
                    ModelRowView(
                        model: model,
                        status: coordinator.modelStatuses[model.id] ?? .notDownloaded,
                        isSelected: coordinator.settings.selectedModelID == model.id,
                        onSelect: { coordinator.selectModel(model) },
                        onDownload: { coordinator.downloadModel(model) },
                        onCancelDownload: { coordinator.cancelModelDownload(model) },
                        onDelete: { coordinator.deleteModel(model) }
                    )
                }
            }

            Section("Storage") {
                HStack {
                    Text(storageLayout.rootDirectory.path(percentEncoded: false))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Spacer()
                    Button("Reveal in Finder") {
                        try? PrivateFileWriter.ensurePrivateDirectory(at: storageLayout.rootDirectory)
                        NSWorkspace.shared.activateFileViewerSelecting([storageLayout.rootDirectory])
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
        .task {
            await coordinator.refreshModelStatuses()
        }
    }

    private var languageSubtitle: String {
        if coordinator.activeModel.supportsLanguageHint {
            return "Pick a language for better accuracy on short phrases."
        }
        if coordinator.activeModel.supportedLanguageCodes.count == 1 {
            return "\(coordinator.activeModel.displayName) transcribes English only."
        }
        return
            "Auto-detects \(coordinator.activeModel.supportedLanguageCodes.count) European languages. Choose a Whisper model below to set a specific language."
    }
}

private struct ModelRowView: View {
    private static let primaryActionWidth: CGFloat = 84
    private static let trailingIconSlotWidth: CGFloat = 24

    let model: SpeechModelDescriptor
    let status: SpeechModelStatus
    let isSelected: Bool
    let onSelect: () -> Void
    let onDownload: () -> Void
    let onCancelDownload: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(model.displayName)
                        .font(.headline)

                    badge(model.strength.badgeTitle, tint: strengthTint(for: model.strength))
                }

                Text(model.summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Text(metadataLine)
                    .font(.caption)
                    .foregroundStyle(.tertiary)

                if case .failed(let errorMessage) = status {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Spacer(minLength: 12)

            actionControls
        }
        .padding(.vertical, 4)
    }

    private var metadataLine: String {
        let base = "\(model.languageBadge) · ~\(model.approximateSizeMB) MB"
        return status == .loaded ? "\(base) · Loaded" : base
    }

    @ViewBuilder
    private var actionControls: some View {
        switch status {
        case .notDownloaded, .failed:
            HStack(spacing: 8) {
                Button(action: onDownload) {
                    Text("Download")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .frame(width: Self.primaryActionWidth)

                trailingIconSpacer
            }

        case .downloading(let progress):
            HStack(spacing: 8) {
                ProgressView(value: progress)
                    .frame(width: 64)
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 30, alignment: .trailing)
                Button(action: onCancelDownload) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .frame(width: Self.trailingIconSlotWidth)
                .help("Cancel download")
            }

        case .preparing:
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Preparing…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .fixedSize()

                trailingIconSpacer
            }

        case .downloaded, .loaded:
            HStack(spacing: 8) {
                if isSelected {
                    Label("Active", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.green)
                        .frame(width: Self.primaryActionWidth)
                } else {
                    Button(action: onSelect) {
                        Text("Use")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .frame(width: Self.primaryActionWidth)
                }

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .frame(width: Self.trailingIconSlotWidth)
                .help("Delete local model files")
            }
        }
    }

    private var trailingIconSpacer: some View {
        Color.clear
            .frame(width: Self.trailingIconSlotWidth, height: 1)
            .accessibilityHidden(true)
    }

    private func strengthTint(for strength: SpeechModelStrength) -> Color {
        switch strength {
        case .accuracy:
            return .accentColor
        case .speed:
            return .indigo
        case .compact:
            return .teal
        }
    }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
            .foregroundStyle(tint)
    }
}
