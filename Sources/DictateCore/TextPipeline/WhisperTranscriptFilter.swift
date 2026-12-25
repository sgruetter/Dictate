import Foundation

public struct WhisperDecodedSegment: Equatable, Sendable {
    public let text: String
    public let startTime: Double
    public let endTime: Double
    public let temperature: Float
    public let firstWordLogProb: Float?
    public let avgWordLogProb: Float?
    public let compressionRatio: Float

    public init(
        text: String,
        startTime: Double,
        endTime: Double,
        temperature: Float,
        firstWordLogProb: Float?,
        avgWordLogProb: Float?,
        compressionRatio: Float = 1.0
    ) {
        self.text = text
        self.startTime = startTime
        self.endTime = endTime
        self.temperature = temperature
        self.firstWordLogProb = firstWordLogProb
        self.avgWordLogProb = avgWordLogProb
        self.compressionRatio = compressionRatio
    }
}

/// Drops Whisper non-speech hallucinations (such as "Thank you.", repeated outro boilerplate,
/// and custom-vocabulary prompt echoes) by combining per-segment acoustic verification with
/// Whisper decoder confidence, temperature fallback, and timestamp bounds.
public enum WhisperTranscriptFilter {
    private static let phantomEndMarginSeconds: Double = 1.5
    private static let maxWindowDurationForPhantomCheck: Double = 28.0
    private static let hallucinationPhraseFirstLogProbFloor: Float = -0.55
    private static let hallucinationPhraseAvgLogProbFloor: Float = -0.45
    private static let phantomTimestampFirstLogProbFloor: Float = -0.50
    private static let phantomTimestampAvgLogProbFloor: Float = -0.35
    private static let highFallbackTemperature: Float = 0.4
    private static let highFallbackFirstLogProbFloor: Float = -0.60
    private static let highFallbackAvgLogProbFloor: Float = -0.50
    private static let maxFallbackCompressionRatio: Float = 2.4
    private static let minPhraseRepeatWords = 2
    private static let maxPhraseRepeatWords = 12
    private static let minConsecutivePhraseRepeats = 3

    private struct WordSpan {
        let range: Range<String.Index>
        let normalized: String
    }

    // Normalized Whisper subtitle/outro artifacts frequently hallucinated on silence or noise.
    // Only filtered when accompanied by low decoder confidence, fallback temperature, or phantom timestamps.
    private static let silenceHallucinationPhrases: Set<String> = [
        "thank you",
        "thank you very much",
        "thank you so much",
        "thank you for watching",
        "thanks",
        "thanks for watching",
        "bye",
        "bye bye",
        "goodbye",
        "you",
        "vielen dank",
        "vielen dank fürs zuschauen",
        "vielen dank für das zuschauen",
        "danke",
        "danke schön",
        "dankeschön",
        "danke fürs zuschauen",
        "tschüss",
        "untertitel von",
        "untertitel der amara org community",
        "subtitles by the amara org community",
        "amara org",
        "transcribed by https otter ai",
    ]

    public static func filter(
        segments: [WhisperDecodedSegment],
        samples: [Float],
        sampleRate: Double = SpeechAudioGate.sampleRate,
        vocabulary: [VocabularyEntry] = []
    ) -> [TimedTranscriptSegment] {
        guard !segments.isEmpty, !samples.isEmpty, sampleRate > 0 else {
            return []
        }

        let audioDuration = Double(samples.count) / sampleRate
        let audioAnalysis = SpeechAudioGate.analyze(samples, sampleRate: sampleRate)
        let vocabularyWords = normalizedVocabularyWords(from: vocabulary)

        var accepted: [TimedTranscriptSegment] = []
        accepted.reserveCapacity(segments.count)

        for segment in segments {
            let trimmed = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard containsLetterOrDigit(trimmed) else {
                continue
            }

            // Reject backward or mid-stream zero-length timestamps produced by decoder loops.
            guard segment.endTime >= segment.startTime else {
                continue
            }
            if segment.startTime > 0, segment.endTime <= segment.startTime {
                continue
            }

            let rawStart = max(0, segment.startTime)
            let rawEnd = max(rawStart, segment.endTime)
            guard rawStart < audioDuration else {
                continue
            }

            let hasPhantomEnd =
                audioDuration < maxWindowDurationForPhantomCheck
                && rawEnd > (audioDuration + phantomEndMarginSeconds)
            let clampedStart = min(audioDuration, rawStart)
            let clampedEnd = max(clampedStart, min(audioDuration, rawEnd))

            // Every kept segment must cover an audio span with voiced speech energy.
            let checkEnd = clampedEnd > clampedStart ? clampedEnd : audioDuration
            guard audioAnalysis.containsSpeech(startTime: clampedStart, endTime: checkEnd) else {
                continue
            }

            if shouldDropSegment(
                trimmedText: trimmed,
                segment: segment,
                hasPhantomEnd: hasPhantomEnd,
                vocabularyWords: vocabularyWords
            ) {
                continue
            }

            let cleaned = collapseRepeatedPhrases(in: trimmed)
            guard containsLetterOrDigit(cleaned) else {
                continue
            }

            accepted.append(
                TimedTranscriptSegment(
                    text: cleaned,
                    startTime: clampedStart,
                    endTime: clampedEnd
                )
            )
        }

        return collapseCrossSegmentRepetitions(in: accepted)
    }

