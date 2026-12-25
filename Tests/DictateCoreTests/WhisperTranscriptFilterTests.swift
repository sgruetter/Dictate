import DictateCore
import Foundation
import Testing

@Suite("WhisperTranscriptFilter")
struct WhisperTranscriptFilterTests {
    private static func speechBurst(durationSeconds: Double, amplitude: Float = 0.08) -> [Float] {
        let count = Int((durationSeconds * SpeechAudioGate.sampleRate).rounded())
        return (0..<count).map { index in
            amplitude * sin(2.0 * Float.pi * 380.0 * Float(index) / Float(SpeechAudioGate.sampleRate))
        }
    }

    private static func silence(durationSeconds: Double) -> [Float] {
        Array(repeating: Float(0), count: Int((durationSeconds * SpeechAudioGate.sampleRate).rounded()))
    }

    private static func lowThumpClip(durationSeconds: Double = 2.0) -> [Float] {
        var samples = silence(durationSeconds: durationSeconds)
        for index in 0..<1_600 where (4_000 + index) < samples.count {
            let t = Float(index) / Float(SpeechAudioGate.sampleRate)
            samples[4_000 + index] = sin(2.0 * Float.pi * 85.0 * t) * 0.025 * exp(-Float(index) / 480.0)
        }
        return samples
    }

    @Test("Drops hallucinated Thank you segments over non-speech spans while preserving adjacent real speech")
    func dropsHallucinationInSilentPauseNextToRealSpeech() {
        // 3 s of low-thump pause followed by 2 s of real speech.
        let samples = Self.lowThumpClip(durationSeconds: 3.0) + Self.speechBurst(durationSeconds: 2.0)
        let segments = [
            WhisperDecodedSegment(
                text: "Thank you. Thank you.",
                startTime: 0.0,
                endTime: 2.4,
                temperature: 0.0,
                firstWordLogProb: -0.20,
                avgWordLogProb: -0.15
            ),
            WhisperDecodedSegment(
                text: "module service is the right boundary.",
                startTime: 3.0,
                endTime: 4.9,
                temperature: 0.0,
                firstWordLogProb: -0.05,
                avgWordLogProb: -0.04
            ),
        ]

        let filtered = WhisperTranscriptFilter.filter(segments: segments, samples: samples)
        #expect(filtered.count == 1)
        #expect(filtered.first?.text == "module service is the right boundary.")
    }

    @Test("Drops low-confidence or phantom-timestamp Thank you and German Danke hallucinations even on active audio")
    func dropsLowConfidenceAndPhantomTimestampHallucinations() {
        let activeSamples = Self.speechBurst(durationSeconds: 2.0)

        let lowConfidenceThanks = WhisperDecodedSegment(
            text: "Thank you.",
            startTime: 0.0,
            endTime: 1.5,
            temperature: 0.0,
            firstWordLogProb: -0.86,
            avgWordLogProb: -0.30
        )
        let repeatedThanks = WhisperDecodedSegment(
            text: "Thank you. Thank you.",
            startTime: 0.0,
            endTime: 1.8,
            temperature: 0.0,
            firstWordLogProb: -0.70,
            avgWordLogProb: -0.35
        )
        let phantomTimestampGerman = WhisperDecodedSegment(
            text: "Vielen Dank.",
            startTime: 0.0,
            endTime: 29.98,
            temperature: 0.0,
            firstWordLogProb: -0.40,
            avgWordLogProb: -0.25
        )
        let fallbackThanks = WhisperDecodedSegment(
            text: "Thank you.",
            startTime: 0.0,
            endTime: 1.2,
            temperature: 0.4,
            firstWordLogProb: -0.20,
            avgWordLogProb: -0.20
        )

        let filtered = WhisperTranscriptFilter.filter(
            segments: [lowConfidenceThanks, repeatedThanks, phantomTimestampGerman, fallbackThanks],
            samples: activeSamples
        )
        #expect(filtered.isEmpty)
    }

