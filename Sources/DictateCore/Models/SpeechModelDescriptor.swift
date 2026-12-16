import Foundation

public enum SpeechEngineKind: String, Codable, Hashable, Sendable {
    case parakeet
    case whisper
}

public enum ParakeetModelVariant: String, Codable, Hashable, Sendable {
    case v3
    case v2
}

public struct SpeechModelDescriptor: Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let engine: SpeechEngineKind
    public let parakeetVariant: ParakeetModelVariant?
    public let whisperVariant: String?
    public let approximateSizeMB: Int
    public let summary: String
    public let supportedLanguageCodes: [String]
    public let supportsLanguageHint: Bool
    public let isRecommended: Bool

    public init(
        id: String,
        displayName: String,
        engine: SpeechEngineKind,
        parakeetVariant: ParakeetModelVariant? = nil,
        whisperVariant: String? = nil,
        approximateSizeMB: Int,
        summary: String,
        supportedLanguageCodes: [String],
        supportsLanguageHint: Bool,
        isRecommended: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.engine = engine
        self.parakeetVariant = parakeetVariant
        self.whisperVariant = whisperVariant
        self.approximateSizeMB = approximateSizeMB
        self.summary = summary
        self.supportedLanguageCodes = supportedLanguageCodes
        self.supportsLanguageHint = supportsLanguageHint
        self.isRecommended = isRecommended
    }

    public var languageBadge: String {
        if supportedLanguageCodes.count == 1, let code = supportedLanguageCodes.first {
            return DictationLanguage.displayName(for: code)
        }
        return "\(supportedLanguageCodes.count) languages"
    }
}

public enum SpeechModelStatus: Equatable, Sendable {
    case notDownloaded
    case downloading(progress: Double)
    case downloaded
    case loaded
    case failed(String)

    public var isReadyLocally: Bool {
        switch self {
        case .downloaded, .loaded:
            return true
        case .notDownloaded, .downloading, .failed:
            return false
        }
    }

    public var isDownloading: Bool {
        if case .downloading = self {
            return true
        }
        return false
    }
}

public enum SpeechModelCatalog {
    public static let defaultModelID = "parakeet-tdt-v3"

    public static let all: [SpeechModelDescriptor] = [
        SpeechModelDescriptor(
            id: "parakeet-tdt-v3",
            displayName: "Parakeet TDT v3",
            engine: .parakeet,
            parakeetVariant: .v3,
            approximateSizeMB: 480,
            summary: "Fastest multilingual European model on Apple Neural Engine. Auto-detects 25 languages.",
            supportedLanguageCodes: DictationLanguage.parakeetV3Codes,
            supportsLanguageHint: false,
            isRecommended: true
        ),
        SpeechModelDescriptor(
            id: "parakeet-tdt-v2",
            displayName: "Parakeet TDT v2 (English)",
            engine: .parakeet,
            parakeetVariant: .v2,
            approximateSizeMB: 470,
            summary: "Highest English recall on Apple Neural Engine.",
            supportedLanguageCodes: ["en"],
            supportsLanguageHint: false
        ),
        SpeechModelDescriptor(
            id: "whisper-large-v3-turbo",
            displayName: "Whisper Large v3 Turbo",
            engine: .whisper,
            whisperVariant: "large-v3-v20240930_626MB",
            approximateSizeMB: 630,
            summary: "High-accuracy multilingual model covering 99 languages with explicit language selection.",
            supportedLanguageCodes: DictationLanguage.whisperCodes,
            supportsLanguageHint: true
        ),
        SpeechModelDescriptor(
            id: "whisper-small",
            displayName: "Whisper Small",
            engine: .whisper,
            whisperVariant: "small",
            approximateSizeMB: 250,
            summary: "Balanced speed and multilingual accuracy across 99 languages.",
            supportedLanguageCodes: DictationLanguage.whisperCodes,
            supportsLanguageHint: true
        ),
        SpeechModelDescriptor(
            id: "whisper-base",
            displayName: "Whisper Base",
            engine: .whisper,
            whisperVariant: "base",
            approximateSizeMB: 140,
            summary: "Lightweight multilingual model for low disk and memory usage.",
            supportedLanguageCodes: DictationLanguage.whisperCodes,
            supportsLanguageHint: true
        ),
        SpeechModelDescriptor(
            id: "whisper-tiny",
            displayName: "Whisper Tiny",
            engine: .whisper,
            whisperVariant: "tiny",
            approximateSizeMB: 75,
            summary: "Smallest download for quick testing across 99 languages.",
            supportedLanguageCodes: DictationLanguage.whisperCodes,
            supportsLanguageHint: true
        ),
    ]

    public static func model(for id: String) -> SpeechModelDescriptor? {
        all.first { $0.id == id }
    }

    public static var defaultModel: SpeechModelDescriptor {
        all[0]
    }

    public static var recommendedModel: SpeechModelDescriptor {
        all.first { $0.isRecommended } ?? defaultModel
    }
}
