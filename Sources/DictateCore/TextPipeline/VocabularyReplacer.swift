import Foundation

public enum VocabularyReplacer {
    /// Applies case-insensitive whole-word/phrase replacements in a single pass, longest spoken phrase first,
    /// so overlapping entries cannot chain or expand exponentially.
    public static func apply(_ entries: [VocabularyEntry], to text: String) -> String {
        guard !entries.isEmpty, !text.isEmpty else {
            return text
        }

        var lookup: [String: String] = [:]
        var uniqueSpoken: [String] = []
        for entry in entries {
            let spoken = entry.spoken.trimmingCharacters(in: .whitespacesAndNewlines)
            let replacement = entry.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !spoken.isEmpty, !replacement.isEmpty else {
                continue
            }
            let key = spoken.lowercased()
            if lookup[key] == nil {
                uniqueSpoken.append(spoken)
            }
            lookup[key] = replacement
        }

        guard !uniqueSpoken.isEmpty else {
            return text
        }

        let sortedSpoken = uniqueSpoken.sorted { lhs, rhs in
            if lhs.count != rhs.count {
                return lhs.count > rhs.count
            }
            return lhs < rhs
        }
        let alternation = sortedSpoken.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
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
}
