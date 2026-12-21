import Foundation

public enum SentencePunctuationProcessor {
    private static let closingWrappers: Set<Character> = ["\"", "'", "”", "’", ")", "]", "»", "«"]
    private static let terminalPunctuation: Set<Character> = [".", "?", "!", ":", ";", "…"]
    private static let openTrailingPunctuation: Set<Character> = ["(", "[", "{", "-", "–", "—", "/", ","]

    private static let leadingDiscourseWithComma: Set<String> = [
        "actually", "also", "anyway", "basically", "by the way", "hey", "honestly",
        "listen", "look", "ok", "okay", "please", "quick question", "so", "sorry",
        "wait", "well", "and", "but", "or",
        "übrigens", "eigentlich", "warte", "moment", "sag mal", "und", "aber", "oder",
    ]

    private static let leadingConjunctionsWithoutComma: Set<String> = [
        "and", "but", "so", "or", "then", "und", "aber", "oder",
    ]

    private static let englishTagQuestions: [String] = [
        "isn't it", "aren't they", "aren't you", "aren't we",
        "don't you", "don't we", "don't they", "doesn't it", "didn't it", "didn't you", "didn't we",
        "can't we", "can't you", "can't it", "won't it", "won't you",
        "wouldn't it", "wouldn't you", "shouldn't we", "shouldn't it",
        "haven't you", "haven't we", "hasn't it",
        "is it", "are they", "are you", "do you", "does it",
        "right", "not",
    ]

    private static let germanTagQuestions: [String] = [
        "nicht wahr", "stimmt's", "stimmts", "oder nicht", "oder", "gell",
    ]

    // Auxiliaries that can also open imperatives ("Do this", "Have a look") require a personal pronoun subject.
    private static let englishPronounOnlyAuxiliaries: Set<String> = [
        "do", "don't", "have", "haven't", "may",
    ]

    private static let englishPersonalPronouns: Set<String> = [
        "i", "you", "we", "they",
    ]

    private static let englishInvertedAuxiliaries: Set<String> = [
        "am", "is", "are", "was", "were",
        "does", "did", "can", "could", "will", "would", "shall", "should", "might", "has", "had",
        "isn't", "aren't", "wasn't", "weren't",
        "doesn't", "didn't", "can't", "couldn't", "won't", "wouldn't", "shouldn't", "hasn't", "hadn't",
    ]

    private static let englishQuestionSubjects: Set<String> = [
        "i", "you", "we", "they", "he", "she", "it",
        "this", "that", "these", "those", "there",
        "anyone", "anybody", "someone", "somebody", "everyone", "everybody",
        "anything", "something", "nothing", "nobody",
        "the", "a", "an", "my", "our", "your", "his", "her", "its", "their",
        "any", "some", "all", "both", "one", "either", "neither",
    ]

    // Common words immediately following subject-dropped modals ("Should be fine", "Could work", "Doesn't matter").
    private static let englishEllipsisNonSubjects: Set<String> = [
        "be", "been", "being", "have", "do", "go", "goes", "get", "gets",
        "make", "makes", "take", "takes", "work", "works", "worked",
        "matter", "matters", "help", "helps", "seem", "seems", "look", "looks",
        "feel", "feels", "sound", "sounds", "mean", "means", "come", "comes",
        "wait", "know", "think", "want", "need", "like", "love", "try", "use",
        "not", "also", "just", "still", "probably", "maybe", "actually", "already",
        "fine", "good", "great", "nice", "bad", "okay", "ok", "true", "false",
        "right", "wrong", "possible", "better", "worse", "easy", "hard", "ready", "done",
    ]

    private static let englishWhContractions: Set<String> = [
        "what's", "who's", "where's", "when's", "why's", "how's",
    ]

    private static let englishWhWords: Set<String> = [
        "what", "who", "where", "when", "why", "how", "which", "whose",
    ]

    private static let englishWhAuxiliaries: Set<String> = englishInvertedAuxiliaries.union([
        "do", "don't", "have", "haven't", "may",
    ])