    @Test("Preserves legitimate spoken Thank you, Danke, custom vocabulary, and ambiguous short words")
    func preservesLegitimateSpeechIncludingThankYou() {
        let samples =
            Self.silence(durationSeconds: 0.25) + Self.speechBurst(durationSeconds: 1.0)
            + Self.silence(durationSeconds: 0.75)
        let vocabulary = [VocabularyEntry(spoken: "", replacement: "SaisonBox")]

        let realThanks = WhisperDecodedSegment(
            text: "Thank you.",
            startTime: 0.0,
            endTime: 0.80,
            temperature: 0.0,
            firstWordLogProb: -0.06,
            avgWordLogProb: -0.07
        )
        let realDanke = WhisperDecodedSegment(
            text: "Danke.",
            startTime: 0.0,
            endTime: 0.56,
            temperature: 0.0,
            firstWordLogProb: -0.09,
            avgWordLogProb: -0.09
        )
        let realVocab = WhisperDecodedSegment(
            text: "SaisonBox.",
            startTime: 0.0,
            endTime: 1.14,
            temperature: 0.0,
            firstWordLogProb: -0.04,
            avgWordLogProb: -0.13
        )
        // Legitimate short words like "Okay." or "6." can split probability across variants at t=0.
        let realOkay = WhisperDecodedSegment(
            text: "Okay.",
            startTime: 0.0,
            endTime: 1.0,
            temperature: 0.0,
            firstWordLogProb: -0.76,
            avgWordLogProb: -0.52
        )

        let filtered = WhisperTranscriptFilter.filter(
            segments: [realThanks, realDanke, realVocab, realOkay],
            samples: samples,
            vocabulary: vocabulary
        )
        #expect(filtered.map(\.text) == ["Thank you.", "Danke.", "SaisonBox.", "Okay."])
    }

    @Test("Drops low-confidence vocabulary prompt echoes, punctuation-only fragments, and high-temperature noise")
    func dropsPromptEchoesPunctuationAndFallbackNoise() {
        let samples = Self.speechBurst(durationSeconds: 3.0)
        let vocabulary = [
            VocabularyEntry(spoken: "", replacement: "SaisonBox"),
            VocabularyEntry(spoken: "", replacement: "AboBox"),
            VocabularyEntry(spoken: "", replacement: "PlainTray"),
        ]

        let vocabEchoLowConf = WhisperDecodedSegment(
            text: "SaisonBox, AboBox, PlainTray.",
            startTime: 0.0,
            endTime: 2.5,
            temperature: 0.0,
            firstWordLogProb: -1.10,
            avgWordLogProb: -0.28
        )
        let vocabEchoFallback = WhisperDecodedSegment(
            text: "SaisonBox.",
            startTime: 0.0,
            endTime: 2.0,
            temperature: 0.4,
            firstWordLogProb: -0.25,
            avgWordLogProb: -0.20
        )
        let highTempNoise = WhisperDecodedSegment(
            text: "S.O.S.",
            startTime: 0.0,
            endTime: 2.0,
            temperature: 0.8,
            firstWordLogProb: -1.17,
            avgWordLogProb: -1.15
        )
        let punctuationOnly = WhisperDecodedSegment(
            text: "...",
            startTime: 0.0,
            endTime: 2.0,
            temperature: 0.0,
            firstWordLogProb: -0.10,
            avgWordLogProb: -0.10
        )
        let pastAudioEnd = WhisperDecodedSegment(
            text: "Ghost words.",
            startTime: 3.2,
            endTime: 4.5,
            temperature: 0.0,
            firstWordLogProb: -0.05,
            avgWordLogProb: -0.05
        )

        let filtered = WhisperTranscriptFilter.filter(
            segments: [vocabEchoLowConf, vocabEchoFallback, highTempNoise, punctuationOnly, pastAudioEnd],
            samples: samples,
            vocabulary: vocabulary
        )
        #expect(filtered.isEmpty)
    }

