import Foundation

public enum SpokenFormattingProcessor {
    private enum CommandKind {
        case newParagraph
        case newLine
        case bulletPoint
        case numberedNext
    }

    private enum PunctuationPlacement {
        case attachLeft
        case attachRight
        case attachBoth
        case spacedBoth
        case tightBeforeWord
    }

    private struct CommandRule {
        let phrase: String
        let kind: CommandKind
    }

    private struct PunctuationRule {
        let phrase: String
        let symbol: String
        let placement: PunctuationPlacement
    }

    // Longest phrases first so alternation prefers more specific multi-word cues.
    private static let commandRules: [CommandRule] = [
        CommandRule(phrase: "aufzählungspunkt", kind: .bulletPoint),
        CommandRule(phrase: "nummerierter punkt", kind: .numberedNext),
        CommandRule(phrase: "nächster stichpunkt", kind: .bulletPoint),
        CommandRule(phrase: "neuer stichpunkt", kind: .bulletPoint),
        CommandRule(phrase: "nächster absatz", kind: .newParagraph),
        CommandRule(phrase: "neuer absatz", kind: .newParagraph),
        CommandRule(phrase: "next paragraph", kind: .newParagraph),
        CommandRule(phrase: "new paragraph", kind: .newParagraph),
        CommandRule(phrase: "numbered point", kind: .numberedNext),
        CommandRule(phrase: "numbered item", kind: .numberedNext),
        CommandRule(phrase: "zeilenumbruch", kind: .newLine),
        CommandRule(phrase: "nächste zeile", kind: .newLine),
        CommandRule(phrase: "neue zeile", kind: .newLine),
        CommandRule(phrase: "bullet point", kind: .bulletPoint),
        CommandRule(phrase: "next bullet", kind: .bulletPoint),
        CommandRule(phrase: "new bullet", kind: .bulletPoint),
        CommandRule(phrase: "next number", kind: .numberedNext),
        CommandRule(phrase: "line break", kind: .newLine),
        CommandRule(phrase: "next line", kind: .newLine),
        CommandRule(phrase: "new line", kind: .newLine),
    ]

