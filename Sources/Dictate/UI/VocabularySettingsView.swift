import DictateCore
import SwiftUI

struct VocabularySettingsView: View {
    let coordinator: DictationCoordinator
    @State private var spokenDraft = ""
    @State private var replacementDraft = ""

    var body: some View {
        Form {
            Section {
                Toggle(
                    "Remove filler words",
                    isOn: Binding(
                        get: { coordinator.settings.removeFillerWords },
                        set: { value in
                            coordinator.updateSettings { $0.removeFillerWords = value }
                        }
                    )
                )
            } header: {
                Text("Filler Words")
            } footer: {
                Text("Strips standalone fillers such as \"um\", \"uh\", and \"ähm\" before pasting.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Replacements") {
                HStack(spacing: 8) {
                    TextField(
                        "Spoken phrase",
                        text: $spokenDraft,
                        prompt: Text("Spoken (e.g. swift pm)")
                    )
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        addEntry()
                    }

                    Image(systemName: "arrow.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)

                    TextField(
                        "Exact spelling",
                        text: $replacementDraft,
                        prompt: Text("Replacement (e.g. SwiftPM)")
                    )
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        addEntry()
                    }

                    Button("Add") {
                        addEntry()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!canAddEntry)
                }

                if coordinator.settings.vocabulary.isEmpty {
                    Text("No replacements yet. Add names, acronyms, or technical terms to keep their exact spelling.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(coordinator.settings.vocabulary) { entry in
                        HStack {
                            Text(entry.spoken)
                                .foregroundStyle(.secondary)
                            Image(systemName: "arrow.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                            Text(entry.replacement)
                                .fontWeight(.medium)
                            Spacer()
                            Button(role: .destructive) {
                                coordinator.updateSettings { settings in
                                    settings.vocabulary.removeAll { $0.id == entry.id }
                                }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var canAddEntry: Bool {
        !spokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !replacementDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && coordinator.settings.vocabulary.count < DictationSettings.maxVocabularyEntries
    }

    private func addEntry() {
        let spoken = String(
            spokenDraft
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(DictationSettings.maxVocabularyPhraseLength)
        )
        let replacement = String(
            replacementDraft
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(DictationSettings.maxVocabularyPhraseLength)
        )
        guard !spoken.isEmpty, !replacement.isEmpty else {
            return
        }
        coordinator.updateSettings { settings in
            settings.vocabulary.append(VocabularyEntry(spoken: spoken, replacement: replacement))
            settings.vocabulary = DictationSettings.sanitizeVocabulary(settings.vocabulary)
        }
        spokenDraft = ""
        replacementDraft = ""
    }
}