    @Test("Drops backward timestamps, zero-length mid-stream segments, and high-compression fallback loops")
    func dropsCorruptedTimestampsAndHighCompressionFallbackLoops() {
        let samples = Self.speechBurst(durationSeconds: 12.0)

        let backwardTimestamp = WhisperDecodedSegment(
            text: "Do you need to do this?",
            startTime: 11.52,
            endTime: 11.48,
            temperature: 0.4,
            firstWordLogProb: -0.05,
            avgWordLogProb: -0.02,
            compressionRatio: 1.5
        )
        let zeroLengthMidStream = WhisperDecodedSegment(
            text: "The standard. The standard.",
            startTime: 5.60,
            endTime: 5.60,
            temperature: 0.4,
            firstWordLogProb: -0.05,
            avgWordLogProb: -0.01,
            compressionRatio: 1.8
        )
        // High-confidence repetition loop after exhausting fallback temperatures (CR > 2.4).
        let exhaustedFallbackLoop = WhisperDecodedSegment(
            text: "The standard. The standard. The standard.",
            startTime: 0.0,
            endTime: 11.6,
            temperature: 0.4,
            firstWordLogProb: -0.49,
            avgWordLogProb: -0.11,
            compressionRatio: 31.05
        )
        let validSegment = WhisperDecodedSegment(
            text: "The standard.",
            startTime: 0.0,
            endTime: 5.52,
            temperature: 0.4,
            firstWordLogProb: -0.49,
            avgWordLogProb: -0.17,
            compressionRatio: 0.86
        )

        let filtered = WhisperTranscriptFilter.filter(
            segments: [backwardTimestamp, zeroLengthMidStream, exhaustedFallbackLoop, validSegment],
            samples: samples
        )
        #expect(filtered.map(\.text) == ["The standard."])
    }

    @Test("Collapses three-or-more repeated multi-word phrase loops while preserving natural speech")
    func collapsesRepeatedPhraseLoopsWithoutFalsePositives() {
        let samples = Self.speechBurst(durationSeconds: 3.0)

        // Low-CR 3x comma-chained phrase loop at segment end.
        let startedSentenceLoop = WhisperDecodedSegment(
            text:
                "Yes, do so please. Also, this goes a bit into the code quality standard. Do we know, do we know, do we know,",
            startTime: 0.0,
            endTime: 2.8,
            temperature: 0.0,
            firstWordLogProb: -0.10,
            avgWordLogProb: -0.12,
            compressionRatio: 1.74
        )
        // Mid-sentence loop with a truncated stub at the end of a segment.
        let stubLoop = WhisperDecodedSegment(
            text: "The standard. The standard. The standard. The",
            startTime: 0.0,
            endTime: 2.5,
            temperature: 0.0,
            firstWordLogProb: -0.10,
            avgWordLogProb: -0.10,
            compressionRatio: 2.10
        )
        // Loop inside a sentence preserves continuation cleanly.
        let midSentenceLoop = WhisperDecodedSegment(
            text: "Do we know, do we know, do we know, if this works?",
            startTime: 0.0,
            endTime: 2.5,
            temperature: 0.0,
            firstWordLogProb: -0.10,
            avgWordLogProb: -0.10,
            compressionRatio: 1.80
        )

        let collapsed = WhisperTranscriptFilter.filter(
            segments: [startedSentenceLoop],
            samples: samples
        )
        #expect(
            collapsed.map(\.text) == [
                "Yes, do so please. Also, this goes a bit into the code quality standard. Do we know"
            ]
        )

        let collapsedStub = WhisperTranscriptFilter.filter(segments: [stubLoop], samples: samples)
        #expect(collapsedStub.map(\.text) == ["The standard."])

        let collapsedMid = WhisperTranscriptFilter.filter(segments: [midSentenceLoop], samples: samples)
        #expect(collapsedMid.map(\.text) == ["Do we know, if this works?"])