    // Unambiguous Apple Dictation (EN + DE) punctuation, bracket, quote, and symbol cues.
    // Deliberately excludes high-collision prose words like bare "period", "point", "dash", or "quote".
    private static let punctuationRules: [PunctuationRule] = [
        PunctuationRule(phrase: "umgekehrter schrägstrich", symbol: "\\", placement: .attachBoth),
        PunctuationRule(phrase: "rechte geschweifte klammer", symbol: "}", placement: .attachLeft),
        PunctuationRule(phrase: "linke geschweifte klammer", symbol: "{", placement: .attachRight),
        PunctuationRule(phrase: "geschweifte klammer auf", symbol: "{", placement: .attachRight),
        PunctuationRule(phrase: "geschweifte klammer zu", symbol: "}", placement: .attachLeft),
        PunctuationRule(phrase: "anführungszeichen unten", symbol: "\"", placement: .attachRight),
        PunctuationRule(phrase: "anführungszeichen oben", symbol: "\"", placement: .attachLeft),
        PunctuationRule(phrase: "anführungszeichen auf", symbol: "\"", placement: .attachRight),
        PunctuationRule(phrase: "anführungszeichen zu", symbol: "\"", placement: .attachLeft),
        PunctuationRule(phrase: "rechte eckige klammer", symbol: "]", placement: .attachLeft),
        PunctuationRule(phrase: "linke eckige klammer", symbol: "[", placement: .attachRight),
        PunctuationRule(phrase: "close square bracket", symbol: "]", placement: .attachLeft),
        PunctuationRule(phrase: "open square bracket", symbol: "[", placement: .attachRight),
        PunctuationRule(phrase: "eckige klammer auf", symbol: "[", placement: .attachRight),
        PunctuationRule(phrase: "eckige klammer zu", symbol: "]", placement: .attachLeft),
        PunctuationRule(phrase: "close curly brace", symbol: "}", placement: .attachLeft),
        PunctuationRule(phrase: "open curly brace", symbol: "{", placement: .attachRight),
        PunctuationRule(phrase: "close parenthesis", symbol: ")", placement: .attachLeft),
        PunctuationRule(phrase: "open parenthesis", symbol: "(", placement: .attachRight),
        PunctuationRule(phrase: "exclamation point", symbol: "!", placement: .attachLeft),
        PunctuationRule(phrase: "exclamation mark", symbol: "!", placement: .attachLeft),
        PunctuationRule(phrase: "auslassungspunkte", symbol: "…", placement: .attachLeft),
        PunctuationRule(phrase: "ausrufezeichen", symbol: "!", placement: .attachLeft),
        PunctuationRule(phrase: "gedankenstrich", symbol: "—", placement: .spacedBoth),
        PunctuationRule(phrase: "rechte klammer", symbol: ")", placement: .attachLeft),
        PunctuationRule(phrase: "linke klammer", symbol: "(", placement: .attachRight),
        PunctuationRule(phrase: "forward slash", symbol: "/", placement: .attachBoth),
        PunctuationRule(phrase: "question mark", symbol: "?", placement: .attachLeft),
        PunctuationRule(phrase: "close bracket", symbol: "]", placement: .attachLeft),
        PunctuationRule(phrase: "open bracket", symbol: "[", placement: .attachRight),
        PunctuationRule(phrase: "schrägstrich", symbol: "/", placement: .attachBoth),
        PunctuationRule(phrase: "fragezeichen", symbol: "?", placement: .attachLeft),
        PunctuationRule(phrase: "dot dot dot", symbol: "…", placement: .attachLeft),
        PunctuationRule(phrase: "close paren", symbol: ")", placement: .attachLeft),
        PunctuationRule(phrase: "close brace", symbol: "}", placement: .attachLeft),
        PunctuationRule(phrase: "close quote", symbol: "\"", placement: .attachLeft),
        PunctuationRule(phrase: "begin quote", symbol: "\"", placement: .attachRight),
        PunctuationRule(phrase: "klammer auf", symbol: "(", placement: .attachRight),
        PunctuationRule(phrase: "doppelpunkt", symbol: ":", placement: .attachLeft),
        PunctuationRule(phrase: "strichpunkt", symbol: ";", placement: .attachLeft),
        PunctuationRule(phrase: "unterstrich", symbol: "_", placement: .attachBoth),
        PunctuationRule(phrase: "bindestrich", symbol: "-", placement: .attachBoth),
        PunctuationRule(phrase: "open paren", symbol: "(", placement: .attachRight),
        PunctuationRule(phrase: "open brace", symbol: "{", placement: .attachRight),
        PunctuationRule(phrase: "open quote", symbol: "\"", placement: .attachRight),
        PunctuationRule(phrase: "klammer zu", symbol: ")", placement: .attachLeft),
        PunctuationRule(phrase: "at-zeichen", symbol: "@", placement: .attachBoth),
        PunctuationRule(phrase: "at zeichen", symbol: "@", placement: .attachBoth),
        PunctuationRule(phrase: "underscore", symbol: "_", placement: .attachBoth),
        PunctuationRule(phrase: "end quote", symbol: "\"", placement: .attachLeft),
        PunctuationRule(phrase: "full stop", symbol: ".", placement: .attachLeft),
        PunctuationRule(phrase: "semicolon", symbol: ";", placement: .attachLeft),
        PunctuationRule(phrase: "semikolon", symbol: ";", placement: .attachLeft),
        PunctuationRule(phrase: "backslash", symbol: "\\", placement: .attachBoth),
        PunctuationRule(phrase: "ellipsis", symbol: "…", placement: .attachLeft),
        PunctuationRule(phrase: "at sign", symbol: "@", placement: .attachBoth),
        PunctuationRule(phrase: "hashtag", symbol: "#", placement: .tightBeforeWord),
        PunctuationRule(phrase: "em dash", symbol: "—", placement: .spacedBoth),
        PunctuationRule(phrase: "en dash", symbol: "–", placement: .spacedBoth),
        PunctuationRule(phrase: "hyphen", symbol: "-", placement: .attachBoth),
        PunctuationRule(phrase: "colon", symbol: ":", placement: .attachLeft),
        PunctuationRule(phrase: "comma", symbol: ",", placement: .attachLeft),
        PunctuationRule(phrase: "komma", symbol: ",", placement: .attachLeft),
    ]

    // Articles, determiners, and meta-prepositions indicate prose mentions ("add a bullet point", "without comma").
    private static let proseDeterminers: Set<String> = [
        "a", "an", "the", "this", "that", "these", "those", "each", "every",
        "one", "my", "your", "our", "their", "his", "her", "its", "another",
        "no", "some", "any", "without", "about",
        "ein", "eine", "einen", "einem", "einer", "eines",
        "der", "die", "das", "dem", "den", "des",
        "dieser", "diese", "dieses", "diesen", "diesem",
        "jeder", "jede", "jedes", "jeden", "jedem",
        "kein", "keine", "keinen", "keinem", "keiner",
        "ohne", "über",
    ]

