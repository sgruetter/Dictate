import Foundation

public enum FillerWordFilter {
    // Only strip "um" and "er" when English is explicitly active; both are real words in German/Dutch/Nordic/Portuguese.
    private static let englishOnlyFillers = ["um", "er"]
    private static let languageAgnosticFillers = ["umm", "uh", "uhh", "uh-huh", "erm", "hmm", "hm", "äh", "ähm", "euh"]
    private static let englishFillers = englishOnlyFillers + ["umm", "uh", "uhh", "uh-huh", "erm", "hmm", "hm"]
    private static let germanFillers = ["äh", "ähm", "hm", "hmm"]
    private static let frenchFillers = ["euh", "heu", "hm", "hmm"]

    // Function words and pronouns where immediate whitespace-only repetition ("I I", "the the", "wir wir")
    // is almost always a speech stutter rather than intentional emphasis or valid grammar ("that that", "had had", "die die").
    private static let englishStutterWords: Set<String> = [
        "i", "we", "you", "he", "she", "it", "they",
        "the", "a", "an",
        "to", "of", "in", "on", "at", "for", "with", "from", "by", "as",
        "and", "or", "but", "if",
        "is", "are", "was", "were", "be",
        "can", "could", "would", "should", "will", "do", "does", "did", "have", "has",
        "my", "our", "your", "this", "these", "those",
    ]
    private static let germanStutterWords: Set<String> = [
        "ich", "wir", "du", "er", "sie", "es", "ihr",
        "ein", "eine", "einen", "einem", "einer",
        "und", "oder", "aber",
        "zu", "in", "im", "an", "am", "auf", "für", "mit", "von", "bei", "aus",
        "ist", "sind", "war", "kann", "können", "wird", "werden", "hat", "haben",
        "nicht", "auch", "noch", "schon",
    ]
    private static let duplicateWordRegex = try? NSRegularExpression(
        pattern: "(?i)(?<![\\p{L}\\p{N}_\\-–—])([\\p{L}]+)([ \\t]+)(\\1)(?![\\p{L}\\p{N}_\\-–—])"
    )

    public static func removeFillers(from text: String, languages: [String]? = nil) -> String {
        let fillers = activeFillers(for: languages)
        guard !fillers.isEmpty, !text.isEmpty else {
            return text
        }

        let escaped = fillers.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        // Match standalone filler words with optional trailing comma or ellipsis.
        let pattern = "(?i)(?:(?<=^)|(?<=[\\s(\\[—–-]))(?:\(escaped))(?=[\\s,.;:!?…\\)\\]—–-]|$)(?:,|\\.{3}|…)?"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }

        let hadLeadingUppercase = startsWithUppercaseLetter(text)
        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        var cleaned = regex.stringByReplacingMatches(in: text, range: fullRange, withTemplate: "")

        // Collapse horizontal spaces while preserving intentional line breaks.
        cleaned = replaceRegex("[ \\t]{2,}", in: cleaned, with: " ")
        cleaned = replaceRegex("\\n[ \\t]+", in: cleaned, with: "\n")
        cleaned = replaceRegex("[ \\t]+([,.;:!?])", in: cleaned, with: "$1")
        // Remove orphaned sentence punctuation left when an entire sentence was a filler (e.g. "Hello. Um.").
        cleaned = replaceRegex("([.!?])[ \\t]*[.!?]+", in: cleaned, with: "$1")
        cleaned = replaceRegex("^[,.;:\\s]+", in: cleaned, with: "")
        cleaned = replaceRegex("([.!?][ \\t]+)[,;:\\s]+", in: cleaned, with: "$1")
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        // Restore sentence-start capitalization when a leading capitalized filler was stripped.
        if hadLeadingUppercase, let first = cleaned.first, first.isLowercase {
            cleaned = String(first).uppercased() + cleaned.dropFirst()
        }

        cleaned = removeStutteredFunctionWords(from: cleaned, languages: languages)
        cleaned = capitalizeAfterSentenceBoundary(cleaned)
        return cleaned
    }

    private static func removeStutteredFunctionWords(from text: String, languages: [String]?) -> String {
        guard let regex = duplicateWordRegex, !text.isEmpty else {
            return text
        }
        let stutterWords = activeStutterWords(for: languages)
        guard !stutterWords.isEmpty else {
            return text
        }

        var current = text
        // Loop up to 3 passes to collapse triple stutters ("I I I think") deterministically.
        for _ in 0..<3 {
            let nsCurrent = current as NSString
            let matches = regex.matches(in: current, range: NSRange(location: 0, length: nsCurrent.length))
            var changed = false
            var output = current
            for match in matches.reversed() {
                guard let firstRange = Range(match.range(at: 1), in: output),
                    let secondWordRange = Range(match.range(at: 3), in: output),
                    let fullRange = Range(match.range, in: output)
                else {
                    continue
                }
                let word = output[firstRange].lowercased()
                guard stutterWords.contains(word) else {
                    continue
                }
                let firstWord = String(output[firstRange])
                let secondWord = String(output[secondWordRange])
                // Preserve uppercase from the first occurrence when removing the duplicate.
                let replacement =
                    firstWord.first?.isUppercase == true ? firstWord : secondWord
                output.replaceSubrange(fullRange, with: replacement)
                changed = true
            }
            current = output
            if !changed {
                break
            }
        }
        return current
    }

    private static func activeStutterWords(for languages: [String]?) -> Set<String> {
        guard let languages, !languages.isEmpty else {
            return englishStutterWords.union(germanStutterWords)
        }
        var combined: Set<String> = []
        for code in languages {
            switch code.lowercased() {
            case "en":
                combined.formUnion(englishStutterWords)
            case "de":
                combined.formUnion(germanStutterWords)
            default:
                break
            }
        }
        return combined
    }

    private static func activeFillers(for languages: [String]?) -> [String] {
        guard let languages, !languages.isEmpty else {
            return languageAgnosticFillers.sorted { $0.count > $1.count }
        }
        if languages.count == 1, languages[0].lowercased() == "en" {
            return englishFillers.sorted { $0.count > $1.count }
        }
        var combined: Set<String> = []
        for code in languages {
            switch code.lowercased() {
            case "en":
                combined.formUnion(englishOnlyFillers)
                combined.formUnion(["umm", "uh", "uhh", "uh-huh", "erm", "hmm", "hm"])
            case "de":
                combined.formUnion(germanFillers)
            case "fr":
                combined.formUnion(frenchFillers)
            default:
                combined.formUnion(["uh", "uhh", "umm", "hmm"])
            }
        }
        return combined.sorted { $0.count > $1.count }
    }

    private static func startsWithUppercaseLetter(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else {
            return false
        }
        return first.isUppercase
    }

    private static func replaceRegex(_ pattern: String, in input: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return input
        }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, range: range, withTemplate: template)
    }

    private static func capitalizeAfterSentenceBoundary(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "([.!?]\\s+)([\\p{Ll}])") else {
            return text
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else {
            return text
        }
        var output = text
        for match in matches.reversed() {
            guard let letterRange = Range(match.range(at: 2), in: output) else {
                continue
            }
            output.replaceSubrange(letterRange, with: output[letterRange].uppercased())
        }
        return output
    }
}
