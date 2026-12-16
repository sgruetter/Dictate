import Foundation

public struct VocabularyEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var spoken: String
    public var replacement: String

    public init(id: UUID = UUID(), spoken: String, replacement: String) {
        self.id = id
        self.spoken = spoken
        self.replacement = replacement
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

public struct DictationSettings: Codable, Equatable, Sendable {
    public static let maxVocabularyEntries = 200
    public static let maxVocabularyPhraseLength = 120

    public var selectedModelID: String
    public var languageCode: String
    public var shortcut: ShortcutDescriptor
    public var shortcutMode: ShortcutTriggerMode
    public var silenceAutoStop: SilenceAutoStopOption
    public var modelUnloadDelay: ModelUnloadOption
    public var playSounds: Bool
    public var removeFillerWords: Bool
    public var vocabulary: [VocabularyEntry]
    public var selectedMicrophoneUID: String?
    public var launchAtLogin: Bool
    public var persistRecentTranscripts: Bool

    public init(
        selectedModelID: String = SpeechModelCatalog.defaultModelID,
        languageCode: String = DictationLanguage.autoCode,
        shortcut: ShortcutDescriptor = .defaultShortcut,
        shortcutMode: ShortcutTriggerMode = .auto,
        silenceAutoStop: SilenceAutoStopOption = .seconds60,
        modelUnloadDelay: ModelUnloadOption = .minutes15,
        playSounds: Bool = false,
        removeFillerWords: Bool = true,
        vocabulary: [VocabularyEntry] = [],
        selectedMicrophoneUID: String? = nil,
        launchAtLogin: Bool = false,
        persistRecentTranscripts: Bool = false
    ) {
        let resolvedModel =
            SpeechModelCatalog.model(for: selectedModelID) ?? SpeechModelCatalog.defaultModel
        self.selectedModelID = resolvedModel.id
        self.languageCode = Self.sanitizeLanguageCode(languageCode)
        self.shortcut = shortcut
        self.shortcutMode = shortcutMode
        self.silenceAutoStop = silenceAutoStop
        self.modelUnloadDelay = modelUnloadDelay
        self.playSounds = playSounds
        self.removeFillerWords = removeFillerWords
        self.vocabulary = Self.sanitizeVocabulary(vocabulary)
        self.selectedMicrophoneUID = selectedMicrophoneUID
        self.launchAtLogin = launchAtLogin
        self.persistRecentTranscripts = persistRecentTranscripts
    }

    public static let `default` = DictationSettings()

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawModelID = try container.decodeIfPresent(String.self, forKey: .selectedModelID)
        let validModelID =
            rawModelID.flatMap { SpeechModelCatalog.model(for: $0)?.id } ?? SpeechModelCatalog.defaultModelID
        let rawLanguage =
            try container.decodeIfPresent(String.self, forKey: .languageCode) ?? DictationLanguage.autoCode

        self.selectedModelID = validModelID
        self.languageCode = Self.sanitizeLanguageCode(rawLanguage)
        self.shortcut =
            (try? container.decodeIfPresent(ShortcutDescriptor.self, forKey: .shortcut)) ?? .defaultShortcut
        self.shortcutMode =
            (try? container.decodeIfPresent(ShortcutTriggerMode.self, forKey: .shortcutMode)) ?? .auto
        self.silenceAutoStop =
            (try? container.decodeIfPresent(SilenceAutoStopOption.self, forKey: .silenceAutoStop)) ?? .seconds60
        self.modelUnloadDelay =
            (try? container.decodeIfPresent(ModelUnloadOption.self, forKey: .modelUnloadDelay)) ?? .minutes15
        self.playSounds = try container.decodeIfPresent(Bool.self, forKey: .playSounds) ?? false
        self.removeFillerWords = try container.decodeIfPresent(Bool.self, forKey: .removeFillerWords) ?? true
        let decodedVocabulary = (try? container.decodeIfPresent([VocabularyEntry].self, forKey: .vocabulary)) ?? []
        self.vocabulary = Self.sanitizeVocabulary(decodedVocabulary)
        self.selectedMicrophoneUID = try container.decodeIfPresent(String.self, forKey: .selectedMicrophoneUID)
        self.launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        self.persistRecentTranscripts =
            try container.decodeIfPresent(Bool.self, forKey: .persistRecentTranscripts) ?? false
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
            guard !spoken.isEmpty, !replacement.isEmpty else {
                continue
            }
            sanitized.append(VocabularyEntry(id: entry.id, spoken: spoken, replacement: replacement))
        }
        return sanitized
    }
}
