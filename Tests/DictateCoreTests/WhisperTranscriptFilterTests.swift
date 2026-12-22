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
}
