import DictateCore
import Foundation
import Testing

@Suite("DictationLanguage and Settings")
struct DictationLanguageAndSettingsTests {
    @Test("Parakeet ignores explicit language hint while Whisper models forward supported codes")
    func engineHintRespectsModelCapabilities() throws {
        let parakeetUltra = try #require(SpeechModelCatalog.model(for: "parakeet-ultra"))
        let whisperTurbo = try #require(SpeechModelCatalog.model(for: "whisper-large-v3-turbo"))
        let whisperSmall = try #require(SpeechModelCatalog.model(for: "whisper-small"))

        #expect(
            SpeechModelCatalog.all.map(\.id) == [
                "whisper-large-v3-turbo",
                "parakeet-ultra",
                "whisper-small",
            ]
        )
        #expect(whisperTurbo.strength == .accuracy)
        #expect(parakeetUltra.strength == .speed)
        #expect(whisperSmall.strength == .compact)
        #expect(SpeechModelCatalog.defaultModelID == "whisper-large-v3-turbo")
        #expect(SpeechModelCatalog.recommendedModel.id == "whisper-large-v3-turbo")
        #expect(DictationLanguage.engineHint(for: parakeetUltra, selectedCode: "de") == nil)
        #expect(DictationLanguage.engineHint(for: whisperTurbo, selectedCode: "de") == "de")
        #expect(DictationLanguage.engineHint(for: whisperTurbo, selectedCode: "auto") == nil)
        #expect(DictationLanguage.engineHint(for: whisperTurbo, selectedCode: "invalid-lang") == nil)
        #expect(DictationLanguage.engineHint(for: whisperSmall, selectedCode: "fr") == "fr")
    }

    @Test("Resilient settings decode falls back cleanly on unknown model or invalid enum values")
    func settingsDecodeClampsInvalidValues() throws {
        let json = """
            {
              "selectedModelID": "non-existent-model",
              "languageCode": "not-a-real-lang",
              "shortcutMode": "unknown-mode",
              "silenceAutoStop": 999,
              "modelUnloadDelay": 12345,
              "transcriptHistoryLimit": 7777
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
        #expect(decoded.autoPunctuateSentences == true)
        #expect(decoded.spokenFormattingCommands == true)
        #expect(decoded.appendTrailingSpace == true)
        #expect(decoded.transcriptHistoryLimit == .entries10)
        #expect(decoded.persistRecentTranscripts == false)
    }

    @Test("JSONSettingsStore persists and reloads settings atomically")
    func settingsStoreRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dictate-settings-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = JSONSettingsStore(fileURL: tempDir.appendingPathComponent("settings.json"))
        #expect(store.load() == .default)

        let externalKeyboard = KeyboardDevice(
            name: "NuPhy Air75 V2",
            isBuiltIn: false,
            vendorID: 6_645,
            productID: 12_870,
            transport: "Bluetooth Low Energy"
        )
        let custom = DictationSettings(
            selectedModelID: "whisper-small",
            languageCode: "de",
            shortcutBindings: [
                ShortcutBinding(
                    scope: .anyKeyboard,
                    shortcut: .keyCombo(keyCode: 0x31, modifiers: [.option], keyLabel: "Space")
                ),
                ShortcutBinding(
                    scope: .specific(externalKeyboard),
                    shortcut: .keyCombo(keyCode: 0x4F, modifiers: [], keyLabel: "F18")
                ),
            ],
            shortcutMode: .hold,
            silenceAutoStop: .seconds30,
            modelUnloadDelay: .minutes5,
            playSounds: true,
            removeFillerWords: false,
            autoPunctuateSentences: false,
            spokenFormattingCommands: false,
            appendTrailingSpace: false,
            vocabulary: [VocabularyEntry(spoken: "dictate", replacement: "Dictate")],
            selectedMicrophoneUID: "usb-mic-1",
            launchAtLogin: true,
            transcriptHistoryLimit: .entries100,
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

    @Test("JSONRecentTranscriptStore enforces 0600 permissions, 1,000-item cap, and clear deletes file")
    func recentTranscriptStorePersistenceAndPermissions() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dictate-transcripts-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("recent-transcripts.json")
        let store = JSONRecentTranscriptStore(fileURL: fileURL)
        #expect(store.load().isEmpty)

        let entries = (1...1_005).map { RecentTranscript(text: "Entry \($0)") }
        try store.save(entries)

        let loaded = store.load()
        #expect(loaded.count == TranscriptHistoryLimitOption.maxStoredCount)
        #expect(loaded.first?.text == "Entry 1")
        #expect(loaded.last?.text == "Entry 1000")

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

        // Bare function keys F1-F20 are allowed standalone with clean labels, while arrows/letters are rejected.
        #expect(ShortcutDescriptor.functionKeyLabel(for: 0x7A) == "F1")
        #expect(ShortcutDescriptor.functionKeyLabel(for: 0x4F) == "F18")
        #expect(ShortcutDescriptor.functionKeyLabel(for: 0x5A) == "F20")
        #expect(ShortcutDescriptor.isStandaloneAllowed(keyCode: 0x4F) == true)
        #expect(ShortcutDescriptor.isStandaloneAllowed(keyCode: 0x7E) == false)
        #expect(ShortcutDescriptor.isStandaloneAllowed(keyCode: 0x31) == false)
        #expect(ShortcutDescriptor.keyCombo(keyCode: 0x4F, modifiers: [], keyLabel: "F18").displayString == "F18")
    }

    @Test(
        "Legacy settings JSON with single shortcut migrates to Any Keyboard binding and preserves explicit empty list")
    func legacyShortcutMigrationAndBindingSanitization() throws {
        let legacyJSON = """
            {
              "selectedModelID": "parakeet-ultra",
              "shortcut": {
                "singleModifier": {
                  "_0": "function"
                }
              }
            }
            """
        let legacyData = try #require(legacyJSON.data(using: .utf8))
        let migrated = try JSONDecoder().decode(DictationSettings.self, from: legacyData)
        #expect(migrated.shortcutBindings.count == 1)
        #expect(migrated.shortcutBindings.first?.scope == .anyKeyboard)
        #expect(migrated.shortcutBindings.first?.shortcut == .singleModifier(.function))

        let emptyBindingsJSON = """
            {
              "shortcutBindings": []
            }
            """
        let emptyData = try #require(emptyBindingsJSON.data(using: .utf8))
        let decodedEmpty = try JSONDecoder().decode(DictationSettings.self, from: emptyData)
        #expect(decodedEmpty.shortcutBindings.isEmpty)
        #expect(decodedEmpty.primaryShortcutDisplayString == nil)

        // Sanitization deduplicates identical (scope, shortcut) pairs and drops invalid bare typing keys.
        let builtIn = KeyboardDevice(name: "Apple Internal Keyboard", isBuiltIn: true)
        let sanitized = DictationSettings.sanitizeShortcutBindings([
            ShortcutBinding(scope: .anyKeyboard, shortcut: .singleModifier(.rightOption)),
            ShortcutBinding(scope: .anyKeyboard, shortcut: .singleModifier(.rightOption)),
            ShortcutBinding(scope: .specific(builtIn), shortcut: .singleModifier(.rightOption)),
            ShortcutBinding(scope: .anyKeyboard, shortcut: .keyCombo(keyCode: 0x00, modifiers: [], keyLabel: "A")),
            ShortcutBinding(
                scope: .anyKeyboard, shortcut: .keyCombo(keyCode: 0x4F, modifiers: [.function], keyLabel: "")),
        ])
        #expect(sanitized.count == 3)
        #expect(sanitized[2].shortcut == .keyCombo(keyCode: 0x4F, modifiers: [], keyLabel: "F18"))

        let summarySettings = DictationSettings(shortcutBindings: sanitized)
        #expect(summarySettings.primaryShortcutDisplayString == "Right Option")
    }

    @Test("Primary shortcut prefers connected external keyboard, then Any Keyboard, and returns nil when inactive")
    func primaryShortcutDisplayRespectsConnectedKeyboards() {
        let builtIn = KeyboardDevice(name: "Apple Internal Keyboard", isBuiltIn: true)
        let external = KeyboardDevice(
            name: "NuPhy Air75 V2",
            isBuiltIn: false,
            vendorID: 6_645,
            productID: 12_870
        )
        let unconfiguredExternal = KeyboardDevice(
            name: "USB Keyboard",
            isBuiltIn: false,
            vendorID: 1_234,
            productID: 5_678
        )

        let settings = DictationSettings(shortcutBindings: [
            ShortcutBinding(scope: .anyKeyboard, shortcut: .singleModifier(.rightOption)),
            ShortcutBinding(scope: .specific(builtIn), shortcut: .singleModifier(.function)),
            ShortcutBinding(
                scope: .specific(external), shortcut: .keyCombo(keyCode: 0x4F, modifiers: [], keyLabel: "F18")),
        ])

        #expect(
            settings.primaryShortcutDisplayString(
                connectedKeyboards: [builtIn, external],
                perKeyboardEnabled: true
            ) == "F18"
        )
        #expect(
            settings.primaryShortcutDisplayString(
                connectedKeyboards: [builtIn, unconfiguredExternal],
                perKeyboardEnabled: true
            ) == "Right Option"
        )
        #expect(
            settings.primaryShortcutDisplayString(
                connectedKeyboards: [builtIn],
                perKeyboardEnabled: true
            ) == "Fn / Globe"
        )
        #expect(
            settings.primaryShortcutDisplayString(
                connectedKeyboards: [builtIn, external],
                perKeyboardEnabled: false
            ) == "Right Option"
        )
        #expect(settings.primaryShortcutDisplayString == "Right Option")

        let externalOnly = DictationSettings(shortcutBindings: [
            ShortcutBinding(
                scope: .specific(external),
                shortcut: .keyCombo(keyCode: 0x4F, modifiers: [], keyLabel: "F18")
            )
        ])
        #expect(
            externalOnly.primaryShortcutDisplayString(
                connectedKeyboards: [builtIn],
                perKeyboardEnabled: true
            ) == nil
        )
        #expect(
            externalOnly.primaryShortcutDisplayString(
                connectedKeyboards: [builtIn, external],
                perKeyboardEnabled: false
            ) == nil
        )
    }

    @Test("KeyboardDevice builds stable IDs for built-in and external keyboards")
    func keyboardDeviceStableIdentifiers() {
        let builtInA = KeyboardDevice(name: "Apple Internal Keyboard / Trackpad", isBuiltIn: true)
        let builtInB = KeyboardDevice(name: "Built-in Keyboard", isBuiltIn: true)
        #expect(builtInA.id == KeyboardDevice.builtInID)
        #expect(builtInA.id == builtInB.id)

        let extNoSerialA = KeyboardDevice(
            name: "NuPhy Air75 V2-2",
            isBuiltIn: false,
            vendorID: 6_645,
            productID: 12_870,
            transport: "Bluetooth Low Energy"
        )
        let extNoSerialB = KeyboardDevice(
            name: "NuPhy Air75 V2-2",
            isBuiltIn: false,
            vendorID: 6_645,
            productID: 12_870,
            transport: "USB"
        )
        #expect(extNoSerialA.id == extNoSerialB.id)

        let extSerialA = KeyboardDevice(
            name: "Magic Keyboard",
            isBuiltIn: false,
            vendorID: 76,
            productID: 668,
            serialNumber: "ABC-123"
        )
        let extSerialB = KeyboardDevice(
            name: "Magic Keyboard",
            isBuiltIn: false,
            vendorID: 76,
            productID: 668,
            serialNumber: "XYZ-999"
        )
        #expect(extSerialA.id != extSerialB.id)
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

        let ultraChild = layout.parakeetModelDirectory(for: .ultra)
        try FileManager.default.createDirectory(at: ultraChild, withIntermediateDirectories: true)
        #expect(ultraChild.lastPathComponent == "parakeet-ultra")
        #expect(layout.isContainedModelDirectory(ultraChild) == true)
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

    @Test("Plain vocabulary terms without spoken phrases survive sanitization, JSON decode, and term extraction")
    func plainVocabularyTermsAndRecognitionList() throws {
        let json = """
            {
              "vocabulary": [
                { "replacement": "PostgreSQL" },
                { "spoken": "graph cue el", "replacement": "GraphQL" },
                { "spoken": "", "replacement": "postgresql" },
                { "spoken": "ignored", "replacement": "   " }
              ]
            }
            """
        let data = try #require(json.data(using: .utf8))
        let decoded = try JSONDecoder().decode(DictationSettings.self, from: data)

        #expect(decoded.vocabulary.count == 3)
        #expect(decoded.vocabulary[0].spoken.isEmpty)
        #expect(decoded.vocabulary[0].replacement == "PostgreSQL")
        #expect(decoded.vocabulary[1].spoken == "graph cue el")
        #expect(decoded.vocabulary[1].replacement == "GraphQL")
        #expect(DictationSettings.recognitionTerms(from: decoded.vocabulary) == ["PostgreSQL", "GraphQL"])
    }
}