        // Natural speech patterns that must stay untouched: 1-word emphasis, 2x phrases, idioms.
        let naturalTexts = [
            "Wait, wait, wait.",
            "No, no, no, that's fine.",
            "Ha, ha, ha, ha, ha, ha.",
            "I know, I know.",
            "Thank you, thank you.",
            "It goes on and on and on.",
            "We tried again and again and again.",
        ]
        for text in naturalTexts {
            let segment = WhisperDecodedSegment(
                text: text,
                startTime: 0.0,
                endTime: 3.0,
                temperature: 0.0,
                firstWordLogProb: -0.10,
                avgWordLogProb: -0.10,
                compressionRatio: 1.30
            )
            let result = WhisperTranscriptFilter.filter(segments: [segment], samples: samples)
            #expect(result.map(\.text) == [text])
        }
    }

    @Test("Collapses three-or-more repeated multi-word phrases split across consecutive segments")
    func collapsesCrossSegmentPhraseRepetitions() {
        let samples = Self.speechBurst(durationSeconds: 12.0)

        // Phrase at the end of segment 0 repeated across segments 1 and 2.
        let tailSplitSegments = [
            WhisperDecodedSegment(
                text: "Also, this goes a bit into the code quality standard. Do we...",
                startTime: 0.0,
                endTime: 5.0,
                temperature: 0.0,
                firstWordLogProb: -0.10,
                avgWordLogProb: -0.12,
                compressionRatio: 2.27
            ),
            WhisperDecodedSegment(
                text: "Do we...",
                startTime: 5.0,
                endTime: 6.0,
                temperature: 0.0,
                firstWordLogProb: -0.10,
                avgWordLogProb: -0.12,
                compressionRatio: 2.27
            ),
            WhisperDecodedSegment(
                text: "Do we..",
                startTime: 6.0,
                endTime: 7.0,
                temperature: 0.0,
                firstWordLogProb: -0.10,
                avgWordLogProb: -0.12,
                compressionRatio: 2.27
            ),
        ]
        let filteredTail = WhisperTranscriptFilter.filter(segments: tailSplitSegments, samples: samples)
        #expect(
            filteredTail.map(\.text) == [
                "Also, this goes a bit into the code quality standard. Do we..."
            ]
        )

        // Three consecutive identical multi-word segments ending with a loop comma.
        let wholeSegments = [
            WhisperDecodedSegment(
                text: "Do we know,",
                startTime: 0.0,
                endTime: 1.5,
                temperature: 0.0,
                firstWordLogProb: -0.10,
                avgWordLogProb: -0.10,
                compressionRatio: 2.0
            ),
            WhisperDecodedSegment(
                text: "do we know,",
                startTime: 1.5,
                endTime: 3.0,
                temperature: 0.0,
                firstWordLogProb: -0.10,
                avgWordLogProb: -0.10,
                compressionRatio: 2.0
            ),
            WhisperDecodedSegment(
                text: "do we know,",
                startTime: 3.0,
                endTime: 4.5,
                temperature: 0.0,
                firstWordLogProb: -0.10,
                avgWordLogProb: -0.10,
                compressionRatio: 2.0
            ),
        ]
        let filteredWhole = WhisperTranscriptFilter.filter(segments: wholeSegments, samples: samples)
        #expect(filteredWhole.map(\.text) == ["Do we know"])

        // Two-time cross-segment repetition must stay untouched.
        let twoTimes = [
            WhisperDecodedSegment(
                text: "I know.",
                startTime: 0.0,
                endTime: 1.0,
                temperature: 0.0,
                firstWordLogProb: -0.10,
                avgWordLogProb: -0.10,
                compressionRatio: 1.2
            ),
            WhisperDecodedSegment(
                text: "I know.",
                startTime: 1.0,
                endTime: 2.0,
                temperature: 0.0,
                firstWordLogProb: -0.10,
                avgWordLogProb: -0.10,
                compressionRatio: 1.2
            ),
        ]
        let filteredTwo = WhisperTranscriptFilter.filter(segments: twoTimes, samples: samples)
        #expect(filteredTwo.map(\.text) == ["I know.", "I know."])
    }

    @Test("Prompt-aware Whisper timestamp rules activate when prompt tokens shift the task token past index 2")
    func promptAwareTimestampRulesEnforceMonotonicityAndClosingThreshold() {
        let special = WhisperTimestampSpecialTokens(
            endToken: 10,
            noTimestampsToken: 14,
            timeTokenBegin: 15,
            transcribeToken: 12,
            translateToken: 13
        )
        let sot = 11
        let lang = 9
        let startOfPrev = 8
        let ts0 = 15
        let ts5 = 20

        // No prompt prefix: <|transcribe|> is at index 2 so WhisperKit's built-in filter handles it.
        var noPromptLogits: [Float] = Array(repeating: 0, count: 25)
        noPromptLogits.withUnsafeMutableBufferPointer { buffer in
            WhisperTimestampRules.apply(
                to: buffer,
                tokens: [sot, lang, special.transcribeToken, ts0, 1, 2],
                specialTokens: special
            )
        }
        #expect(noPromptLogits[special.noTimestampsToken] == 0)

        // With prompt tokens shifting <|transcribe|> past index 2: enforce pairing, monotonicity, and logsumexp.
        let promptedPrefix = [startOfPrev, 3, 4, 5, sot, lang, special.transcribeToken, ts0]

        // 1. After a closing timestamp + opening timestamp pair [ts5, ts5] and a word, forbid timestamps <= ts5.
        var monotonicLogits: [Float] = Array(repeating: -5.0, count: 25)
        monotonicLogits[1] = 2.0
        monotonicLogits.withUnsafeMutableBufferPointer { buffer in
            WhisperTimestampRules.apply(
                to: buffer,
                tokens: promptedPrefix + [1, ts5, ts5, 2],
                specialTokens: special
            )
        }
        #expect(monotonicLogits[special.noTimestampsToken] == -.infinity)
        #expect(monotonicLogits[ts0] == -.infinity)
        #expect(monotonicLogits[ts5] == -.infinity)
        #expect(monotonicLogits[ts5 + 1] == -5.0)
        #expect(monotonicLogits[1] == 2.0)

        // 2. Single closing timestamp forbids normal text tokens before endToken while allowing EOT or >= ts5.
        var pairingLogits: [Float] = Array(repeating: 0.0, count: 25)
        pairingLogits.withUnsafeMutableBufferPointer { buffer in
            WhisperTimestampRules.apply(
                to: buffer,
                tokens: promptedPrefix + [1, ts5],
                specialTokens: special
            )
        }
        #expect(pairingLogits[0] == -.infinity)
        #expect(pairingLogits[special.endToken - 1] == -.infinity)
        #expect(pairingLogits[ts0] == -.infinity)
        #expect(pairingLogits[ts5] == 0.0)

        // 3. Distributed probability mass across timestamps forces a timestamp instead of continuing text.
        var forceTSLogits: [Float] = Array(repeating: -10.0, count: 25)
        forceTSLogits[1] = 1.0
        for index in special.timeTokenBegin..<25 {
            forceTSLogits[index] = 0.0  // 10 timestamps at 0.0 => logsumexp = log(10) ≈ 2.30 > 1.0
        }
        forceTSLogits.withUnsafeMutableBufferPointer { buffer in
            WhisperTimestampRules.apply(
                to: buffer,
                tokens: promptedPrefix + [1, 2, 3],
                specialTokens: special
            )
        }
        #expect(forceTSLogits[1] == -.infinity)
        #expect(forceTSLogits[special.timeTokenBegin] == 0.0)
    }
}