    // Preceding auxiliaries/infinitive markers indicate literal verb usage ("don't scratch that itch").
    private static let scratchLiteralPredecessors: Set<String> = [
        "to", "don't", "doesn't", "didn't", "do", "can", "can't", "will", "won't",
        "would", "should", "could", "might", "not", "never", "please", "just",
        "nicht", "bitte", "zu", "kann", "kannst", "will", "willst",
    ]

    // Preceding words that indicate meta-reference to "all caps" ("write in all caps").
    private static let allCapsMetaPredecessors: Set<String> = [
        "in", "with", "use", "using", "avoid", "no", "not", "the",
    ]

    private static let numberWords: [String: Int] = [
        "1": 1, "2": 2, "3": 3, "4": 4, "5": 5,
        "6": 6, "7": 7, "8": 8, "9": 9, "10": 10,
        "11": 11, "12": 12, "13": 13, "14": 14, "15": 15,
        "16": 16, "17": 17, "18": 18, "19": 19, "20": 20,
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
        "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15,
        "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20,
        "eins": 1, "zwei": 2, "drei": 3, "vier": 4, "fünf": 5,
        "sechs": 6, "sieben": 7, "acht": 8, "neun": 9, "zehn": 10,
        "elf": 11, "zwölf": 12, "dreizehn": 13, "vierzehn": 14, "fünfzehn": 15,
        "sechzehn": 16, "siebzehn": 17, "achtzehn": 18, "neunzehn": 19, "zwanzig": 20,
    ]

    private static let punctuationRequiredOrdinals: [String: Int] = [
        "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5,
        "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10,
        "1st": 1, "2nd": 2, "3rd": 3, "4th": 4, "5th": 5,
        "6th": 6, "7th": 7, "8th": 8, "9th": 9, "10th": 10,
    ]

    private static let standaloneOrdinalAdverbs: [String: Int] = [
        "firstly": 1, "secondly": 2, "thirdly": 3, "fourthly": 4, "fifthly": 5,
        "sixthly": 6, "seventhly": 7, "eighthly": 8, "ninthly": 9, "tenthly": 10,
        "erstens": 1, "zweitens": 2, "drittens": 3, "viertens": 4, "fünftens": 5,
        "sechstens": 6, "siebtens": 7, "achtens": 8, "neuntens": 9, "zehntens": 10,
    ]

    private static let commandLookup: [String: CommandKind] = Dictionary(
        uniqueKeysWithValues: commandRules.map { ($0.phrase, $0.kind) }
    )

    private static let punctuationLookup: [String: PunctuationRule] = Dictionary(
        uniqueKeysWithValues: punctuationRules.map { ($0.phrase, $0) }
    )

    private static let scratchThatRegex = try? NSRegularExpression(
        pattern:
            "(?i)([,.;:!?—–-]?[ \\t]*)(?<![\\p{L}\\p{N}_])(scratch that|streiche das|streich das)(?![\\p{L}\\p{N}_])([,.;:!—–-]?[ \\t]*)"
    )

    private static let commandRegex: NSRegularExpression? = {
        let alternation =
            commandRules
            .map { NSRegularExpression.escapedPattern(for: $0.phrase) }
            .joined(separator: "|")
        let pattern =
            "(?i)([,;]?[ \\t]*)(?<![\\p{L}\\p{N}_])(\(alternation))(?![\\p{L}\\p{N}_])([.,:;]?[ \\t]*)"
        return try? NSRegularExpression(pattern: pattern)
    }()

    private static let punctuationRegex: NSRegularExpression? = {
        let alternation =
            punctuationRules
            .map { NSRegularExpression.escapedPattern(for: $0.phrase) }
            .joined(separator: "|")
        let pattern =
            "(?i)([,.;:!?]?[ \\t]*)(?<![\\p{L}\\p{N}_])(\(alternation))(?![\\p{L}\\p{N}_])([,.;:]?[ \\t]*)"
        return try? NSRegularExpression(pattern: pattern)
    }()

    private static let allCapsRegex = try? NSRegularExpression(
        pattern: "(?i)(?<![\\p{L}\\p{N}_])all caps[ \\t]+([\\p{L}\\p{N}_-]+)"
    )

    private static let inlineNumberedRegex = try? NSRegularExpression(
        pattern: "(?:^|(?<=\\s)|(?<=[:;.,!?]))(\\d{1,2})([.)])[ \\t]+"
    )

    private static let explicitNumberedRegex: NSRegularExpression? = {
        let numbers =
            numberWords.keys
            .sorted { lhs, rhs in lhs.count != rhs.count ? lhs.count > rhs.count : lhs < rhs }
            .map { NSRegularExpression.escapedPattern(for: $0) }
            .joined(separator: "|")
        let pattern =
            "(?i)(^|\\n|[.,!?:;][ \\t]*)(?:number|item|point|nummer|punkt)[ \\t]+(\(numbers))(?![\\p{L}\\p{N}_])([.,:;]?[ \\t]*)"
        return try? NSRegularExpression(pattern: pattern)
    }()

