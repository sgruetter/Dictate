import DictateCore
import SwiftUI

struct VocabularySettingsView: View {
    let coordinator: DictationCoordinator
    @State private var termDraft = ""
    @State private var testTranscript = ""
    @FocusState private var isTestFieldFocused: Bool

    var body: some View {
        Form {
            Section("Filler Words") {
                Toggle(
                    isOn: Binding(
                        get: { coordinator.settings.removeFillerWords },
                        set: { value in
                            coordinator.updateSettings { $0.removeFillerWords = value }
                        }
                    )
                ) {
                    Text("Remove filler words")
                    Text(
                        "Strips standalone fillers (\"um\", \"uh\", \"ähm\") and accidental word stutters before pasting."
                    )
                }
            }

            Section {
                HStack(spacing: 8) {
                    TextField(
                        "Term",
                        text: $termDraft,
                        prompt: Text("Add a name, acronym, or term (e.g. SwiftPM, PostgreSQL)")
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
                    Text("No custom terms yet. Add brand names, foreign words, acronyms, or technical terms.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(coordinator.settings.vocabulary) { entry in
                        HStack {
                            if !entry.spoken.isEmpty {
                                Text(entry.spoken)
                                    .foregroundStyle(.secondary)
                                Image(systemName: "arrow.right")
                                    .font(.subheadline)
                                    .foregroundStyle(.tertiary)
                            }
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
            } header: {
                Text("Custom Vocabulary")
            } footer: {
                SettingsSectionFooter("Listed terms guide speech recognition directly and keep their exact spelling.")
            }

            Section {
                TextField(
                    "Test vocabulary",
                    text: $testTranscript,
                    prompt: Text(testFieldPrompt),
                    axis: .vertical
                )
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...6)
                .focused($isTestFieldFocused)

                let matched = matchedVocabularyTerms
                if !matched.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.green)
                        Text("Recognized: \(matched.joined(separator: ", "))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                HStack(spacing: 8) {
                    Text("Test Vocabulary")
                    Spacer()
                    testDictationButton
                    Button("Clear") {
                        testTranscript = ""
                    }
                    .controlSize(.small)
                    .disabled(testTranscript.isEmpty)
                }
            } footer: {
                SettingsSectionFooter(
                    "Dictate a sentence here to check recognition, spelling, and filler removal live."
                )
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var testDictationButton: some View {
        switch coordinator.session.phase {
        case .starting, .listening:
            Button {
                isTestFieldFocused = true
                coordinator.stopDictation()
            } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.small)

        case .stopping:
            Button {
            } label: {
                Label("Transcribing…", systemImage: "ellipsis")
            }
            .controlSize(.small)
            .disabled(true)

        case .idle, .error:
            Button {
                isTestFieldFocused = true
                coordinator.startDictation()
            } label: {
                Label("Dictate", systemImage: "mic.fill")
            }
            .controlSize(.small)
        }
    }

    private var testFieldPrompt: String {
        if let shortcut = coordinator.settings.primaryShortcutDisplayString {
            return "Click here and press \(shortcut) to test your vocabulary…"
        }
        return "Click here and start dictation to test your vocabulary…"
    }

    private var matchedVocabularyTerms: [String] {
        VocabularyReplacer.matchedTerms(coordinator.settings.vocabulary, in: testTranscript)
    }

    private var canAddEntry: Bool {
        !termDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && coordinator.settings.vocabulary.count < DictationSettings.maxVocabularyEntries
    }

    private func addEntry() {
        let term = String(
            termDraft
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(DictationSettings.maxVocabularyPhraseLength)
        )
        guard !term.isEmpty else {
            return
        }
        coordinator.updateSettings { settings in
            let alreadyExists = settings.vocabulary.contains { existing in
                existing.spoken.isEmpty && existing.replacement.caseInsensitiveCompare(term) == .orderedSame
            }
            guard !alreadyExists else {
                return
            }
            settings.vocabulary.append(VocabularyEntry(replacement: term))
            settings.vocabulary = DictationSettings.sanitizeVocabulary(settings.vocabulary)
        }
        termDraft = ""
    }
}
