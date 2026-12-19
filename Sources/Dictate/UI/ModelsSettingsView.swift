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
                        "Dictation language",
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
                    }
                    Text("Selecting an explicit language improves accuracy for short phrases on Whisper models.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if coordinator.activeModel.supportedLanguageCodes.count == 1 {
                    LabeledContent("Dictation language", value: coordinator.activeModel.languageBadge)
                    Text("\(coordinator.activeModel.displayName) transcribes English only.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    LabeledContent("Dictation language", value: "Auto-detected by model")
                    Text(
                        "\(coordinator.activeModel.displayName) automatically detects all \(coordinator.activeModel.supportedLanguageCodes.count) supported European languages. Select a Whisper model below to force a specific language or dictate in other languages."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            Section("Local Speech Models") {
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
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Spacer()
                    Button("Reveal in Finder") {
                        try? PrivateFileWriter.ensurePrivateDirectory(at: storageLayout.rootDirectory)
                        NSWorkspace.shared.activateFileViewerSelecting([storageLayout.rootDirectory])
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task {
            await coordinator.refreshModelStatuses()
        }
    }
}

private struct ModelRowView: View {
    let model: SpeechModelDescriptor
    let status: SpeechModelStatus
    let isSelected: Bool
    let onSelect: () -> Void
    let onDownload: () -> Void
    let onCancelDownload: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(model.displayName)
                        .font(.headline)

                    if model.isRecommended {
                        badge("Recommended", tint: .accentColor)
                    }

                    badge(model.languageBadge, tint: .secondary)
                    badge("~\(model.approximateSizeMB) MB", tint: .secondary)

                    if status == .loaded {
                        badge("In Memory", tint: .green)
                    }
                }

                Text(model.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)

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

    @ViewBuilder
    private var actionControls: some View {
        switch status {
        case .notDownloaded, .failed:
            Button("Download", action: onDownload)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

        case .downloading(let progress):
            HStack(spacing: 8) {
                ProgressView(value: progress)
                    .frame(width: 72)
                Text("\(Int(progress * 100))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 34, alignment: .trailing)
                Button("Cancel", action: onCancelDownload)
                    .controlSize(.small)
            }

        case .downloaded, .loaded:
            HStack(spacing: 8) {
                if isSelected {
                    Label("Active", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.green.opacity(0.12), in: Capsule())
                        .foregroundStyle(.green)
                } else {
                    Button("Use", action: onSelect)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Delete local model files")
            }
        }
    }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(tint.opacity(0.13), in: Capsule())
            .foregroundStyle(tint)
    }
}