    private static let englishHowModifiers: Set<String> = [
        "many", "much", "long", "far", "often", "fast", "soon", "big", "old", "well", "come",
    ]

    private static let englishPronouns: Set<String> = [
        "i", "you", "we", "they", "he", "she", "it", "there",
    ]

    private static let germanWWords: Set<String> = [
        "wer", "was", "wo", "woher", "wohin", "wann", "warum", "wieso", "weshalb",
        "wie", "welche", "welcher", "welches", "welchen", "welchem",
    ]

    private static let germanQuestionVerbs: Set<String> = [
        "ist", "sind", "war", "waren", "bist", "seid",
        "wird", "werden", "wirst", "würde", "würden", "würdest",
        "hat", "haben", "hast", "habt", "hatte", "hatten",
        "kann", "können", "kannst", "könnt", "könnte", "könnten",
        "soll", "sollen", "sollst", "sollte", "sollten",
        "muss", "müssen", "musst", "müsste", "müssten",
        "will", "wollen", "willst", "darf", "dürfen", "darfst",
        "geht", "gibt", "macht", "machen", "funktioniert", "funktionieren",
        "heisst", "heißt", "bedeutet", "kostet", "dauert", "kommt", "liegt", "steht",
        "bleibt", "braucht", "brauchen", "brauchst", "sieht", "weißt", "weisst",
        "kennst", "meinst", "glaubst", "denkst", "passt", "stimmt",
    ]

    private static let germanV1Subjects: Set<String> = [
        "ich", "du", "er", "sie", "es", "wir", "ihr", "man", "das", "dies", "jemand",
    ]

    private static let germanHowModifiers: Set<String> = [
        "viel", "viele", "lange", "oft", "weit", "schnell", "alt", "gross", "groß", "gut",
    ]

    // Common English and German abbreviations whose trailing period is not a sentence boundary.
    private static let nonTerminalAbbreviations: Set<String> = [
        "dr", "mr", "mrs", "ms", "prof", "sr", "jr", "st", "vs", "etc",
        "inc", "ltd", "co", "corp", "dept", "fig", "no", "nr", "vol", "approx",
        "ca", "bzw", "usw", "vgl", "abb", "abs", "tel", "str",
        "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec", "dez", "okt", "mär",
    ]

    private static let sentenceBoundaryRegex = try? NSRegularExpression(pattern: "([.!?])(?=\\s+|$)")

    public static func apply(
        to text: String,
        languages: [String]? = nil,
        vocabulary: [VocabularyEntry] = [],
        finalizeTerminalPunctuation: Bool = true
    ) -> String {
        guard !text.isEmpty else {
            return text
        }

        let allowEnglish = supportsLanguage("en", in: languages)
        let allowGerman = supportsLanguage("de", in: languages)
        let standaloneVocabulary = Set(
            DictationSettings.recognitionTerms(from: vocabulary).map { $0.lowercased() }
        )

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var processedLines: [String] = []
        processedLines.reserveCapacity(lines.count)

        for (index, rawLine) in lines.enumerated() {
            let line = String(rawLine)
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else {
                processedLines.append(line)
                continue
            }
            let isLastLine = index == lines.count - 1
            processedLines.append(
                processLine(
                    line,
                    allowEnglish: allowEnglish,
                    allowGerman: allowGerman,
                    standaloneVocabulary: standaloneVocabulary,
                    finalizeTerminalPunctuation: finalizeTerminalPunctuation || !isLastLine
                )
            )
        }

        return processedLines.joined(separator: "\n")
    }

