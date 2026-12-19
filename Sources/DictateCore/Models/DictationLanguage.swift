import Foundation

public struct DictationLanguageOption: Identifiable, Hashable, Sendable {
    public let code: String
    public let displayName: String

    public var id: String { code }

    public init(code: String, displayName: String) {
        self.code = code
        self.displayName = displayName
    }
}

public enum DictationLanguage {
    public static let autoCode = "auto"

    // 25 European languages supported by NVIDIA Parakeet TDT v3 and Parakeet Ultra (auto-detected by the model).
    public static let parakeetV3Codes: [String] = [
        "bg", "cs", "da", "de", "el", "en", "es", "et", "fi", "fr",
        "hr", "hu", "it", "lt", "lv", "mt", "nl", "pl", "pt", "ro",
        "ru", "sk", "sl", "sv", "uk",
    ]

    // 14 languages supported by Cohere Transcribe 2.0 Nano (auto-detected or explicitly hinted).
    public static let cohereCodes: [String] = [
        "ar", "de", "el", "en", "es", "fr", "it", "ja", "ko", "nl",
        "pl", "pt", "vi", "zh",
    ]

    // Whisper multilingual ISO-639-1 language codes.
    public static let whisperCodes: [String] = [
        "af", "am", "ar", "as", "az", "ba", "be", "bg", "bn", "bo",
        "br", "bs", "ca", "cs", "cy", "da", "de", "el", "en", "es",
        "et", "eu", "fa", "fi", "fo", "fr", "gl", "gu", "ha", "haw",
        "he", "hi", "hr", "ht", "hu", "hy", "id", "is", "it", "ja",
        "jw", "ka", "kk", "km", "kn", "ko", "la", "lb", "ln", "lo",
        "lt", "lv", "mg", "mi", "mk", "ml", "mn", "mr", "ms", "mt",
        "my", "ne", "nl", "nn", "no", "oc", "pa", "pl", "ps", "pt",
        "ro", "ru", "sa", "sd", "si", "sk", "sl", "sn", "so", "sq",
        "sr", "su", "sv", "sw", "ta", "te", "tg", "th", "tk", "tl",
        "tr", "tt", "uk", "ur", "uz", "vi", "yi", "yo", "zh",
    ]

    public static func displayName(for code: String, locale: Locale = .current) -> String {
        if code == autoCode {
            return "Auto-detect"
        }
        if let localized = locale.localizedString(forLanguageCode: code), !localized.isEmpty {
            return localized.localizedCapitalized
        }
        return code.uppercased()
    }

    public static func selectableOptions(
        for model: SpeechModelDescriptor,
        locale: Locale = .current
    ) -> [DictationLanguageOption] {
        let auto = DictationLanguageOption(code: autoCode, displayName: displayName(for: autoCode, locale: locale))
        let codes = model.supportedLanguageCodes
        let options =
            codes
            .map { code in
                DictationLanguageOption(code: code, displayName: displayName(for: code, locale: locale))
            }
            .sorted { lhs, rhs in
                lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
            }
        return [auto] + options
    }

    /// Returns the explicit language hint to pass to the speech engine, or `nil` for auto-detection.
    public static func engineHint(for model: SpeechModelDescriptor, selectedCode: String) -> String? {
        guard model.supportsLanguageHint else {
            return nil
        }
        guard selectedCode != autoCode else {
            return nil
        }
        guard model.supportedLanguageCodes.contains(selectedCode) else {
            return nil
        }
        return selectedCode
    }

    /// Returns the language codes to inform local text post-processing, or `nil` when unknown.
    public static func postProcessingLanguages(
        for model: SpeechModelDescriptor,
        selectedCode: String
    ) -> [String]? {
        if model.supportedLanguageCodes.count == 1 {
            return model.supportedLanguageCodes
        }
        if let hint = engineHint(for: model, selectedCode: selectedCode) {
            return [hint]
        }
        return nil
    }
}