    private static let ordinalRegex: NSRegularExpression? = {
        let punctWords =
            punctuationRequiredOrdinals.keys
            .sorted { lhs, rhs in lhs.count != rhs.count ? lhs.count > rhs.count : lhs < rhs }
            .map { NSRegularExpression.escapedPattern(for: $0) }
            .joined(separator: "|")
        let adverbWords =
            standaloneOrdinalAdverbs.keys
            .sorted { lhs, rhs in lhs.count != rhs.count ? lhs.count > rhs.count : lhs < rhs }
            .map { NSRegularExpression.escapedPattern(for: $0) }
            .joined(separator: "|")
        let pattern =
            "(?i)(^|\\n|[.,!?:;][ \\t]*)(?:(\(punctWords))(?![\\p{L}\\p{N}_])([,:;.-][ \\t]*)|(\(adverbWords))(?![\\p{L}\\p{N}_])([,:;.]?[ \\t]*))"
        return try? NSRegularExpression(pattern: pattern)
    }()

    public static func apply(
        to text: String,
        previousCommittedText: String = "",
        capitalizeLeadingText: Bool = true
    ) -> String {
        guard !text.isEmpty else {
            return text
        }

        let priorHighestNumber =
            previousCommittedText.isEmpty ? 0 : highestExistingNumberPrefix(in: previousCommittedText)
        var updated = applySelfCorrections(to: text)
        guard !updated.isEmpty else {
            return ""
        }
        updated = applyBasicCommands(
            to: updated,
            matching: [.newParagraph, .newLine],
            priorHighestNumber: priorHighestNumber
        )
        updated = applyInlineNumberedLists(to: updated)
        updated = applyExplicitNumberedItems(to: updated)
        updated = applyBasicCommands(
            to: updated,
            matching: [.bulletPoint, .numberedNext],
            priorHighestNumber: priorHighestNumber
        )
        updated = applySequentialOrdinals(to: updated)
        updated = applySpokenPunctuation(to: updated)
        updated = applyAllCaps(to: updated)

        guard updated != text else {
            return text
        }
        updated = normalizeSpacingAndCapitalization(updated, capitalizeLeadingText: capitalizeLeadingText)
        return updated
    }

    private static func applySelfCorrections(to text: String) -> String {
        guard let regex = scratchThatRegex else {
            return text
        }

        var current = text
        for _ in 0..<8 {
            let nsCurrent = current as NSString
            let matches = regex.matches(in: current, range: NSRange(location: 0, length: nsCurrent.length))
            var handled = false
            for match in matches {
                guard let fullRange = Range(match.range, in: current),
                    let beforeRange = Range(match.range(at: 1), in: current),
                    let afterRange = Range(match.range(at: 3), in: current)
                else {
                    continue
                }
                let beforeSep = String(current[beforeRange])
                let afterSep = String(current[afterRange])
                let prefix = current[..<fullRange.lowerBound]
                if let previousWord = lastWord(in: prefix), scratchLiteralPredecessors.contains(previousWord) {
                    continue
                }
                let hasLeadingPause =
                    beforeSep.contains { ",.;:!?—–-".contains($0) }
                    || prefix.trimmingCharacters(in: .whitespaces).isEmpty
                    || prefix.hasSuffix("\n")
                let hasTrailingPause =
                    afterSep.contains { ",.;:!—–-".contains($0) }
                    || fullRange.upperBound == current.endIndex
                    || current[fullRange.upperBound...].hasPrefix("\n")
                guard hasLeadingPause || hasTrailingPause else {
                    continue
                }

                let keepEnd = clauseBoundaryBefore(fullRange.lowerBound, in: current)
                let keptPrefix = String(current[..<keepEnd])
                let remainder = String(current[fullRange.upperBound...])

                var rebuilt = keptPrefix
                let needsSpace =
                    !rebuilt.isEmpty
                    && !rebuilt.hasSuffix("\n")
                    && !rebuilt.hasSuffix(" ")
                    && !remainder.isEmpty
                    && !remainder.hasPrefix("\n")
                if needsSpace {
                    rebuilt.append(" ")
                }
                rebuilt.append(remainder)
                current = rebuilt.trimmingCharacters(in: .whitespaces)
                handled = true
                break
            }
            if !handled {
                break
            }
        }
        return current
    }

