import DictateCore
import Foundation
import Testing

@Suite("ContinuousTranscriptionSession")
struct ContinuousTranscriptionSessionTests {
    private let whisperModel = SpeechModelCatalog.defaultModel
    private let defaultSettings = DictationSettings.default

    private func makeWords(_ entries: [(String, Double, Double)]) -> [TimedTranscriptWord] {
        entries.map { TimedTranscriptWord(text: $0.0, startTime: $0.1, endTime: $0.2) }
    }

    private func makeOutput(words: [(String, Double, Double)]) -> TranscriptionOutput {
        let timedWords = makeWords(words)
        let text = timedWords.map(\.text).joined(separator: " ")
        let start = timedWords.first?.startTime ?? 0
        let end = timedWords.last?.endTime ?? 0
        return TranscriptionOutput(
            text: text,
            segments: [TimedTranscriptSegment(text: text, startTime: start, endTime: end, words: timedWords)]
        )
    }

    @Test("Thinking pause mid-sentence does not commit prematurely or insert a false full stop")
    func thinkingPauseKeepsSentenceContinuous() {
        var session = ContinuousTranscriptionSession()

        // Speaker says a partial sentence and pauses to think — ASR puts a temporary period at the pause.
        let pass1 = makeOutput(words: [
            ("We", 0.0, 0.3), ("should", 0.4, 0.8), ("probably", 0.9, 1.4), ("move", 1.5, 1.9), ("the", 2.0, 2.2),
            ("deadline.", 2.3, 3.0),
        ])
        let decision1 = session.processIncrementalPass(
            output: pass1,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 10,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(decision1 == nil)

        // Second pass during the same thinking pause still has no words after "deadline.", so it must not commit.
        let decision2 = session.processIncrementalPass(
            output: pass1,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 13,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(decision2 == nil)
        #expect(session.didCommitAnyChunk == false)

        // Speaker resumes the same sentence; ASR revises "deadline." to "deadline" and continues cleanly.
        let finalOutput = makeOutput(words: [
            ("We", 0.0, 0.3), ("should", 0.4, 0.8), ("probably", 0.9, 1.4), ("move", 1.5, 1.9), ("the", 2.0, 2.2),
            ("deadline", 2.3, 3.0), ("to", 6.5, 6.7), ("Friday", 6.8, 7.3), ("afternoon.", 7.4, 8.1),
        ])
        let finalResult = session.finalize(
            output: finalOutput,
            remainingSampleCount: 16_000 * 15,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(finalResult.fullTranscript == "We should probably move the deadline to Friday afternoon.")
        #expect(finalResult.insertionText == "We should probably move the deadline to Friday afternoon. ")
    }

    @Test("Confirmed sentence followed by new speech commits and trims cleanly at exact inter-sentence gap")
    func confirmedSentenceCommitsAndTrimsAtGap() throws {
        var session = ContinuousTranscriptionSession()

        let pass1 = makeOutput(words: [
            ("First", 0.0, 0.4), ("sentence", 0.5, 1.0), ("is", 1.1, 1.3), ("complete.", 1.4, 2.0),
            ("Now", 2.6, 2.9), ("we", 3.0, 3.2),
        ])
        let decision1 = session.processIncrementalPass(
            output: pass1,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 10,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(decision1 == nil)

        let pass2 = makeOutput(words: [
            ("First", 0.0, 0.4), ("sentence", 0.5, 1.0), ("is", 1.1, 1.3), ("complete.", 1.4, 2.0),
            ("Now", 2.6, 2.9), ("we", 3.0, 3.2), ("start", 3.3, 3.7), ("the", 3.8, 4.0), ("next", 4.1, 4.5),
            ("thought.", 4.6, 5.2),
        ])
        let rawDecision = session.processIncrementalPass(
            output: pass2,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 13,
            model: whisperModel,
            settings: defaultSettings
        )
        let decision = try #require(rawDecision)
        #expect(decision.isSentenceComplete == true)
        #expect(decision.processedChunk == "First sentence is complete.")
        #expect(decision.insertionText == "First sentence is complete.")
        // Midpoint of gap [2.0, 2.6] is 2.3 s -> 36_800 samples.
        #expect(decision.trimThroughAbsoluteOffset == 36_800)
        #expect(session.contextPrompt == "First sentence is complete.")

        // Finalize remaining audio starting after the exact gap trim.
        let finalOutput = makeOutput(words: [
            ("Now", 0.3, 0.6), ("we", 0.7, 0.9), ("start", 1.0, 1.4), ("the", 1.5, 1.7), ("next", 1.8, 2.2),
            ("thought.", 2.3, 2.9),
        ])
        let finalResult = session.finalize(
            output: finalOutput,
            remainingSampleCount: 16_000 * 5,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(finalResult.insertionText == " Now we start the next thought. ")
        #expect(finalResult.fullTranscript == "First sentence is complete. Now we start the next thought.")
    }

    @Test("Abbreviations, initials, and ellipses are never treated as sentence commit boundaries")
    func abbreviationsDoNotSplitEarly() {
        var session = ContinuousTranscriptionSession()

        let pass = makeOutput(words: [
            ("Ask", 0.0, 0.3), ("Dr.", 0.4, 0.8), ("J.", 0.9, 1.1), ("Smith", 1.2, 1.7),
            ("about", 1.8, 2.1), ("e.g.", 2.2, 2.6), ("latency...", 2.7, 3.3), ("and", 3.4, 3.7),
            ("throughput", 3.8, 4.4),
        ])
        let decision1 = session.processIncrementalPass(
            output: pass,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 10,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(decision1 == nil)
        let decision2 = session.processIncrementalPass(
            output: pass,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 13,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(decision2 == nil)
        #expect(session.didCommitAnyChunk == false)
    }

    @Test("Long run-on sentence flushes a confirmed clause without inserting a full stop")
    func runOnSentenceFlushesWithoutFalsePeriod() throws {
        var session = ContinuousTranscriptionSession()

        let longWords: [(String, Double, Double)] = [
            ("So", 0.0, 0.4), ("when", 0.5, 0.9), ("we", 1.0, 1.3), ("looked", 1.4, 1.9),
            ("at", 2.0, 2.2), ("the", 2.3, 2.5), ("metrics,", 2.6, 3.4), ("we", 3.6, 3.9),
            ("noticed", 4.0, 4.8), ("that", 4.9, 5.3), ("latency", 5.4, 6.2), ("stayed", 6.3, 7.0),
            ("flat", 7.1, 7.6), ("under", 7.7, 8.2), ("heavy", 8.3, 8.9), ("load", 9.0, 9.6),
        ]
        let pass1 = makeOutput(words: longWords)
        let decision1 = session.processIncrementalPass(
            output: pass1,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 18,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(decision1 == nil)

        // At 25 seconds with no terminal punctuation, run-on fallback commits up to the comma clause boundary.
        let rawDecision = session.processIncrementalPass(
            output: pass1,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 25,
            model: whisperModel,
            settings: defaultSettings
        )
        let decision = try #require(rawDecision)
        #expect(decision.isSentenceComplete == false)
        #expect(decision.processedChunk == "So when we looked at the metrics,")
        #expect(!decision.processedChunk.hasSuffix("."))
        #expect(session.contextPrompt == "So when we looked at the metrics,")

        // Continuation joins seamlessly without capitalizing mid-sentence or adding an artificial break.
        let finalOutput = makeOutput(words: [
            ("we", 0.2, 0.5), ("noticed", 0.6, 1.2), ("that", 1.3, 1.6), ("latency", 1.7, 2.3),
            ("stayed", 2.4, 3.0), ("flat", 3.1, 3.6), ("under", 3.7, 4.1), ("heavy", 4.2, 4.7),
            ("load", 4.8, 5.2), ("all", 5.3, 5.6), ("day", 5.7, 6.1),
        ])
        let finalResult = session.finalize(
            output: finalOutput,
            remainingSampleCount: 16_000 * 7,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(
            finalResult.fullTranscript
                == "So when we looked at the metrics, we noticed that latency stayed flat under heavy load all day."
        )
    }

    @Test("Spoken scratch-that holds back preceding sentence so self-correction still erases it")
    func scratchThatHoldsBackSentence() {
        var session = ContinuousTranscriptionSession()

        let pass = makeOutput(words: [
            ("Meet", 0.0, 0.4), ("on", 0.5, 0.7), ("Tuesday.", 0.8, 1.4),
            ("Scratch", 1.8, 2.3), ("that,", 2.4, 2.8), ("Wednesday", 3.0, 3.7), ("morning", 3.8, 4.3),
        ])
        let decision1 = session.processIncrementalPass(
            output: pass,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 10,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(decision1 == nil)
        let decision2 = session.processIncrementalPass(
            output: pass,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 13,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(decision2 == nil)

        let finalResult = session.finalize(
            output: pass,
            remainingSampleCount: 16_000 * 14,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(finalResult.fullTranscript == "Wednesday morning.")
    }

    @Test("Interpolated segment-only timings trim conservatively and deduplicate overlapped tail words")
    func segmentOnlyTimingsDeduplicateOverlap() throws {
        var session = ContinuousTranscriptionSession()

        let segOutput1 = TranscriptionOutput(
            text: "We finished the design review yesterday. Now let us plan the rollout",
            segments: [
                TimedTranscriptSegment(
                    text: "We finished the design review yesterday. Now let us plan the rollout",
                    startTime: 0.0,
                    endTime: 12.0,
                    words: []
                )
            ]
        )
        let decision1 = session.processIncrementalPass(
            output: segOutput1,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 12,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(decision1 == nil)

        let rawDecision = session.processIncrementalPass(
            output: segOutput1,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 14,
            model: whisperModel,
            settings: defaultSettings
        )
        let decision = try #require(rawDecision)
        #expect(decision.processedChunk == "We finished the design review yesterday.")
        #expect(decision.trimThroughAbsoluteOffset > 0)

        // Next window starts inside the 2s overlap margin and echoes "review yesterday." at the beginning.
        let overlappedFinal = TranscriptionOutput(
            text: "review yesterday. Now let us plan the rollout carefully.",
            segments: [
                TimedTranscriptSegment(
                    text: "review yesterday. Now let us plan the rollout carefully.",
                    startTime: 0.0,
                    endTime: 7.0,
                    words: []
                )
            ]
        )
        let finalResult = session.finalize(
            output: overlappedFinal,
            remainingSampleCount: 16_000 * 7,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(finalResult.insertionText == " Now let us plan the rollout carefully. ")
        #expect(
            finalResult.fullTranscript
                == "We finished the design review yesterday. Now let us plan the rollout carefully."
        )
    }

    @Test("Exact inter-sentence gap preserves intentional repeated opening words")
    func exactGapPreservesRepeatedWords() throws {
        var session = ContinuousTranscriptionSession()

        let pass = makeOutput(words: [
            ("I", 0.0, 0.2), ("really", 0.3, 0.7), ("know.", 0.8, 1.3),
            ("Know", 2.0, 2.4), ("what", 2.5, 2.8), ("you", 2.9, 3.1), ("mean", 3.2, 3.6),
        ])
        _ = session.processIncrementalPass(
            output: pass,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 10,
            model: whisperModel,
            settings: defaultSettings
        )
        let rawDecision = session.processIncrementalPass(
            output: pass,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 13,
            model: whisperModel,
            settings: defaultSettings
        )
        let decision = try #require(rawDecision)
        #expect(decision.processedChunk == "I really know.")

        let finalOutput = makeOutput(words: [
            ("Know", 0.3, 0.7), ("what", 0.8, 1.1), ("you", 1.2, 1.4), ("mean.", 1.5, 2.0),
        ])
        let finalResult = session.finalize(
            output: finalOutput,
            remainingSampleCount: 16_000 * 4,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(finalResult.fullTranscript == "I really know. Know what you mean.")
    }

    @Test("Spoken paragraph breaks and numbered lists continue cleanly across incremental commits")
    func spokenFormattingContinuesAcrossChunks() throws {
        var session = ContinuousTranscriptionSession()

        let pass = makeOutput(words: [
            ("Numbered", 0.0, 0.4), ("point", 0.5, 0.8), ("buy", 0.9, 1.2), ("milk.", 1.3, 1.8),
            ("Numbered", 2.4, 2.8), ("point", 2.9, 3.2), ("buy", 3.3, 3.6), ("bread", 3.7, 4.2),
        ])
        _ = session.processIncrementalPass(
            output: pass,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 10,
            model: whisperModel,
            settings: defaultSettings
        )
        let rawDecision = session.processIncrementalPass(
            output: pass,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 13,
            model: whisperModel,
            settings: defaultSettings
        )
        let decision = try #require(rawDecision)
        #expect(decision.insertionText == "1. Buy milk.")

        let finalOutput = makeOutput(words: [
            ("Numbered", 0.3, 0.7), ("point", 0.8, 1.1), ("buy", 1.2, 1.5), ("bread", 1.6, 2.0),
            ("New", 2.3, 2.6), ("paragraph", 2.7, 3.2), ("done", 3.4, 3.8),
        ])
        let finalResult = session.finalize(
            output: finalOutput,
            remainingSampleCount: 16_000 * 5,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(finalResult.insertionText == "\n2. Buy bread\n\nDone ")
        #expect(finalResult.fullTranscript == "1. Buy milk.\n2. Buy bread\n\nDone")
    }

    @Test("Pause followed by unconfirmed or lowercase continuation does not commit a temporary period")
    func pauseBeforeContinuationWaitsForConfirmation() {
        var session = ContinuousTranscriptionSession()

        // Pass 1 ends with a temporary period during a thinking pause.
        let pass1 = makeOutput(words: [
            ("We", 0.0, 0.3), ("should", 0.4, 0.8), ("move", 0.9, 1.3), ("the", 1.4, 1.6), ("deadline.", 1.7, 2.2),
        ])
        _ = session.processIncrementalPass(
            output: pass1,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 5,
            model: whisperModel,
            settings: defaultSettings
        )

        // Pass 2 arrives >1 s later with two newly spoken continuation words not yet confirmed by LocalAgreement-2.
        let pass2 = makeOutput(words: [
            ("We", 0.0, 0.3), ("should", 0.4, 0.8), ("move", 0.9, 1.3), ("the", 1.4, 1.6), ("deadline.", 1.7, 2.2),
            ("to", 4.0, 4.2), ("Friday", 4.3, 4.8),
        ])
        let decision2 = session.processIncrementalPass(
            output: pass2,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 7,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(decision2 == nil)
        #expect(session.didCommitAnyChunk == false)
    }

    @Test("Run-on continuation lowercases ASR-capitalized function word while keeping proper nouns intact")
    func runOnContinuationLowercasesFunctionWord() throws {
        var session = ContinuousTranscriptionSession()

        let longWords: [(String, Double, Double)] = [
            ("So", 0.0, 0.4), ("when", 0.5, 0.9), ("we", 1.0, 1.3), ("looked", 1.4, 1.9),
            ("at", 2.0, 2.2), ("the", 2.3, 2.5), ("metrics,", 2.6, 3.4), ("we", 3.6, 3.9),
            ("noticed", 4.0, 4.8), ("that", 4.9, 5.3), ("latency", 5.4, 6.2), ("stayed", 6.3, 7.0),
        ]
        let pass = makeOutput(words: longWords)
        _ = session.processIncrementalPass(
            output: pass,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 18,
            model: whisperModel,
            settings: defaultSettings
        )
        let rawDecision = session.processIncrementalPass(
            output: pass,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 25,
            model: whisperModel,
            settings: defaultSettings
        )
        _ = try #require(rawDecision)

        // Simulate a backend (such as Parakeet) that capitalizes the start of the new audio window.
        let capitalizedContinuation = makeOutput(words: [
            ("We", 0.2, 0.5), ("noticed", 0.6, 1.2), ("that", 1.3, 1.6), ("API", 1.7, 2.2), ("latency", 2.3, 2.8),
            ("dropped.", 2.9, 3.5),
        ])
        let finalResult = session.finalize(
            output: capitalizedContinuation,
            remainingSampleCount: 16_000 * 5,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(finalResult.fullTranscript == "So when we looked at the metrics, we noticed that API latency dropped.")
    }

    @Test("Mid-segment overlap deduplication preserves intentional repeated opening word")
    func midSegmentOverlapPreservesRepeatedOpener() throws {
        var session = ContinuousTranscriptionSession()

        let segOutput = TranscriptionOutput(
            text: "That sounds completely right. Right, so let us ship it",
            segments: [
                TimedTranscriptSegment(
                    text: "That sounds completely right. Right, so let us ship it",
                    startTime: 0.0,
                    endTime: 10.0,
                    words: []
                )
            ]
        )
        _ = session.processIncrementalPass(
            output: segOutput,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 10,
            model: whisperModel,
            settings: defaultSettings
        )
        let rawDecision = session.processIncrementalPass(
            output: segOutput,
            snapshotBaseOffset: 0,
            snapshotSampleCount: 16_000 * 12,
            model: whisperModel,
            settings: defaultSettings
        )
        let decision = try #require(rawDecision)
        #expect(decision.processedChunk == "That sounds completely right.")

        // Next window begins directly with "Right, so..." (comma, not period) — must not strip "Right,".
        let finalOutput = TranscriptionOutput(
            text: "Right, so let us ship it today.",
            segments: [
                TimedTranscriptSegment(
                    text: "Right, so let us ship it today.",
                    startTime: 0.0,
                    endTime: 4.0,
                    words: []
                )
            ]
        )
        let finalResult = session.finalize(
            output: finalOutput,
            remainingSampleCount: 16_000 * 4,
            model: whisperModel,
            settings: defaultSettings
        )
        #expect(finalResult.fullTranscript == "That sounds completely right. Right, so let us ship it today.")
    }
}
