import Foundation

public enum DictationTextPipeline {
    /// Applies filler removal first, then custom vocabulary so sentence-start capitalization
    /// cannot alter exact lowercase terms (for example, "pnpm" or "swiftpm").
    public static func process(
        _ rawText: String,
        model: SpeechModelDescriptor,
        settings: DictationSettings
    ) -> String {
        var text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return ""
        }

        let languages = DictationLanguage.postProcessingLanguages(
            for: model,
            selectedCode: settings.languageCode
        )

        if settings.removeFillerWords {
            text = FillerWordFilter.removeFillers(from: text, languages: languages)
        }

        if !settings.vocabulary.isEmpty {
            text = VocabularyReplacer.apply(settings.vocabulary, to: text)
        }

        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