    private static func clauseBoundaryBefore(_ index: String.Index, in text: String) -> String.Index {
        guard index > text.startIndex else {
            return text.startIndex
        }
        var scan = index
        // Skip trailing whitespace and sentence punctuation that belong to the scratched clause itself.
        while scan > text.startIndex {
            let prev = text.index(before: scan)
            let char = text[prev]
            guard
                char == " " || char == "\t" || char == "." || char == "!" || char == "?" || char == ","
                    || char == ";"
            else {
                break
            }
            scan = prev
        }
        // Walk back to the previous sentence ending or newline so earlier completed sentences stay intact.
        while scan > text.startIndex {
            let prev = text.index(before: scan)
            let char = text[prev]
            if char == "\n" {
                return scan
            }
            if char == "." || char == "!" || char == "?" {
                let isSentenceBreak = scan < text.endIndex && text[scan].isWhitespace
                if isSentenceBreak {
                    return scan
                }
            }
            scan = prev
        }
        return text.startIndex
    }

    private static func applyBasicCommands(
        to text: String,
        matching allowedKinds: Set<CommandKind>,
        priorHighestNumber: Int
    ) -> String {
        guard let regex = commandRegex else {
            return text
        }

        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else {
            return text
        }

        var output = ""
        output.reserveCapacity(text.count)
        var cursor = text.startIndex
        var didReplace = false
        var nextNumber = max(priorHighestNumber, highestExistingNumberPrefix(in: text)) + 1

        for match in matches {
            guard let fullRange = Range(match.range, in: text),
                let phraseRange = Range(match.range(at: 2), in: text)
            else {
                continue
            }
            guard fullRange.lowerBound >= cursor else {
                continue
            }

            let phrase = text[phraseRange].lowercased()
            guard let kind = commandLookup[phrase], allowedKinds.contains(kind) else {
                continue
            }

            // Skip prose mentions preceded by an article or determiner when there is no comma/semicolon break.
            let prefixText = text[..<fullRange.lowerBound]
            let leadingSeparator =
                Range(match.range(at: 1), in: text).map { String(text[$0]) } ?? ""
            let hasExplicitPause = leadingSeparator.contains(",") || leadingSeparator.contains(";")
            if !hasExplicitPause, endsWithDeterminer(prefixText) {
                continue
            }

            didReplace = true
            output.append(contentsOf: text[cursor..<fullRange.lowerBound])
            trimTrailingHorizontalSpaces(&output)

            switch kind {
            case .newParagraph:
                trimTrailingNewlines(&output)
                output.append("\n\n")
            case .newLine:
                output.append("\n")
            case .bulletPoint:
                appendListPrefix("- ", to: &output)
            case .numberedNext:
                appendListPrefix("\(nextNumber). ", to: &output)
                nextNumber += 1
            }

            cursor = fullRange.upperBound
        }

        guard didReplace else {
            return text
        }

        output.append(contentsOf: text[cursor...])
        return output
    }

    private static func applyInlineNumberedLists(to text: String) -> String {
        guard let regex = inlineNumberedRegex else {
            return text
        }

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var transformedLines: [String] = []
        transformedLines.reserveCapacity(lines.count)
        var anyChanged = false

        for rawLine in lines {
            let line = String(rawLine)
            let nsLine = line as NSString
            let matches = regex.matches(in: line, range: NSRange(location: 0, length: nsLine.length))
            guard matches.count >= 2 else {
                transformedLines.append(line)
                continue
            }

            struct Marker {
                let range: Range<String.Index>
                let number: Int
            }

            var markers: [Marker] = []
            for match in matches {
                guard let fullRange = Range(match.range, in: line),
                    let numberRange = Range(match.range(at: 1), in: line),
                    let number = Int(line[numberRange]),
                    number >= 1, number <= 20
                else {
                    continue
                }
                markers.append(Marker(range: fullRange, number: number))
            }

            let activeMarkers = selectSequentialRuns(from: markers, number: \.number)
            guard !activeMarkers.isEmpty else {
                transformedLines.append(line)
                continue
            }

            anyChanged = true
            var output = ""
            output.reserveCapacity(line.count + activeMarkers.count)
            var cursor = line.startIndex
            for marker in activeMarkers where marker.range.lowerBound >= cursor {
                output.append(contentsOf: line[cursor..<marker.range.lowerBound])
                trimTrailingHorizontalSpaces(&output)
                if output.hasSuffix(",") || output.hasSuffix(";") {
                    output.removeLast()
                    trimTrailingHorizontalSpaces(&output)
                }
                appendListPrefix("\(marker.number). ", to: &output)
                cursor = marker.range.upperBound
            }
            output.append(contentsOf: line[cursor...])
            transformedLines.append(output)
        }

        return anyChanged ? transformedLines.joined(separator: "\n") : text
    }