    /// Returns `true` when `token` terminates a sentence rather than an abbreviation, initial,
    /// decimal, or ellipsis.
    public static func isSentenceTerminatingToken(_ token: String) -> Bool {
        let trimmed = stripTrailingWrappers(token.trimmingCharacters(in: .whitespacesAndNewlines))
        guard let lastChar = trimmed.last else {
            return false
        }
        if lastChar == "!" || lastChar == "?" {
            return true
        }
        guard lastChar == "." else {
            return false
        }
        if trimmed.hasSuffix("..") {
            return false
        }
        let body = trimmed.dropLast()
        guard !body.isEmpty else {
            return false
        }
        // Reject numbered list markers ("1.") and decimals ("3.14.").
        if body.allSatisfy(\.isNumber) {
            return false
        }
        var letterStart = body.endIndex
        while letterStart > body.startIndex {
            let prev = body.index(before: letterStart)
            guard body[prev].isLetter else {
                break
            }
            letterStart = prev
        }
        let trailingLetters = body[letterStart..<body.endIndex]
        guard !trailingLetters.isEmpty else {
            return false
        }
        if trailingLetters.count == 1 {
            return false
        }
        return !nonTerminalAbbreviations.contains(trailingLetters.lowercased())
    }

    private static func processLine(
        _ line: String,
        allowEnglish: Bool,
        allowGerman: Bool,
        standaloneVocabulary: Set<String>,
        finalizeTerminalPunctuation: Bool
    ) -> String {
        let listContentStart = listItemContentStart(in: line)
        let isListItem = listContentStart != nil
        let contentStart = listContentStart ?? line.startIndex
        let prefix = String(line[..<contentStart])
        let content = String(line[contentStart...])

        let trimmedContent = content.trimmingCharacters(in: .whitespaces)
        guard !trimmedContent.isEmpty else {
            return line
        }

        var updated = repairQuestionPeriods(
            in: content,
            allowEnglish: allowEnglish,
            allowGerman: allowGerman
        )

        // Append terminal punctuation only on the final unterminated segment when it is a prose clause.
        if finalizeTerminalPunctuation, !endsWithTerminalOrOpenPunctuation(updated) {
            let trailingSegment = lastSentenceSegment(in: updated)
            if isLikelyQuestion(trailingSegment, allowEnglish: allowEnglish, allowGerman: allowGerman) {
                updated = appendTerminal("?", to: updated)
            } else if !isListItem,
                shouldAppendPeriod(
                    trailingSegment,
                    fullLine: trimmedContent,
                    standaloneVocabulary: standaloneVocabulary
                )
            {
                updated = appendTerminal(".", to: updated)
            }
        }

        return prefix + updated
    }

    private static func listItemContentStart(in line: String) -> String.Index? {
        if line.hasPrefix("- ") {
            return line.index(line.startIndex, offsetBy: 2)
        }
        var index = line.startIndex
        while index < line.endIndex, line[index].isNumber {
            index = line.index(after: index)
        }
        guard index > line.startIndex, index < line.endIndex, line[index] == "." else {
            return nil
        }
        let afterDot = line.index(after: index)
        guard afterDot < line.endIndex, line[afterDot] == " " else {
            return nil
        }
        return line.index(after: afterDot)
    }

