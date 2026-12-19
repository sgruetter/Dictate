import DictateCore
import SwiftUI

struct VocabularySettingsView: View {
    let coordinator: DictationCoordinator
    @State private var spokenDraft = ""
    @State private var replacementDraft = ""

    var body: some View {
        Form {
            Section("Filler Words") {
                Toggle(
                    "Remove spoken filler words",
                    isOn: Binding(
                        get: { coordinator.settings.removeFillerWords },
                        set: { value in
                            coordinator.updateSettings { $0.removeFillerWords = value }
                        }
                    )
                )
                Text("Removes standalone fillers such as \"um\", \"uh\", \"hmm\", and \"ähm\" before pasting.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Custom Vocabulary") {
                HStack(spacing: 8) {
                    TextField("Spoken phrase (e.g. swift pm)", text: $spokenDraft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            addEntry()
                        }
                    TextField("Exact spelling (e.g. SwiftPM)", text: $replacementDraft)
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
                    ContentUnavailableView {
                        Label("No Custom Vocabulary", systemImage: "text.book.closed")
                            .font(.subheadline.weight(.medium))
                    } description: {
                        Text("Add project names, acronyms, or exact spellings to replace after transcription.")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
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
