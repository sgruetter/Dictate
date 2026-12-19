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
            "Auto-detects \(coordinator.activeModel.supportedLanguageCodes.count) European languages. Choose a Whisper or Cohere model below to set a specific language."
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
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(model.displayName)
                        .font(.headline)

                    if model.isRecommended, !isSelected {
                        badge("Recommended", tint: .accentColor)
                    }

                    if status == .loaded {
                        badge("Loaded", tint: .green)
                    }
                }

                Text("\(model.languageBadge) · ~\(model.approximateSizeMB) MB · \(model.summary)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if case .failed(let errorMessage) = status {
                    Text(errorMessage)
                        .font(.subheadline)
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
                    .font(.subheadline.monospacedDigit())
                    .frame(width: 36, alignment: .trailing)
                Button("Cancel", action: onCancelDownload)
                    .controlSize(.small)
            }

        case .preparing:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Preparing…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

        case .downloaded, .loaded:
            HStack(spacing: 8) {
                if isSelected {
                    Label("Active", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 9)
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
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(tint.opacity(0.13), in: Capsule())
            .foregroundStyle(tint)
    }
}