    private static func repairQuestionPeriods(
        in text: String,
        allowEnglish: Bool,
        allowGerman: Bool
    ) -> String {
        guard let regex = sentenceBoundaryRegex else {
            return text
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else {
            return text
        }

        var replacements: [Range<String.Index>] = []
        var segmentStart = text.startIndex

        for match in matches {
            guard let punctRange = Range(match.range(at: 1), in: text) else {
                continue
            }
            let punctuation = text[punctRange]
            if punctuation == ".",
                isEllipsis(at: punctRange.lowerBound, in: text)
                    || isAbbreviationPeriod(at: punctRange.lowerBound, in: text)
            {
                continue
            }
            let segment = String(text[segmentStart..<punctRange.lowerBound])
            if punctuation == ".",
                isLikelyQuestion(segment, allowEnglish: allowEnglish, allowGerman: allowGerman)
            {
                replacements.append(punctRange)
            }
            segmentStart = punctRange.upperBound
        }

        guard !replacements.isEmpty else {
            return text
        }

        var output = text
        for range in replacements.reversed() {
            output.replaceSubrange(range, with: "?")
        }
        return output
    }

    private static func isEllipsis(at index: String.Index, in text: String) -> Bool {
        if index > text.startIndex, text[text.index(before: index)] == "." {
            return true
        }
        let next = text.index(after: index)
        if next < text.endIndex, text[next] == "." {
            return true
        }
        return false
    }

    private static func isAbbreviationPeriod(at index: String.Index, in text: String) -> Bool {
        // Keep genuine end-of-line periods eligible for sentence termination when no further text follows.
        let afterDot = text.index(after: index)
        guard afterDot < text.endIndex else {
            return false
        }
        var wordStart = index
        while wordStart > text.startIndex {
            let prev = text.index(before: wordStart)
            guard text[prev].isLetter else {
                break
            }
            wordStart = prev
        }
        guard wordStart < index else {
            return false
        }
        let word = text[wordStart..<index]
        // Single-letter abbreviations and initials ("e.g.", "z.B.", "a.m.", "J. Smith").
        if word.count == 1 {
            return true
        }
        return nonTerminalAbbreviations.contains(word.lowercased())
    }

    private static func lastSentenceSegment(in text: String) -> String {
        guard let regex = sentenceBoundaryRegex else {
            return text
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        for match in matches.reversed() {
            guard let range = Range(match.range(at: 1), in: text) else {
                continue
            }
            if text[range] == ".",
                isEllipsis(at: range.lowerBound, in: text) || isAbbreviationPeriod(at: range.lowerBound, in: text)
            {
                continue
            }
            return String(text[range.upperBound...])
        }
        return text
    }

    private static func endsWithTerminalOrOpenPunctuation(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            return true
        }
        var index = trimmed.index(before: trimmed.endIndex)
        while closingWrappers.contains(trimmed[index]), index > trimmed.startIndex {
            index = trimmed.index(before: index)
        }
        let lastSignificant = trimmed[index]
        return terminalPunctuation.contains(lastSignificant) || openTrailingPunctuation.contains(lastSignificant)
    }

    private static func appendTerminal(_ punctuation: String, to text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            return text
        }
        return trimmed + punctuation
    }

    private static func shouldAppendPeriod(
        _ segment: String,
        fullLine: String,
        standaloneVocabulary: Set<String>
    ) -> Bool {
        let trimmedSegment = segment.trimmingCharacters(in: .whitespaces)
        guard !trimmedSegment.isEmpty else {
            return false
        }
        if standaloneVocabulary.contains(fullLine.lowercased()) {
            return false
        }
        let words = trimmedSegment.split(whereSeparator: \.isWhitespace)
        guard words.count >= 2 else {
            return false
        }
        if let lastWord = words.last {
            let lower = lastWord.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("/") {
                return false
            }
        }
        return true
    }

    static func isLikelyQuestion(
        _ rawSegment: String,
        allowEnglish: Bool,
        allowGerman: Bool
    ) -> Bool {
        let trimmed = stripLeadingWrappers(rawSegment.trimmingCharacters(in: .whitespaces))
        guard !trimmed.isEmpty else {
            return false
        }

        if hasTagQuestion(trimmed, allowEnglish: allowEnglish, allowGerman: allowGerman) {
            return true
        }

        let clause = stripLeadingDiscourse(trimmed)
        let tokens = tokenizeWords(clause)
        guard tokens.count >= 2 else {
            return false
        }

        if allowEnglish, isEnglishQuestion(tokens) {
            return true
        }
        if allowGerman, isGermanQuestion(tokens) {
            return true
        }
        return false
    }

    private static func hasTagQuestion(_ text: String, allowEnglish: Bool, allowGerman: Bool) -> Bool {
        let lower = stripTrailingWrappers(text).lowercased()
        if allowEnglish {
            for tag in englishTagQuestions where lower.hasSuffix(", \(tag)") {
                return true
            }
        }
        if allowGerman {
            for tag in germanTagQuestions where lower.hasSuffix(", \(tag)") {
                return true
            }
        }
        return false
    }

