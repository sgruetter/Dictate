import Foundation

public struct VocabularyEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var spoken: String
    public var replacement: String

    public init(id: UUID = UUID(), spoken: String = "", replacement: String) {
        self.id = id
        self.spoken = spoken
        self.replacement = replacement
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.spoken = try container.decodeIfPresent(String.self, forKey: .spoken) ?? ""
        self.replacement = try container.decode(String.self, forKey: .replacement)
    }
}

public enum SilenceAutoStopOption: Int, CaseIterable, Codable, Hashable, Sendable {
    case off = 0
    case seconds30 = 30
    case seconds60 = 60
    case seconds120 = 120

    public var displayName: String {
        switch self {
        case .off:
            return "Never"
        case .seconds30:
            return "30 seconds"
        case .seconds60:
            return "60 seconds"
        case .seconds120:
            return "2 minutes"
        }
    }

    public var duration: Duration? {
        guard self != .off else {
            return nil
        }
        return .seconds(rawValue)
    }
}

public enum ModelUnloadOption: Int, CaseIterable, Codable, Hashable, Sendable {
    case immediately = 0
    case minutes5 = 5
    case minutes15 = 15
    case minutes60 = 60
    case never = -1

    public var displayName: String {
        switch self {
        case .immediately:
            return "Right after dictation"
        case .minutes5:
            return "After 5 minutes"
        case .minutes15:
            return "After 15 minutes"
        case .minutes60:
            return "After 60 minutes"
        case .never:
            return "Never"
        }
    }

    public var duration: Duration? {
        switch self {
        case .never:
            return nil
        case .immediately:
            return .zero
        case .minutes5, .minutes15, .minutes60:
            return .seconds(rawValue * 60)
        }
    }
}

public enum TranscriptHistoryLimitOption: Int, CaseIterable, Codable, Hashable, Sendable {
    case off = 0
    case entries10 = 10
    case entries25 = 25
    case entries50 = 50
    case entries100 = 100
    case entries500 = 500
    case entries1000 = 1_000

    public static let maxStoredCount = entries1000.rawValue

    public var isEnabled: Bool {
        rawValue > 0
    }

    public var maxCount: Int {
        rawValue
    }

    public var displayName: String {
        switch self {
        case .off:
            return "Off"
        case .entries10:
            return "10 transcripts"
        case .entries25:
            return "25 transcripts"
        case .entries50:
            return "50 transcripts"
        case .entries100:
            return "100 transcripts"
        case .entries500:
            return "500 transcripts"
        case .entries1000:
            return "1,000 transcripts"
        }
    }
}

public struct DictationSettings: Codable, Equatable, Sendable {
    public static let maxVocabularyEntries = 200
    public static let maxVocabularyPhraseLength = 120
    public static let maxShortcutBindings = 50
    public static let defaultShortcutBindings: [ShortcutBinding] = [.defaultAnyKeyboard]

    public var selectedModelID: String
    public var languageCode: String
    public var shortcutBindings: [ShortcutBinding]
    public var shortcutMode: ShortcutTriggerMode
    public var silenceAutoStop: SilenceAutoStopOption
    public var modelUnloadDelay: ModelUnloadOption
    public var playSounds: Bool
    public var removeFillerWords: Bool
    public var autoPunctuateSentences: Bool
    public var spokenFormattingCommands: Bool
    public var appendTrailingSpace: Bool
    public var vocabulary: [VocabularyEntry]
    public var selectedMicrophoneUID: String?
    public var launchAtLogin: Bool
    public var transcriptHistoryLimit: TranscriptHistoryLimitOption
    public var persistRecentTranscripts: Bool

    public init(
        selectedModelID: String = SpeechModelCatalog.defaultModelID,
        languageCode: String = DictationLanguage.autoCode,
        shortcutBindings: [ShortcutBinding] = DictationSettings.defaultShortcutBindings,
        shortcutMode: ShortcutTriggerMode = .auto,
        silenceAutoStop: SilenceAutoStopOption = .seconds60,
        modelUnloadDelay: ModelUnloadOption = .minutes15,
        playSounds: Bool = false,
        removeFillerWords: Bool = true,
        autoPunctuateSentences: Bool = true,
        spokenFormattingCommands: Bool = true,
        appendTrailingSpace: Bool = true,
        vocabulary: [VocabularyEntry] = [],
        selectedMicrophoneUID: String? = nil,
        launchAtLogin: Bool = false,
        transcriptHistoryLimit: TranscriptHistoryLimitOption = .entries10,
        persistRecentTranscripts: Bool = false
    ) {
        let resolvedModel =
            SpeechModelCatalog.model(for: selectedModelID) ?? SpeechModelCatalog.defaultModel
        self.selectedModelID = resolvedModel.id
        self.languageCode = Self.sanitizeLanguageCode(languageCode)
        self.shortcutBindings = Self.sanitizeShortcutBindings(shortcutBindings)
        self.shortcutMode = shortcutMode
        self.silenceAutoStop = silenceAutoStop
        self.modelUnloadDelay = modelUnloadDelay
        self.playSounds = playSounds
        self.removeFillerWords = removeFillerWords
        self.autoPunctuateSentences = autoPunctuateSentences
        self.spokenFormattingCommands = spokenFormattingCommands
        self.appendTrailingSpace = appendTrailingSpace
        self.vocabulary = Self.sanitizeVocabulary(vocabulary)
        self.selectedMicrophoneUID = selectedMicrophoneUID
        self.launchAtLogin = launchAtLogin
        self.transcriptHistoryLimit = transcriptHistoryLimit
        self.persistRecentTranscripts = persistRecentTranscripts
    }