    private static func shouldDropSegment(
        trimmedText: String,
        segment: WhisperDecodedSegment,
        hasPhantomEnd: Bool,
        vocabularyWords: Set<String>
    ) -> Bool {
        let lowFirstForArtifact = (segment.firstWordLogProb ?? -10) < hallucinationPhraseFirstLogProbFloor
        let lowAvgForArtifact = (segment.avgWordLogProb ?? -10) < hallucinationPhraseAvgLogProbFloor

        if isKnownSilenceHallucination(trimmedText) {
            if hasPhantomEnd || segment.temperature > 0 || lowFirstForArtifact || lowAvgForArtifact {
                return true
            }
        }

        if !vocabularyWords.isEmpty, isPureVocabularyEcho(trimmedText, vocabularyWords: vocabularyWords) {
            if hasPhantomEnd || segment.temperature > 0 || lowFirstForArtifact {
                return true
            }
        }

        if hasPhantomEnd {
            let lowFirst = (segment.firstWordLogProb ?? 0) < phantomTimestampFirstLogProbFloor
            let lowAvg = (segment.avgWordLogProb ?? 0) < phantomTimestampAvgLogProbFloor
            if lowFirst || lowAvg {
                return true
            }
        }

        if segment.temperature >= highFallbackTemperature {
            if segment.compressionRatio > maxFallbackCompressionRatio {
                return true
            }
            let lowFirst = (segment.firstWordLogProb ?? 0) < highFallbackFirstLogProbFloor
            let lowAvg = (segment.avgWordLogProb ?? 0) < highFallbackAvgLogProbFloor
            if lowFirst || lowAvg {
                return true
            }
        }

        return false
    }

