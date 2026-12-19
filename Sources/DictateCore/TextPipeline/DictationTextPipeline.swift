import Foundation

public enum DictationTextPipeline {
    /// Applies filler removal, optional spoken formatting, and optional sentence punctuation before
    /// custom vocabulary so exact lowercase terms (for example, "pnpm" or "swiftpm") stay intact.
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

        if settings.spokenFormattingCommands {
            text = SpokenFormattingProcessor.apply(to: text)
        }

        if settings.autoPunctuateSentences {
            text = SentencePunctuationProcessor.apply(
                to: text,
                languages: languages,
                vocabulary: settings.vocabulary
            )
        }

        if !settings.vocabulary.isEmpty {
            text = VocabularyReplacer.apply(settings.vocabulary, to: text)
        }

        return trimOuterHorizontalSpacesPreservingFormatting(text)
    }

    public static func insertionText(
        _ processedText: String,
        settings: DictationSettings
    ) -> String {
        guard !processedText.isEmpty, settings.appendTrailingSpace else {
            return processedText
        }
        if let lastCharacter = processedText.last, lastCharacter.isWhitespace {
            return processedText
        }
        return processedText + " "
    }

    private static func trimOuterHorizontalSpacesPreservingFormatting(_ text: String) -> String {
        var start = text.startIndex
        while start < text.endIndex, text[start] == " " || text[start] == "\t" {
            start = text.index(after: start)
        }
        var end = text.endIndex
        if !endsWithListPrefix(text) {
            while end > start {
                let prev = text.index(before: end)
                guard text[prev] == " " || text[prev] == "\t" else {
                    break
                }
                end = prev
            }
        }
        return String(text[start..<end])
    }

    private static func endsWithListPrefix(_ text: String) -> Bool {
        if text.hasSuffix("- ") {
            return true
        }
        guard text.hasSuffix(". ") else {
            return false
        }
        let beforeDot = text.index(text.endIndex, offsetBy: -2)
        var digitStart = beforeDot
        while digitStart > text.startIndex {
            let prev = text.index(before: digitStart)
            guard text[prev].isNumber else {
                break
            }
            digitStart = prev
        }
        guard digitStart < beforeDot else {
            return false
        }
        return digitStart == text.startIndex || text[text.index(before: digitStart)] == "\n"
    }
}