    private static func isEnglishQuestion(_ tokens: [String]) -> Bool {
        let first = tokens[0]
        let second = tokens[1]

        if englishWhContractions.contains(first) {
            return true
        }

        if englishPronounOnlyAuxiliaries.contains(first) {
            return englishPersonalPronouns.contains(second)
        }

        if englishInvertedAuxiliaries.contains(first) {
            if englishQuestionSubjects.contains(second) {
                return true
            }
            if first == "will" || first == "might" {
                return false
            }
            return tokens.count >= 3 && !englishEllipsisNonSubjects.contains(second)
        }

        if englishWhWords.contains(first) {
            if first == "what" || first == "how", second == "about" {
                return true
            }
            if englishWhAuxiliaries.contains(second) {
                return true
            }
            if tokens.count >= 3 {
                let third = tokens[2]
                if first == "how", englishHowModifiers.contains(second) {
                    return englishWhAuxiliaries.contains(third)
                        || (tokens.count >= 4 && englishWhAuxiliaries.contains(tokens[3]))
                }
                if first == "which" || first == "whose" || first == "what",
                    !englishPronouns.contains(second),
                    second != "a",
                    second != "an"
                {
                    return englishWhAuxiliaries.contains(third)
                        || (tokens.count >= 4 && englishWhAuxiliaries.contains(tokens[3]))
                }
            }
        }

        return false
    }

    private static func isGermanQuestion(_ tokens: [String]) -> Bool {
        let first = tokens[0]
        let second = tokens[1]

        if germanQuestionVerbs.contains(first), germanV1Subjects.contains(second) {
            return true
        }

        if germanWWords.contains(first) {
            if germanQuestionVerbs.contains(second) {
                return true
            }
            if tokens.count >= 3 {
                let third = tokens[2]
                if first == "wie", germanHowModifiers.contains(second) {
                    return germanQuestionVerbs.contains(third)
                        || (tokens.count >= 4 && germanQuestionVerbs.contains(tokens[3]))
                }
                if first.hasPrefix("welch"), germanQuestionVerbs.contains(third) {
                    return true
                }
            }
        }

        return false
    }

    private static func stripLeadingWrappers(_ text: String) -> String {
        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            guard
                char == "\"" || char == "'" || char == "“" || char == "„" || char == "(" || char == "[" || char == "«"
                    || char.isWhitespace
            else {
                break
            }
            index = text.index(after: index)
        }
        return String(text[index...])
    }

    private static func stripTrailingWrappers(_ text: String) -> String {
        var end = text.endIndex
        while end > text.startIndex {
            let prev = text.index(before: end)
            guard closingWrappers.contains(text[prev]) || text[prev].isWhitespace else {
                break
            }
            end = prev
        }
        return String(text[..<end])
    }

    private static func stripLeadingDiscourse(_ text: String) -> String {
        var current = text
        for _ in 0..<2 {
            let lower = current.lowercased()
            var stripped = false
            for marker in leadingDiscourseWithComma {
                let prefix = marker + ","
                if lower.hasPrefix(prefix) {
                    let dropIndex = current.index(current.startIndex, offsetBy: prefix.count)
                    current = current[dropIndex...].trimmingCharacters(in: .whitespaces)
                    stripped = true
                    break
                }
            }
            if stripped {
                continue
            }
            for conjunction in leadingConjunctionsWithoutComma {
                let prefix = conjunction + " "
                if lower.hasPrefix(prefix) {
                    let dropIndex = current.index(current.startIndex, offsetBy: prefix.count)
                    current = current[dropIndex...].trimmingCharacters(in: .whitespaces)
                    stripped = true
                    break
                }
            }
            if !stripped {
                break
            }
        }
        return current
    }

    private static func tokenizeWords(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""

        for char in text {
            if char.isLetter || char.isNumber || char == "'" || char == "’" {
                let normalized: Character = char == "’" ? "'" : char
                current.append(normalized)
            } else if !current.isEmpty {
                tokens.append(current.lowercased())
                current.removeAll(keepingCapacity: true)
            }
        }
        if !current.isEmpty {
            tokens.append(current.lowercased())
        }
        return tokens
    }

    private static func supportsLanguage(_ target: String, in languages: [String]?) -> Bool {
        guard let languages, !languages.isEmpty else {
            return true
        }
        return languages.contains { $0.lowercased() == target }
    }
}