    public static let `default` = DictationSettings()

    public var anyKeyboardBindings: [ShortcutBinding] {
        shortcutBindings.filter { !$0.scope.isSpecific }
    }

    public var keyboardSpecificBindings: [ShortcutBinding] {
        shortcutBindings.filter { $0.scope.isSpecific }
    }

    public var hasKeyboardSpecificShortcuts: Bool {
        shortcutBindings.contains { $0.scope.isSpecific }
    }

    public var primaryShortcutDisplayString: String? {
        primaryShortcutDisplayString(connectedKeyboards: nil, perKeyboardEnabled: true)
    }

    public func primaryShortcutDisplayString(
        connectedKeyboards: [KeyboardDevice]?,
        perKeyboardEnabled: Bool = true
    ) -> String? {
        guard !shortcutBindings.isEmpty else {
            return nil
        }
        guard perKeyboardEnabled else {
            return anyKeyboardBindings.first?.shortcut.displayString
        }
        guard let connectedKeyboards else {
            return (anyKeyboardBindings.first ?? shortcutBindings.first)?.shortcut.displayString
        }

        func firstSpecificShortcut(for keyboards: [KeyboardDevice]) -> String? {
            for keyboard in keyboards {
                if let specific = shortcutBindings.first(where: { $0.scope.keyboardID == keyboard.id }) {
                    return specific.shortcut.displayString
                }
            }
            return nil
        }

        let externalKeyboards = connectedKeyboards.filter { !$0.isBuiltIn }
        let preferredKeyboards = externalKeyboards.isEmpty ? connectedKeyboards : externalKeyboards
        if let preferred = firstSpecificShortcut(for: preferredKeyboards) {
            return preferred
        }
        if let fallback = anyKeyboardBindings.first {
            return fallback.shortcut.displayString
        }
        return firstSpecificShortcut(for: connectedKeyboards)
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case shortcut
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawModelID = try container.decodeIfPresent(String.self, forKey: .selectedModelID)
        let validModelID =
            rawModelID.flatMap { SpeechModelCatalog.model(for: $0)?.id } ?? SpeechModelCatalog.defaultModelID
        let rawLanguage =
            try container.decodeIfPresent(String.self, forKey: .languageCode) ?? DictationLanguage.autoCode

        self.selectedModelID = validModelID
        self.languageCode = Self.sanitizeLanguageCode(rawLanguage)
        if container.contains(.shortcutBindings) {
            let decodedBindings =
                (try? container.decode([ShortcutBinding].self, forKey: .shortcutBindings))
                ?? Self.defaultShortcutBindings
            self.shortcutBindings = Self.sanitizeShortcutBindings(decodedBindings)
        } else {
            let legacyContainer = try decoder.container(keyedBy: LegacyCodingKeys.self)
            if let legacyShortcut = try? legacyContainer.decodeIfPresent(ShortcutDescriptor.self, forKey: .shortcut) {
                let migrated = Self.sanitizeShortcutBindings([
                    ShortcutBinding(
                        id: ShortcutBinding.defaultAnyKeyboard.id,
                        scope: .anyKeyboard,
                        shortcut: legacyShortcut
                    )
                ])
                self.shortcutBindings = migrated.isEmpty ? Self.defaultShortcutBindings : migrated
            } else {
                self.shortcutBindings = Self.defaultShortcutBindings
            }
        }
        self.shortcutMode =
            (try? container.decodeIfPresent(ShortcutTriggerMode.self, forKey: .shortcutMode)) ?? .auto
        self.silenceAutoStop =
            (try? container.decodeIfPresent(SilenceAutoStopOption.self, forKey: .silenceAutoStop)) ?? .seconds60
        self.modelUnloadDelay =
            (try? container.decodeIfPresent(ModelUnloadOption.self, forKey: .modelUnloadDelay)) ?? .minutes15
        self.playSounds = try container.decodeIfPresent(Bool.self, forKey: .playSounds) ?? false
        self.removeFillerWords = try container.decodeIfPresent(Bool.self, forKey: .removeFillerWords) ?? true
        self.autoPunctuateSentences =
            try container.decodeIfPresent(Bool.self, forKey: .autoPunctuateSentences) ?? true
        self.spokenFormattingCommands =
            try container.decodeIfPresent(Bool.self, forKey: .spokenFormattingCommands) ?? true
        self.appendTrailingSpace = try container.decodeIfPresent(Bool.self, forKey: .appendTrailingSpace) ?? true
        let decodedVocabulary = (try? container.decodeIfPresent([VocabularyEntry].self, forKey: .vocabulary)) ?? []
        self.vocabulary = Self.sanitizeVocabulary(decodedVocabulary)
        self.selectedMicrophoneUID = try container.decodeIfPresent(String.self, forKey: .selectedMicrophoneUID)
        self.launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        self.transcriptHistoryLimit =
            (try? container.decodeIfPresent(TranscriptHistoryLimitOption.self, forKey: .transcriptHistoryLimit))
            ?? .entries10
        self.persistRecentTranscripts =
            try container.decodeIfPresent(Bool.self, forKey: .persistRecentTranscripts) ?? false
    }