    private static func applyExplicitNumberedItems(to text: String) -> String {
        guard let regex = explicitNumberedRegex else {
            return text
        }

        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else {
            return text
        }

        var output = ""
        output.reserveCapacity(text.count)
        var cursor = text.startIndex
        var didReplace = false

        for match in matches {
            guard let fullRange = Range(match.range, in: text),
                let boundaryRange = Range(match.range(at: 1), in: text),
                let numberRange = Range(match.range(at: 2), in: text)
            else {
                continue
            }
            guard fullRange.lowerBound >= cursor,
                !isPrecededByListNumberPrefix(at: boundaryRange.lowerBound, in: text)
            else {
                continue
            }

            let numberToken = text[numberRange].lowercased()
            guard let number = numberWords[numberToken] else {
                continue
            }

            didReplace = true
            output.append(contentsOf: text[cursor..<fullRange.lowerBound])
            appendBoundaryForListItem(text[boundaryRange], to: &output)
            appendListPrefix("\(number). ", to: &output)
            cursor = fullRange.upperBound
        }

        guard didReplace else {
            return text
        }

        output.append(contentsOf: text[cursor...])
        return output
    }

    private static func applySequentialOrdinals(to text: String) -> String {
        guard let regex = ordinalRegex else {
            return text
        }

        struct Candidate {
            let fullRange: Range<String.Index>
            let boundaryRange: Range<String.Index>
            let number: Int
        }

        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard matches.count >= 2 else {
            return text
        }

        var candidates: [Candidate] = []
        candidates.reserveCapacity(matches.count)
        for match in matches {
            guard let fullRange = Range(match.range, in: text),
                let boundaryRange = Range(match.range(at: 1), in: text),
                !isPrecededByListNumberPrefix(at: boundaryRange.lowerBound, in: text)
            else {
                continue
            }
            let ordinalValue: Int?
            if let wordRange = Range(match.range(at: 2), in: text) {
                ordinalValue = punctuationRequiredOrdinals[text[wordRange].lowercased()]
            } else if let adverbRange = Range(match.range(at: 4), in: text) {
                ordinalValue = standaloneOrdinalAdverbs[text[adverbRange].lowercased()]
            } else {
                ordinalValue = nil
            }
            guard let number = ordinalValue else {
                continue
            }
            candidates.append(Candidate(fullRange: fullRange, boundaryRange: boundaryRange, number: number))
        }

        // Convert only sequential runs starting at 1 with at least two items ("First, ... Second, ...")
        // so single prose transitions ("First, let's check the logs.") remain untouched.
        let activeCandidates = selectSequentialRuns(from: candidates, number: \.number)

        guard !activeCandidates.isEmpty else {
            return text
        }

        var output = ""
        output.reserveCapacity(text.count)
        var cursor = text.startIndex
        for candidate in activeCandidates where candidate.fullRange.lowerBound >= cursor {
            output.append(contentsOf: text[cursor..<candidate.fullRange.lowerBound])
            appendBoundaryForListItem(text[candidate.boundaryRange], to: &output)
            appendListPrefix("\(candidate.number). ", to: &output)
            cursor = candidate.fullRange.upperBound
        }
        output.append(contentsOf: text[cursor...])
        return output
    }

