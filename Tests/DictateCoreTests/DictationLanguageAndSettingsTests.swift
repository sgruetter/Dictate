import DictateCore
import Foundation
import Testing

@Suite("DictationLanguage and Settings")
struct DictationLanguageAndSettingsTests {
    @Test("Parakeet ignores explicit language hint while Whisper forwards supported code")
    func engineHintRespectsModelCapabilities() throws {
        let parakeet = try #require(SpeechModelCatalog.model(for: "parakeet-tdt-v3"))
        let whisper = try #require(SpeechModelCatalog.model(for: "whisper-large-v3-turbo"))

        #expect(DictationLanguage.engineHint(for: parakeet, selectedCode: "de") == nil)
        #expect(DictationLanguage.engineHint(for: whisper, selectedCode: "de") == "de")
        #expect(DictationLanguage.engineHint(for: whisper, selectedCode: "auto") == nil)
        #expect(DictationLanguage.engineHint(for: whisper, selectedCode: "invalid-lang") == nil)
    }

    @Test("Resilient settings decode falls back cleanly on unknown model or invalid enum values")
    func settingsDecodeClampsInvalidValues() throws {
        let json = """
            {
              "selectedModelID": "non-existent-model",
              "languageCode": "not-a-real-lang",
              "shortcutMode": "unknown-mode",
              "silenceAutoStop": 999,
              "modelUnloadDelay": 12345
            }
            """
        let data = try #require(json.data(using: .utf8))
        let decoded = try JSONDecoder().decode(DictationSettings.self, from: data)

        #expect(decoded.selectedModelID == SpeechModelCatalog.defaultModelID)
        #expect(decoded.languageCode == DictationLanguage.autoCode)
        #expect(decoded.shortcutMode == .auto)
        #expect(decoded.silenceAutoStop == .seconds60)
        #expect(decoded.modelUnloadDelay == .minutes15)
        #expect(decoded.playSounds == false)
        #expect(decoded.persistRecentTranscripts == false)
    }

    @Test("JSONSettingsStore persists and reloads settings atomically")
    func settingsStoreRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dictate-settings-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = JSONSettingsStore(fileURL: tempDir.appendingPathComponent("settings.json"))
        #expect(store.load() == .default)

        let custom = DictationSettings(
            selectedModelID: "whisper-small",
            languageCode: "de",
            shortcut: .keyCombo(keyCode: 0x31, modifiers: [.option], keyLabel: "Space"),
            shortcutMode: .hold,
            silenceAutoStop: .seconds30,
            modelUnloadDelay: .minutes5,
            playSounds: true,
            removeFillerWords: false,
            vocabulary: [VocabularyEntry(spoken: "dictate", replacement: "Dictate")],
            selectedMicrophoneUID: "usb-mic-1",
            launchAtLogin: true,
            persistRecentTranscripts: true
        )
        try store.save(custom)
        #expect(store.load() == custom)

        let attributes = try FileManager.default.attributesOfItem(
            atPath: store.fileURL.path(percentEncoded: false)
        )
        let permissions = try #require(attributes[.posixPermissions] as? NSNumber)
        #expect(permissions.intValue == 0o600)
    }

    @Test("JSONRecentTranscriptStore enforces 0600 permissions, 10-item cap, and clear deletes file")
    func recentTranscriptStorePersistenceAndPermissions() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dictate-transcripts-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("recent-transcripts.json")
        let store = JSONRecentTranscriptStore(fileURL: fileURL)
        #expect(store.load().isEmpty)

        let entries = (1...12).map { RecentTranscript(text: "Entry \($0)") }
        try store.save(entries)

        let loaded = store.load()
        #expect(loaded.count == 10)
        #expect(loaded.first?.text == "Entry 1")
        #expect(loaded.last?.text == "Entry 10")

        let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path(percentEncoded: false))
        let permissions = try #require(attributes[.posixPermissions] as? NSNumber)
        #expect(permissions.intValue == 0o600)

        try store.clear()
        #expect(!FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)))
        #expect(store.load().isEmpty)
    }

    @Test("ShortcutDescriptor formats single modifier and key combo labels and normalizes arrow Fn flag")
    func shortcutDisplayStrings() {
        #expect(ShortcutDescriptor.singleModifier(.rightOption).displayString == "Right Option")
        let combo = ShortcutDescriptor.keyCombo(keyCode: 0x31, modifiers: [.option, .shift], keyLabel: "Space")
        #expect(combo.displayString == "⌥⇧Space")
        #expect(ModifierKeyKind.from(keyCode: 0x3D) == .rightOption)

        // Up Arrow (0x7E) strips implicit Fn flag so bare arrow keys cannot be recorded as combos.
        #expect(ShortcutDescriptor.normalizedModifiers([.function], forKeyCode: 0x7E).isEmpty)
        #expect(ShortcutDescriptor.normalizedModifiers([.option, .function], forKeyCode: 0x7E) == [.option])
        #expect(ShortcutDescriptor.normalizedModifiers([.function], forKeyCode: 0x31) == [.function])
    }

    @Test("ModelStorageLayout rejects traversal variants and symlinks escaping Models directory")
    func modelStorageContainmentAndVariantValidation() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dictate-layout-test-\(UUID().uuidString)", isDirectory: true)
        let outsideDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dictate-outside-test-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            try? FileManager.default.removeItem(at: outsideDir)
        }

        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)

        let layout = ModelStorageLayout(rootDirectory: tempDir)
        #expect(layout.whisperModelFolder(for: "../outside") == nil)
        #expect(layout.whisperModelFolder(for: "foo/bar") == nil)
        #expect(layout.whisperModelFolder(for: ".hidden") == nil)
        #expect(layout.whisperModelFolder(for: "small") != nil)

        let validChild = layout.parakeetModelDirectory(for: .v3)
        try FileManager.default.createDirectory(at: validChild, withIntermediateDirectories: true)
        #expect(layout.isContainedModelDirectory(validChild) == true)
        #expect(layout.isContainedModelDirectory(outsideDir) == false)

        let symlinkedChild = layout.parakeetRootDirectory.appendingPathComponent("escaped", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkedChild, withDestinationURL: outsideDir)
        #expect(layout.isContainedModelDirectory(symlinkedChild) == false)
    }

    @Test("DictationSettings clamps vocabulary entry count and phrase lengths")
    func settingsClampsVocabularyBounds() {
        let oversized = (1...250).map { index in
            VocabularyEntry(
                spoken: String(repeating: "a", count: 150) + "\(index)",
                replacement: String(repeating: "b", count: 150)
            )
        }
        let settings = DictationSettings(vocabulary: oversized)
        #expect(settings.vocabulary.count == DictationSettings.maxVocabularyEntries)
        #expect(settings.vocabulary.first?.spoken.count == DictationSettings.maxVocabularyPhraseLength)
        #expect(settings.vocabulary.first?.replacement.count == DictationSettings.maxVocabularyPhraseLength)
    }
}