    public static func sanitizeShortcutBindings(_ bindings: [ShortcutBinding]) -> [ShortcutBinding] {
        struct DedupeKey: Hashable {
            let scopeKey: String
            let shortcut: ShortcutDescriptor
        }
        var seen: Set<DedupeKey> = []
        var sanitized: [ShortcutBinding] = []
        sanitized.reserveCapacity(min(bindings.count, maxShortcutBindings))

        for binding in bindings {
            guard sanitized.count < maxShortcutBindings else {
                break
            }
            let normalizedScope: KeyboardScope
            switch binding.scope {
            case .anyKeyboard:
                normalizedScope = .anyKeyboard
            case .specific(let device):
                normalizedScope = .specific(
                    KeyboardDevice(
                        id: device.id,
                        name: device.name,
                        isBuiltIn: device.isBuiltIn,
                        vendorID: device.vendorID,
                        productID: device.productID,
                        serialNumber: device.serialNumber,
                        transport: device.transport
                    )
                )
            }
            let normalizedShortcut: ShortcutDescriptor
            switch binding.shortcut {
            case .singleModifier(let modifier):
                normalizedShortcut = .singleModifier(modifier)
            case .keyCombo(let keyCode, let modifiers, let keyLabel):
                let adjustedModifiers = ShortcutDescriptor.normalizedModifiers(modifiers, forKeyCode: keyCode)
                if adjustedModifiers.isEmpty, !ShortcutDescriptor.isStandaloneAllowed(keyCode: keyCode) {
                    continue
                }
                let trimmedLabel = keyLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedLabel =
                    trimmedLabel.isEmpty
                    ? (ShortcutDescriptor.functionKeyLabel(for: keyCode) ?? "Key \(keyCode)")
                    : trimmedLabel
                normalizedShortcut = .keyCombo(
                    keyCode: keyCode,
                    modifiers: adjustedModifiers,
                    keyLabel: resolvedLabel
                )
            }

            let dedupeKey = DedupeKey(scopeKey: normalizedScope.matchKey, shortcut: normalizedShortcut)
            guard seen.insert(dedupeKey).inserted else {
                continue
            }
            sanitized.append(
                ShortcutBinding(
                    id: binding.id,
                    scope: normalizedScope,
                    shortcut: normalizedShortcut
                )
            )
        }
        return sanitized
    }

    public static func sanitizeLanguageCode(_ rawCode: String) -> String {
        let trimmed = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed == DictationLanguage.autoCode || DictationLanguage.whisperCodes.contains(trimmed) {
            return trimmed
        }
        return DictationLanguage.autoCode
    }

    public static func sanitizeVocabulary(_ entries: [VocabularyEntry]) -> [VocabularyEntry] {
        var sanitized: [VocabularyEntry] = []
        sanitized.reserveCapacity(min(entries.count, maxVocabularyEntries))
        for entry in entries {
            guard sanitized.count < maxVocabularyEntries else {
                break
            }
            let spoken = String(
                entry.spoken
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .prefix(maxVocabularyPhraseLength)
            )
            let replacement = String(
                entry.replacement
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .prefix(maxVocabularyPhraseLength)
            )
            guard !replacement.isEmpty else {
                continue
            }
            sanitized.append(VocabularyEntry(id: entry.id, spoken: spoken, replacement: replacement))
        }
        return sanitized
    }

    /// Returns unique canonical terms in entry order for speech-engine recognition hints.
    public static func recognitionTerms(from entries: [VocabularyEntry]) -> [String] {
        var seen: Set<String> = []
        var terms: [String] = []
        for entry in entries {
            let term = entry.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty, seen.insert(term.lowercased()).inserted else {
                continue
            }
            terms.append(term)
        }
        return terms
    }
}