    private static func applySpokenPunctuation(to text: String) -> String {
        guard let regex = punctuationRegex else {
            return text
        }

        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else {
            return text
        }

        var output = ""
        output.reserveCapacity(text.count)
        var cursor = text.startIndex
        var didReplace = false

        for match in matches {
            guard let fullRange = Range(match.range, in: text),
                let beforeRange = Range(match.range(at: 1), in: text),
                let phraseRange = Range(match.range(at: 2), in: text),
                let afterRange = Range(match.range(at: 3), in: text)
            else {
                continue
            }
            guard fullRange.lowerBound >= cursor else {
                continue
            }

            let phrase = text[phraseRange].lowercased()
            guard let rule = punctuationLookup[phrase] else {
                continue
            }

            let leadingSep = String(text[beforeRange])
            let trailingSep = String(text[afterRange])
            let prefixText = text[..<fullRange.lowerBound]
            let hasExplicitPause = leadingSep.contains(",") || leadingSep.contains(";")
            if !hasExplicitPause, endsWithDeterminer(prefixText) {
                continue
            }

            didReplace = true
            output.append(contentsOf: text[cursor..<fullRange.lowerBound])
            let hasFollowingText =
                fullRange.upperBound < text.endIndex && !text[fullRange.upperBound...].hasPrefix("\n")
            let preservedTrailingPunctuation = extractPreservedTrailingPunctuation(
                from: trailingSep,
                afterSymbol: rule.symbol
            )

            switch rule.placement {
            case .attachLeft:
                trimTrailingHorizontalSpaces(&output)
                if isClosingDelimiter(rule.symbol), let leadingPunct = leadingPunctuation(in: leadingSep) {
                    output.append(leadingPunct)
                }
                output.append(rule.symbol)
                output.append(preservedTrailingPunctuation)
                if hasFollowingText, !startsWithClosingOrPunctuation(text[fullRange.upperBound...]) {
                    output.append(" ")
                }

            case .attachRight:
                if let leadingPunct = leadingPunctuation(in: leadingSep) {
                    trimTrailingHorizontalSpaces(&output)
                    output.append(leadingPunct)
                }
                if !output.isEmpty, !output.hasSuffix("\n"), !output.hasSuffix(" "),
                    !output.hasSuffix("("), !output.hasSuffix("["), !output.hasSuffix("{")
                {
                    output.append(" ")
                }
                output.append(rule.symbol)

            case .attachBoth:
                trimTrailingHorizontalSpaces(&output)
                if let leadingPunct = leadingPunctuation(in: leadingSep) {
                    output.append(leadingPunct)
                    output.append(" ")
                } else if rule.symbol == "@", !output.isEmpty, !output.hasSuffix("\n"),
                    endsWithProseSpaceLead(prefixText)
                {
                    // Keep a space before "@" when it starts a handle ("ping @alice") after prose words.
                    output.append(" ")
                }
                output.append(rule.symbol)

            case .spacedBoth:
                trimTrailingHorizontalSpaces(&output)
                if !output.isEmpty, !output.hasSuffix("\n") {
                    output.append(" ")
                }
                output.append(rule.symbol)
                if hasFollowingText {
                    output.append(" ")
                }

            case .tightBeforeWord:
                if let leadingPunct = leadingPunctuation(in: leadingSep) {
                    trimTrailingHorizontalSpaces(&output)
                    output.append(leadingPunct)
                }
                if !output.isEmpty, !output.hasSuffix("\n"), !output.hasSuffix(" ") {
                    output.append(" ")
                }
                output.append(rule.symbol)
            }

            cursor = fullRange.upperBound
        }

        guard didReplace else {
            return text
        }

        output.append(contentsOf: text[cursor...])
        return output
    }

