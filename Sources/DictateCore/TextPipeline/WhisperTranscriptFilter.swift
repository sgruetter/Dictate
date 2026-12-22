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

            accepted.append(
                TimedTranscriptSegment(
                    text: trimmed,
                    startTime: clampedStart,
                    endTime: clampedEnd
                )
            )
        }

        return accepted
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
            let lowFirst = (segment.firstWordLogProb ?? 0) < highFallbackFirstLogProbFloor
            let lowAvg = (segment.avgWordLogProb ?? 0) < highFallbackAvgLogProbFloor
            if lowFirst || lowAvg {
                return true
            }
        }

        return false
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
