import Foundation

public enum VocabularyReplacer {
    /// Applies case-insensitive whole-word/phrase replacements and canonical casing in a single pass,
    /// longest phrase first, so overlapping entries cannot chain or expand exponentially.
    public static func apply(_ entries: [VocabularyEntry], to text: String) -> String {
        guard !entries.isEmpty, !text.isEmpty else {
            return text
        }

        var lookup: [String: String] = [:]
        var uniqueMatchers: [String] = []
        func register(matcher: String, replacement: String, overwrite: Bool) {
            let key = matcher.lowercased()
            if lookup[key] == nil {
                uniqueMatchers.append(matcher)
                lookup[key] = replacement
            } else if overwrite {
                lookup[key] = replacement
            }
        }

        // Register explicit spoken aliases first so they take priority over implicit canonical casing.
        for entry in entries {
            let spoken = entry.spoken.trimmingCharacters(in: .whitespacesAndNewlines)
            let replacement = entry.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !spoken.isEmpty, !replacement.isEmpty else {
                continue
            }
            register(matcher: spoken, replacement: replacement, overwrite: true)
        }
        for entry in entries {
            let replacement = entry.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !replacement.isEmpty else {
                continue
            }
            register(matcher: replacement, replacement: replacement, overwrite: false)
        }

        guard !uniqueMatchers.isEmpty else {
            return text
        }

        let sortedMatchers = uniqueMatchers.sorted { lhs, rhs in
            if lhs.count != rhs.count {
                return lhs.count > rhs.count
            }
            return lhs < rhs
        }
        let alternation = sortedMatchers.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        let pattern = "(?i)(?<![\\p{L}\\p{N}_])(?:\(alternation))(?![\\p{L}\\p{N}_])"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }

        let matches = regex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text))
        guard !matches.isEmpty else {
            return text
        }

        var output = text
        for match in matches.reversed() {
            guard let range = Range(match.range, in: output) else {
                continue
            }
            let key = output[range].lowercased()
            if let replacement = lookup[key] {
                output.replaceSubrange(range, with: replacement)
            }
        }
        return output
    }

    /// Returns canonical vocabulary terms that appear with exact spelling and whole-term boundaries in `text`.
    public static func matchedTerms(_ entries: [VocabularyEntry], in text: String) -> [String] {
        let terms = DictationSettings.recognitionTerms(from: entries)
        guard !terms.isEmpty, !text.isEmpty else {
            return []
        }

        let sortedTerms = terms.sorted { lhs, rhs in
            if lhs.count != rhs.count {
                return lhs.count > rhs.count
            }
            return lhs < rhs
        }
        let alternation = sortedTerms.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        let pattern = "(?<![\\p{L}\\p{N}_])(?:\(alternation))(?![\\p{L}\\p{N}_])"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return []
        }

        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        var found: Set<String> = []
        for match in regex.matches(in: text, range: fullRange) {
            if let range = Range(match.range, in: text) {
                found.insert(String(text[range]))
            }
        }
        return terms.filter { found.contains($0) }
    }
}
