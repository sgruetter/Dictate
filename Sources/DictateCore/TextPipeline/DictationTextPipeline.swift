import Foundation

public struct DictationTextPipelineContext: Equatable, Sendable {
    public let isFinalChunk: Bool
    public let previousCommittedText: String

    public init(isFinalChunk: Bool = true, previousCommittedText: String = "") {
        self.isFinalChunk = isFinalChunk
        self.previousCommittedText = previousCommittedText
    }

    public static let singlePass = DictationTextPipelineContext()

    var continuesOpenSentence: Bool {
        let trimmed = previousCommittedText.trimmingCharacters(in: .whitespaces)
        guard let last = trimmed.last else {
            return false
        }
        if last == "\n" || ".!?".contains(last) {
            return false
        }
        if previousCommittedText.hasSuffix("- ") || previousCommittedText.hasSuffix("\n") {
            return false
        }
        return true
    }
}

public enum DictationTextPipeline {
    /// Applies filler removal, optional spoken formatting, and optional sentence punctuation before
    /// custom vocabulary so exact lowercase terms (for example, "pnpm" or "swiftpm") stay intact.
    public static func process(
        _ rawText: String,
        model: SpeechModelDescriptor,
        settings: DictationSettings,
        context: DictationTextPipelineContext = .singlePass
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
            text = SpokenFormattingProcessor.apply(
                to: text,
                previousCommittedText: context.previousCommittedText,
                capitalizeLeadingText: !context.continuesOpenSentence
            )
        }

        if settings.autoPunctuateSentences {
            text = SentencePunctuationProcessor.apply(
                to: text,
                languages: languages,
                vocabulary: settings.vocabulary,
                finalizeTerminalPunctuation: context.isFinalChunk
            )
        }

        if context.continuesOpenSentence {
            text = lowercaseLeadingContinuationWord(in: text)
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

    /// Formats an incremental chunk so it joins seamlessly onto `previousCommittedText`.
    /// Trailing spaces are deferred until `isFinalChunk` so newlines and mid-session cancels stay clean.
    public static func incrementalInsertionText(
        _ processedChunk: String,
        after previousCommittedText: String,
        settings: DictationSettings,
        isFinalChunk: Bool
    ) -> String {
        guard !processedChunk.isEmpty else {
            guard isFinalChunk,
                settings.appendTrailingSpace,
                let last = previousCommittedText.last,
                !last.isWhitespace
            else {
                return ""
            }
            return " "
        }

        let separator = joinSeparator(between: previousCommittedText, and: processedChunk)
        let joined = separator + processedChunk
        guard isFinalChunk else {
            return joined
        }
        return insertionText(joined, settings: settings)
    }

    public static func joinSeparator(between previous: String, and next: String) -> String {
        guard !previous.isEmpty, !next.isEmpty else {
            return ""
        }
        if next.hasPrefix("\n") {
            return ""
        }
        if let last = previous.last, last == "\n" || last.isWhitespace {
            return ""
        }
        if startsWithListPrefix(next) {
            return "\n"
        }
        if let last = previous.last, "([{“„".contains(last) {
            return ""
        }
        if let first = next.first, ",.;:!?)]}”’".contains(first) {
            return ""
        }
        return " "
    }

    // Unambiguous EN/DE function words that should stay lowercase when continuing an open sentence
    // after a mid-sentence flush, while leaving "I", proper nouns, and German nouns untouched.
    private static let continuationLowercaseWords: Set<String> = [
        "a", "an", "and", "as", "at", "because", "before", "but", "by", "for", "from",
        "he", "if", "in", "into", "is", "it", "of", "on", "or", "she", "so", "that",
        "the", "then", "there", "these", "they", "this", "those", "to", "we", "when",
        "where", "which", "while", "who", "with", "you",
        "aber", "als", "am", "an", "auch", "auf", "aus", "bei", "bis", "da", "dann",
        "das", "dass", "dem", "den", "denn", "der", "des", "die", "durch", "ein", "eine",
        "einem", "einen", "einer", "er", "es", "für", "im", "in", "mit", "nach", "noch",
        "ob", "oder", "sie", "so", "und", "vom", "von", "vor", "weil", "wenn", "wie",
        "wir", "zu", "zum", "zur",
    ]

    private static func lowercaseLeadingContinuationWord(in text: String) -> String {
        guard let first = text.first, first.isUppercase else {
            return text
        }
        var wordEnd = text.startIndex
        while wordEnd < text.endIndex, text[wordEnd].isLetter {
            wordEnd = text.index(after: wordEnd)
        }
        let leadingWord = String(text[text.startIndex..<wordEnd])
        // Preserve ALL-CAPS acronyms (e.g., "API", "SQL") and single-letter "I".
        guard leadingWord.count >= 2,
            leadingWord.dropFirst().allSatisfy(\.isLowercase),
            continuationLowercaseWords.contains(leadingWord.lowercased())
        else {
            return text
        }
        let nextIndex = text.index(after: text.startIndex)
        return first.lowercased() + String(text[nextIndex...])
    }

    private static func startsWithListPrefix(_ text: String) -> Bool {
        if text.hasPrefix("- ") {
            return true
        }
        var index = text.startIndex
        while index < text.endIndex, text[index].isNumber {
            index = text.index(after: index)
        }
        guard index > text.startIndex, index < text.endIndex, text[index] == "." else {
            return false
        }
        let afterDot = text.index(after: index)
        return afterDot < text.endIndex && text[afterDot] == " "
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