    private static func collapseRepeatedPhrases(in text: String) -> String {
        let spans = extractWordSpans(in: text)
        guard spans.count >= minPhraseRepeatWords * minConsecutivePhraseRepeats else {
            return text
        }

        var output = ""
        output.reserveCapacity(text.count)
        var cursor = text.startIndex
        var wordIndex = 0
        var didCollapse = false

        while wordIndex < spans.count {
            let maxPhraseLength = min(
                maxPhraseRepeatWords,
                (spans.count - wordIndex) / minConsecutivePhraseRepeats
            )
            var matched = false

            if maxPhraseLength >= minPhraseRepeatWords {
                for phraseLength in minPhraseRepeatWords...maxPhraseLength
                where hasDistinctWords(in: spans[wordIndex..<(wordIndex + phraseLength)]) {

                    let repeatCount = consecutiveRepeatCount(
                        in: text,
                        spans: spans,
                        startIndex: wordIndex,
                        phraseLength: phraseLength
                    )
                    guard repeatCount >= minConsecutivePhraseRepeats else {
                        continue
                    }

                    didCollapse = true
                    matched = true

                    let firstStart = spans[wordIndex].range.lowerBound
                    let firstEnd = spans[wordIndex + phraseLength - 1].range.upperBound
                    output.append(contentsOf: text[cursor..<firstStart])
                    output.append(contentsOf: text[firstStart..<firstEnd])

                    let fullCopiesEnd = wordIndex + repeatCount * phraseLength
                    let consumedEnd = extendedTrailingStubEnd(
                        in: text,
                        spans: spans,
                        phraseStart: wordIndex,
                        phraseLength: phraseLength,
                        fullCopiesEnd: fullCopiesEnd
                    )
                    let lastFullEnd = spans[fullCopiesEnd - 1].range.upperBound

                    if consumedEnd == spans.count {
                        let trailingEnd =
                            fullCopiesEnd < spans.count ? spans[fullCopiesEnd].range.lowerBound : text.endIndex
                        let trailingPunct = text[lastFullEnd..<trailingEnd].trimmingCharacters(in: .whitespaces)
                        if trailingPunct != "," {
                            output.append(contentsOf: trailingPunct)
                        }
                        cursor = text.endIndex
                        wordIndex = spans.count
                    } else {
                        cursor = lastFullEnd
                        wordIndex = consumedEnd
                    }
                    break
                }
            }

            if !matched {
                wordIndex += 1
            }
        }

        guard didCollapse else {
            return text
        }
        if cursor < text.endIndex {
            output.append(contentsOf: text[cursor..<text.endIndex])
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func collapseCrossSegmentRepetitions(
        in segments: [TimedTranscriptSegment]
    ) -> [TimedTranscriptSegment] {
        guard segments.count >= 2 else {
            return segments
        }

        let segmentWords = segments.map { normalizedWords(in: $0.text) }
        var result: [TimedTranscriptSegment] = []
        var resultWords: [[String]] = []
        result.reserveCapacity(segments.count)
        resultWords.reserveCapacity(segments.count)

        var index = 0
        while index < segments.count {
            let words = segmentWords[index]
            if words.count >= minPhraseRepeatWords, Set(words).count >= 2 {
                var runLength = 1
                while index + runLength < segments.count, segmentWords[index + runLength] == words {
                    runLength += 1
                }

                let trailingStubCount: Int
                let afterRun = index + runLength
                if afterRun == segments.count - 1 {
                    let stubWords = segmentWords[afterRun]
                    let isStub = !stubWords.isEmpty && stubWords.count < words.count && words.starts(with: stubWords)
                    trailingStubCount = isStub ? 1 : 0
                } else {
                    trailingStubCount = 0
                }

                if let previousWords = resultWords.last,
                    previousWords.count >= words.count,
                    previousWords.suffix(words.count).elementsEqual(words),
                    runLength >= minConsecutivePhraseRepeats - 1
                {
                    let nextIndex = index + runLength + trailingStubCount
                    if nextIndex == segments.count, let lastSegment = result.last {
                        let stripped = stripTrailingLoopComma(lastSegment.text)
                        result[result.count - 1] = TimedTranscriptSegment(
                            text: stripped,
                            startTime: lastSegment.startTime,
                            endTime: lastSegment.endTime,
                            words: lastSegment.words
                        )
                    }
                    index = nextIndex
                    continue
                }

                if runLength >= minConsecutivePhraseRepeats {
                    let nextIndex = index + runLength + trailingStubCount
                    let kept = segments[index]
                    let keptText = nextIndex == segments.count ? stripTrailingLoopComma(kept.text) : kept.text
                    result.append(
                        TimedTranscriptSegment(
                            text: keptText,
                            startTime: kept.startTime,
                            endTime: kept.endTime,
                            words: kept.words
                        )
                    )
                    resultWords.append(words)
                    index = nextIndex
                    continue
                }
            }

            result.append(segments[index])
            resultWords.append(words)
            index += 1
        }

        return result
    }

    private static func consecutiveRepeatCount(
        in text: String,
        spans: [WordSpan],
        startIndex: Int,
        phraseLength: Int
    ) -> Int {
        var repeatCount = 1
        while startIndex + (repeatCount + 1) * phraseLength <= spans.count {
            let previousEnd = spans[startIndex + repeatCount * phraseLength - 1].range.upperBound
            let nextStart = spans[startIndex + repeatCount * phraseLength].range.lowerBound
            guard isPhraseLoopSeparator(text[previousEnd..<nextStart]) else {
                break
            }

            var copyMatches = true
            for offset in 0..<phraseLength {
                let candidateIndex = startIndex + repeatCount * phraseLength + offset
                guard spans[candidateIndex].normalized == spans[startIndex + offset].normalized else {
                    copyMatches = false
                    break
                }
                if offset > 0 {
                    let sep = text[spans[candidateIndex - 1].range.upperBound..<spans[candidateIndex].range.lowerBound]
                    guard isPhraseLoopSeparator(sep) else {
                        copyMatches = false
                        break
                    }
                }
            }
            guard copyMatches else {
                break
            }
            repeatCount += 1
        }
        return repeatCount
    }

    private static func extendedTrailingStubEnd(
        in text: String,
        spans: [WordSpan],
        phraseStart: Int,
        phraseLength: Int,
        fullCopiesEnd: Int
    ) -> Int {
        let remaining = spans.count - fullCopiesEnd
        guard remaining > 0, remaining < phraseLength else {
            return fullCopiesEnd
        }
        guard
            isPhraseLoopSeparator(
                text[spans[fullCopiesEnd - 1].range.upperBound..<spans[fullCopiesEnd].range.lowerBound])
        else {
            return fullCopiesEnd
        }
        for offset in 0..<remaining {
            let candidateIndex = fullCopiesEnd + offset
            guard spans[candidateIndex].normalized == spans[phraseStart + offset].normalized else {
                return fullCopiesEnd
            }
            if offset > 0 {
                let sep = text[spans[candidateIndex - 1].range.upperBound..<spans[candidateIndex].range.lowerBound]
                guard isPhraseLoopSeparator(sep) else {
                    return fullCopiesEnd
                }
            }
        }
        return spans.count
    }

    private static func extractWordSpans(in text: String) -> [WordSpan] {
        var spans: [WordSpan] = []
        var index = text.startIndex

        while index < text.endIndex {
            let character = text[index]
            guard character.isLetter || character.isNumber else {
                index = text.index(after: index)
                continue
            }

            let wordStart = index
            var normalized = ""
            while index < text.endIndex {
                let current = text[index]
                if current.isLetter || current.isNumber {
                    normalized.append(contentsOf: current.lowercased())
                    index = text.index(after: index)
                } else if current == "'" || current == "’" || current == "-" {
                    let next = text.index(after: index)
                    guard next < text.endIndex, text[next].isLetter || text[next].isNumber else {
                        break
                    }
                    normalized.append(current == "’" ? "'" : current)
                    index = next
                } else {
                    break
                }
            }
            spans.append(WordSpan(range: wordStart..<index, normalized: normalized))
        }
        return spans
    }

    private static func hasDistinctWords(in slice: ArraySlice<WordSpan>) -> Bool {
        guard let first = slice.first?.normalized else {
            return false
        }
        return slice.contains { $0.normalized != first }
    }

    private static func isPhraseLoopSeparator(_ separator: Substring) -> Bool {
        for character in separator {
            if character == "\n" || character == "\r" {
                return false
            }
            guard character.isWhitespace || ",.!?;:…-–—".contains(character) else {
                return false
            }
        }
        return true
    }

    private static func stripTrailingLoopComma(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasSuffix(",") else {
            return text
        }
        return String(trimmed.dropLast()).trimmingCharacters(in: .whitespaces)
    }

    private static func isKnownSilenceHallucination(_ text: String) -> Bool {
        // Split on sentence boundaries so repeated phrases ("Thank you. Thank you.") match as well.
        let clauses =
            text
            .split { ".!?".contains($0) }
            .map(normalizeClause)
            .filter { !$0.isEmpty }
        guard !clauses.isEmpty else {
            return false
        }
        return clauses.allSatisfy { silenceHallucinationPhrases.contains($0) }
    }

    private static func isPureVocabularyEcho(_ text: String, vocabularyWords: Set<String>) -> Bool {
        let words = normalizedWords(in: text)
        guard !words.isEmpty else {
            return false
        }
        return words.allSatisfy { vocabularyWords.contains($0) }
    }

    private static func normalizedVocabularyWords(from entries: [VocabularyEntry]) -> Set<String> {
        var words: Set<String> = []
        for term in DictationSettings.recognitionTerms(from: entries) {
            for word in normalizedWords(in: term) {
                words.insert(word)
            }
        }
        return words
    }

    private static func normalizeClause(_ clause: Substring) -> String {
        normalizedWords(in: String(clause)).joined(separator: " ")
    }

    private static func normalizedWords(in text: String) -> [String] {
        var words: [String] = []
        var current = ""
        for character in text.lowercased() {
            if character.isLetter || character.isNumber {
                current.append(character)
            } else if !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty {
            words.append(current)
        }
        return words
    }

    private static func containsLetterOrDigit(_ text: String) -> Bool {
        text.contains { $0.isLetter || $0.isNumber }
    }
}