    private static func applyAllCaps(to text: String) -> String {
        guard let regex = allCapsRegex else {
            return text
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else {
            return text
        }

        var output = text
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: output),
                let wordRange = Range(match.range(at: 1), in: output)
            else {
                continue
            }
            if let prevWord = lastWord(in: output[..<fullRange.lowerBound]),
                allCapsMetaPredecessors.contains(prevWord)
            {
                continue
            }
            output.replaceSubrange(fullRange, with: output[wordRange].uppercased())
        }
        return output
    }

    private static func normalizeSpacingAndCapitalization(
        _ text: String,
        capitalizeLeadingText: Bool
    ) -> String {
        var result = text
        result = replaceRegex("[ \\t]{2,}", in: result, with: " ")
        result = replaceRegex("[ \\t]+([,.;:!?])", in: result, with: "$1")
        result = replaceRegex("([(\\[{])[ \\t]+", in: result, with: "$1")
        result = replaceRegex("[ \\t]+([)\\]}])", in: result, with: "$1")
        result = capitalizeAfterSentenceOrListBoundary(result, capitalizeLeadingText: capitalizeLeadingText)
        return result
    }

    private static func isClosingDelimiter(_ symbol: String) -> Bool {
        symbol == ")" || symbol == "]" || symbol == "}" || symbol == "\""
    }

    private static func leadingPunctuation(in separator: String) -> Character? {
        guard let first = separator.first, ",.;:!?".contains(first) else {
            return nil
        }
        return first
    }

    private static func isPrecededByListNumberPrefix(at index: String.Index, in text: String) -> Bool {
        guard index < text.endIndex, text[index] == "." else {
            return false
        }
        var digitStart = index
        while digitStart > text.startIndex {
            let prev = text.index(before: digitStart)
            guard text[prev].isNumber else {
                break
            }
            digitStart = prev
        }
        guard digitStart < index else {
            return false
        }
        return digitStart == text.startIndex || text[text.index(before: digitStart)] == "\n"
    }

    private static func selectSequentialRuns<T>(
        from items: [T],
        number: (T) -> Int
    ) -> [T] {
        var selected: [T] = []
        var index = 0
        while index < items.count {
            guard number(items[index]) == 1 else {
                index += 1
                continue
            }
            var run: [T] = [items[index]]
            var expected = 2
            var scan = index + 1
            while scan < items.count, number(items[scan]) == expected {
                run.append(items[scan])
                expected += 1
                scan += 1
            }
            if run.count >= 2 {
                selected.append(contentsOf: run)
                index = scan
            } else {
                index += 1
            }
        }
        return selected
    }

    private static func extractPreservedTrailingPunctuation(
        from trailingSeparator: String,
        afterSymbol symbol: String
    ) -> String {
        // Keep closing sentence punctuation that follows a closing bracket or quote ("(optional).").
        guard isClosingDelimiter(symbol) else {
            return ""
        }
        let trimmed = trailingSeparator.trimmingCharacters(in: .whitespaces)
        if trimmed == "." || trimmed == "," || trimmed == ";" || trimmed == ":" {
            return trimmed
        }
        return ""
    }

    private static func startsWithClosingOrPunctuation(_ substring: Substring) -> Bool {
        guard let first = substring.first else {
            return true
        }
        return ",.;:!?) ]}\"'”’".contains(first)
    }

    private static func endsWithProseSpaceLead(_ prefix: Substring) -> Bool {
        guard let word = lastWord(in: prefix) else {
            return false
        }
        // Common verbs/prepositions preceding a "@handle" rather than an email local part ("ping @alice").
        let handleIntroducers: Set<String> = [
            "ping", "tag", "mention", "ask", "cc", "assign", "notify", "message", "tell",
            "from", "to", "for", "with", "by", "at", "and", "or",
            "an", "für", "mit", "von", "und", "oder", "frag", "schreib",
        ]
        return handleIntroducers.contains(word)
    }

    private static func appendBoundaryForListItem(_ boundary: Substring, to output: inout String) {
        let trimmed = boundary.trimmingCharacters(in: .whitespaces)
        if trimmed == "\n" {
            if !output.hasSuffix("\n") {
                output.append("\n")
            }
            return
        }
        if trimmed == "." || trimmed == "!" || trimmed == "?" || trimmed == ":" {
            output.append(trimmed)
        }
        trimTrailingHorizontalSpaces(&output)
    }

    private static func appendListPrefix(_ prefix: String, to output: inout String) {
        if output.isEmpty || output.hasSuffix("\n") {
            output.append(prefix)
        } else {
            output.append("\n" + prefix)
        }
    }

    private static func highestExistingNumberPrefix(in text: String) -> Int {
        guard let regex = try? NSRegularExpression(pattern: "(?:^|\\n)(\\d+)\\. ") else {
            return 0
        }
        let nsText = text as NSString
        var highest = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            if let range = Range(match.range(at: 1), in: text), let value = Int(text[range]) {
                highest = max(highest, value)
            }
        }
        return highest
    }

    private static func endsWithDeterminer(_ prefix: Substring) -> Bool {
        guard let word = lastWord(in: prefix) else {
            return false
        }
        return proseDeterminers.contains(word)
    }

    private static func lastWord(in prefix: Substring) -> String? {
        let trimmed = prefix.trimmingCharacters(in: .whitespaces)
        guard let lastChar = trimmed.last, lastChar.isLetter || lastChar == "'" || lastChar == "’" else {
            return nil
        }
        var start = trimmed.endIndex
        while start > trimmed.startIndex {
            let prev = trimmed.index(before: start)
            let char = trimmed[prev]
            guard char.isLetter || char == "'" || char == "’" else {
                break
            }
            start = prev
        }
        return trimmed[start..<trimmed.endIndex].replacingOccurrences(of: "’", with: "'").lowercased()
    }

    private static func trimTrailingHorizontalSpaces(_ value: inout String) {
        while let last = value.last, last == " " || last == "\t" {
            value.removeLast()
        }
    }

    private static func trimTrailingNewlines(_ value: inout String) {
        while let last = value.last, last == "\n" {
            value.removeLast()
        }
    }

    private static func replaceRegex(_ pattern: String, in input: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return input
        }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, range: range, withTemplate: template)
    }

    private static func capitalizeAfterSentenceOrListBoundary(
        _ text: String,
        capitalizeLeadingText: Bool
    ) -> String {
        guard
            let regex = try? NSRegularExpression(
                pattern: "(?:(^|\\n)(?:- |\\d+\\. )?|([.!?][ \\t]+))([\\p{Ll}])"
            )
        else {
            return text
        }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else {
            return text
        }
        var output = text
        for match in matches.reversed() {
            guard let letterRange = Range(match.range(at: 3), in: output) else {
                continue
            }
            if !capitalizeLeadingText, letterRange.lowerBound == output.startIndex {
                continue
            }
            output.replaceSubrange(letterRange, with: output[letterRange].uppercased())
        }
        return output
    }
}
