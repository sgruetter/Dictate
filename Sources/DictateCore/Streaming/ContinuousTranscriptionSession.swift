import Foundation

public struct ContinuousTranscriptionConfiguration: Equatable, Sendable {
    public let sampleRate: Double
    public let activationDurationSeconds: Double
    public let ongoingMinimumBufferedSeconds: Double
    public let minimumStepSeconds: Double
    public let maxUncommittedSeconds: Double
    public let hardMaxUncommittedSeconds: Double
    public let minRightContextWords: Int
    public let minRightContextSeconds: Double
    public let minCommitWords: Int
    public let minHoldbackWords: Int
    public let exactGapMinimumSeconds: Double
    public let tightOverlapSeconds: Double
    public let interpolatedOverlapSeconds: Double
    public let maxContextPromptCharacters: Int

    public init(
        sampleRate: Double = 16_000,
        activationDurationSeconds: Double = 5.0,
        ongoingMinimumBufferedSeconds: Double = 3.0,
        minimumStepSeconds: Double = 1.2,
        maxUncommittedSeconds: Double = 24.0,
        hardMaxUncommittedSeconds: Double = 28.0,
        minRightContextWords: Int = 2,
        minRightContextSeconds: Double = 0.8,
        minCommitWords: Int = 3,
        minHoldbackWords: Int = 4,
        exactGapMinimumSeconds: Double = 0.12,
        tightOverlapSeconds: Double = 0.4,
        interpolatedOverlapSeconds: Double = 2.0,
        maxContextPromptCharacters: Int = 260
    ) {
        self.sampleRate = sampleRate
        self.activationDurationSeconds = activationDurationSeconds
        self.ongoingMinimumBufferedSeconds = ongoingMinimumBufferedSeconds
        self.minimumStepSeconds = minimumStepSeconds
        self.maxUncommittedSeconds = maxUncommittedSeconds
        self.hardMaxUncommittedSeconds = hardMaxUncommittedSeconds
        self.minRightContextWords = minRightContextWords
        self.minRightContextSeconds = minRightContextSeconds
        self.minCommitWords = minCommitWords
        self.minHoldbackWords = minHoldbackWords
        self.exactGapMinimumSeconds = exactGapMinimumSeconds
        self.tightOverlapSeconds = tightOverlapSeconds
        self.interpolatedOverlapSeconds = interpolatedOverlapSeconds
        self.maxContextPromptCharacters = maxContextPromptCharacters
    }

    public static let `default` = ContinuousTranscriptionConfiguration()

    public var activationSampleCount: Int {
        Int((activationDurationSeconds * sampleRate).rounded())
    }

    public var ongoingMinimumSampleCount: Int {
        Int((ongoingMinimumBufferedSeconds * sampleRate).rounded())
    }

    public var minimumStepSampleCount: Int {
        Int((minimumStepSeconds * sampleRate).rounded())
    }
}

public struct IncrementalCommitDecision: Equatable, Sendable {
    public let insertionText: String
    public let processedChunk: String
    public let trimThroughAbsoluteOffset: Int
    public let isSentenceComplete: Bool

    public init(
        insertionText: String,
        processedChunk: String,
        trimThroughAbsoluteOffset: Int,
        isSentenceComplete: Bool
    ) {
        self.insertionText = insertionText
        self.processedChunk = processedChunk
        self.trimThroughAbsoluteOffset = trimThroughAbsoluteOffset
        self.isSentenceComplete = isSentenceComplete
    }
}

public struct ContinuousFinalizationResult: Equatable, Sendable {
    public let insertionText: String
    public let fullTranscript: String

    public init(insertionText: String, fullTranscript: String) {
        self.insertionText = insertionText
        self.fullTranscript = fullTranscript
    }
}

public struct ContinuousTranscriptionSession: Sendable {
    private struct TimedToken: Equatable, Sendable {
        let rawText: String
        let normalized: String
        let startTime: Double
        let endTime: Double
        let isExactStart: Bool
        let isExactEnd: Bool
        let endsSentence: Bool
        let endsClause: Bool
    }

    // Words that start multi-word spoken commands or self-corrections; never split immediately after these.
    private static let nonSplittableLeadWords: Set<String> = [
        "new", "next", "line", "bullet", "numbered", "number", "item", "point",
        "open", "close", "begin", "end", "all", "question", "exclamation",
        "full", "at", "em", "en", "forward", "dot", "scratch",
        "neue", "neuer", "nächste", "nächster", "nummerierter", "nummer", "punkt",
        "linke", "rechte", "klammer", "eckige", "geschweifte", "anführungszeichen",
        "umgekehrter", "streich", "streiche",
    ]

    private static let selfCorrectionLeadWords: Set<String> = [
        "scratch", "streich", "streiche",
    ]

    public let configuration: ContinuousTranscriptionConfiguration
    public private(set) var committedProcessedText: String = ""
    public private(set) var committedRawTail: String = ""
    public private(set) var didCommitAnyChunk: Bool = false

    private var previousHypothesis: [TimedToken] = []
    private var overlapAnchorWords: [String] = []
    private var lastCommittedEndedSentence: Bool = false
    private var hasExplicitOverlap: Bool = false
    private var overlapMaxTimeSeconds: Double = 0

    public init(configuration: ContinuousTranscriptionConfiguration = .default) {
        self.configuration = configuration
    }

    public var contextPrompt: String? {
        committedRawTail.isEmpty ? nil : committedRawTail
    }

    public mutating func processIncrementalPass(
        output: TranscriptionOutput,
        snapshotBaseOffset: Int,
        snapshotSampleCount: Int,
        model: SpeechModelDescriptor,
        settings: DictationSettings
    ) -> IncrementalCommitDecision? {
        let totalDuration = Double(snapshotSampleCount) / configuration.sampleRate
        let extracted = Self.extractTokens(from: output, totalDurationSeconds: totalDuration)
        let uncommitted = stripOverlapPrefix(from: extracted)
        guard !uncommitted.isEmpty else {
            return nil
        }

        let agreedCount = longestAgreedPrefixCount(previous: previousHypothesis, current: uncommitted)
        guard
            let selection = selectCommitBoundary(
                in: uncommitted,
                agreedCount: agreedCount,
                snapshotDuration: totalDuration
            )
        else {
            previousHypothesis = uncommitted
            return nil
        }

        let commitTokens = Array(uncommitted[0...selection.endIndex])
        let remainingTokens = Array(uncommitted[(selection.endIndex + 1)...])
        let rawCommitText = commitTokens.map(\.rawText).joined(separator: " ")

        let processedChunk = DictationTextPipeline.process(
            rawCommitText,
            model: model,
            settings: settings,
            context: DictationTextPipelineContext(
                isFinalChunk: false,
                previousCommittedText: committedProcessedText
            )
        )

        let insertionText = DictationTextPipeline.incrementalInsertionText(
            processedChunk,
            after: committedProcessedText,
            settings: settings,
            isFinalChunk: false
        )

        if !processedChunk.isEmpty {
            let separator = DictationTextPipeline.joinSeparator(between: committedProcessedText, and: processedChunk)
            committedProcessedText += separator + processedChunk
        }
        appendCommittedRawTail(rawCommitText)

        let trimPlan = computeTrimPlan(
            commitTokens: commitTokens,
            firstRemaining: remainingTokens.first,
            snapshotBaseOffset: snapshotBaseOffset,
            snapshotSampleCount: snapshotSampleCount
        )

        previousHypothesis = remainingTokens
        overlapAnchorWords = trimPlan.overlapAnchorWords
        lastCommittedEndedSentence = commitTokens.last?.endsSentence ?? false
        hasExplicitOverlap = trimPlan.hasExplicitOverlap
        overlapMaxTimeSeconds = trimPlan.overlapMaxTimeSeconds
        didCommitAnyChunk = true

        return IncrementalCommitDecision(
            insertionText: insertionText,
            processedChunk: processedChunk,
            trimThroughAbsoluteOffset: trimPlan.trimThroughAbsoluteOffset,
            isSentenceComplete: selection.isSentenceComplete
        )
    }

    public mutating func finalize(
        output: TranscriptionOutput,
        remainingSampleCount: Int,
        model: SpeechModelDescriptor,
        settings: DictationSettings
    ) -> ContinuousFinalizationResult {
        let totalDuration = Double(remainingSampleCount) / configuration.sampleRate
        let extracted = Self.extractTokens(from: output, totalDurationSeconds: totalDuration)
        let uncommitted = stripOverlapPrefix(from: extracted)
        let rawRemainingText = uncommitted.map(\.rawText).joined(separator: " ")

        let processedFinal = DictationTextPipeline.process(
            rawRemainingText,
            model: model,
            settings: settings,
            context: DictationTextPipelineContext(
                isFinalChunk: true,
                previousCommittedText: committedProcessedText
            )
        )

        let insertionText = DictationTextPipeline.incrementalInsertionText(
            processedFinal,
            after: committedProcessedText,
            settings: settings,
            isFinalChunk: true
        )

        if !processedFinal.isEmpty {
            let separator = DictationTextPipeline.joinSeparator(between: committedProcessedText, and: processedFinal)
            committedProcessedText += separator + processedFinal
        }

        return ContinuousFinalizationResult(
            insertionText: insertionText,
            fullTranscript: committedProcessedText.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    // MARK: - Boundary Selection

    private struct BoundarySelection {
        let endIndex: Int
        let isSentenceComplete: Bool
    }

    private func selectCommitBoundary(
        in tokens: [TimedToken],
        agreedCount: Int,
        snapshotDuration: Double
    ) -> BoundarySelection? {
        if let sentenceIndex = selectConfirmedSentenceBoundary(
            in: tokens,
            agreedCount: agreedCount,
            snapshotDuration: snapshotDuration
        ) {
            return BoundarySelection(endIndex: sentenceIndex, isSentenceComplete: true)
        }

        if snapshotDuration >= configuration.maxUncommittedSeconds,
            agreedCount > configuration.minHoldbackWords + 1
        {
            let maxIndex = agreedCount - configuration.minHoldbackWords - 1
            if let fallbackIndex = selectRunOnBoundary(in: tokens, maxIndex: maxIndex) {
                return BoundarySelection(endIndex: fallbackIndex, isSentenceComplete: false)
            }
        }

        if snapshotDuration >= configuration.hardMaxUncommittedSeconds,
            tokens.count > configuration.minHoldbackWords + 2
        {
            let maxIndex = tokens.count - configuration.minHoldbackWords - 1
            if let fallbackIndex = selectRunOnBoundary(in: tokens, maxIndex: maxIndex) {
                return BoundarySelection(endIndex: fallbackIndex, isSentenceComplete: false)
            }
        }

        return nil
    }

    private func selectConfirmedSentenceBoundary(
        in tokens: [TimedToken],
        agreedCount: Int,
        snapshotDuration: Double
    ) -> Int? {
        guard agreedCount > 0 else {
            return nil
        }

        var candidate = agreedCount - 1
        while candidate >= 0 {
            let token = tokens[candidate]
            if token.endsSentence,
                candidate + 1 >= configuration.minCommitWords
            {
                let remainingCount = tokens.count - (candidate + 1)
                let hasEnoughWords = remainingCount >= configuration.minRightContextWords
                // Require both LocalAgreement-2 on at least one word past the period and sufficient trailing audio
                // so a mid-sentence thinking pause cannot trigger a premature commit on the first continuation pass.
                let hasConfirmedContinuation =
                    agreedCount > candidate + 1
                    && (snapshotDuration - token.endTime) >= configuration.minRightContextSeconds
                if hasEnoughWords,
                    hasConfirmedContinuation,
                    tokens[candidate + 1].rawText.first?.isLowercase != true,
                    !isFollowedBySelfCorrection(after: candidate, in: tokens)
                {
                    return candidate
                }
            }
            candidate -= 1
        }
        return nil
    }

    private func selectRunOnBoundary(in tokens: [TimedToken], maxIndex: Int) -> Int? {
        guard maxIndex >= configuration.minCommitWords - 1 else {
            return nil
        }

        var clauseCandidate = maxIndex
        while clauseCandidate >= configuration.minCommitWords - 1 {
            if tokens[clauseCandidate].endsClause,
                isSafeNonSentenceSplit(at: clauseCandidate, in: tokens)
            {
                return clauseCandidate
            }
            clauseCandidate -= 1
        }

        var wordCandidate = maxIndex
        while wordCandidate >= configuration.minCommitWords - 1 {
            if isSafeNonSentenceSplit(at: wordCandidate, in: tokens) {
                return wordCandidate
            }
            wordCandidate -= 1
        }
        return nil
    }

    private func isSafeNonSentenceSplit(at index: Int, in tokens: [TimedToken]) -> Bool {
        guard !Self.nonSplittableLeadWords.contains(tokens[index].normalized) else {
            return false
        }
        return !isFollowedBySelfCorrection(after: index, in: tokens)
    }

    private func isFollowedBySelfCorrection(after index: Int, in tokens: [TimedToken]) -> Bool {
        let lookaheadEnd = min(tokens.count, index + 4)
        guard index + 1 < lookaheadEnd else {
            return false
        }
        for nextIndex in (index + 1)..<lookaheadEnd
        where Self.selfCorrectionLeadWords.contains(tokens[nextIndex].normalized) {
            return true
        }
        return false
    }

    // MARK: - Overlap & Agreement

    private func longestAgreedPrefixCount(previous: [TimedToken], current: [TimedToken]) -> Int {
        let limit = min(previous.count, current.count)
        var count = 0
        while count < limit {
            let lhs = previous[count]
            let rhs = current[count]
            guard lhs.normalized == rhs.normalized, lhs.endsSentence == rhs.endsSentence else {
                break
            }
            count += 1
        }
        return count
    }

    private func stripOverlapPrefix(from tokens: [TimedToken]) -> [TimedToken] {
        guard !overlapAnchorWords.isEmpty, !tokens.isEmpty else {
            return tokens
        }

        let maxMatch = min(overlapAnchorWords.count, tokens.count)
        if maxMatch >= 1 {
            for length in stride(from: maxMatch, through: 1, by: -1) {
                if length == 1 {
                    // Only strip a single echoed word when overlap was intentional, within the tight overlap
                    // window, and matching sentence-end status so intentional repetitions ("Right. Right, so...") stay.
                    guard hasExplicitOverlap,
                        tokens[0].endTime <= min(1.0, overlapMaxTimeSeconds),
                        tokens[0].endsSentence == lastCommittedEndedSentence
                    else {
                        continue
                    }
                } else {
                    guard tokens[length - 1].startTime <= overlapMaxTimeSeconds else {
                        continue
                    }
                }
                if suffixMatchesPrefix(anchorCount: length, tokens: tokens, tokenOffset: 0, dropAnchorTail: 0) {
                    return Array(tokens.dropFirst(length))
                }
            }
        }

        // Tolerate one dropped trailing word in the overlapped anchor when >=2 consecutive anchor words match.
        if overlapAnchorWords.count >= 3, tokens.count >= 2 {
            let maxDroppedTailMatch = min(overlapAnchorWords.count - 1, tokens.count)
            for length in stride(from: maxDroppedTailMatch, through: 2, by: -1)
            where tokens[length - 1].startTime <= overlapMaxTimeSeconds {
                if suffixMatchesPrefix(anchorCount: length, tokens: tokens, tokenOffset: 0, dropAnchorTail: 1) {
                    return Array(tokens.dropFirst(length))
                }
            }
        }

        // Tolerate one clipped half-word right at t=0 of a trimmed buffer when >=2 anchor words follow.
        if tokens.count >= 3 {
            let shiftedMax = min(overlapAnchorWords.count, tokens.count - 1)
            if shiftedMax >= 2 {
                for length in stride(from: shiftedMax, through: 2, by: -1)
                where tokens[length].startTime <= overlapMaxTimeSeconds {
                    if suffixMatchesPrefix(anchorCount: length, tokens: tokens, tokenOffset: 1, dropAnchorTail: 0) {
                        return Array(tokens.dropFirst(length + 1))
                    }
                }
            }
        }

        return tokens
    }

    private func suffixMatchesPrefix(
        anchorCount: Int,
        tokens: [TimedToken],
        tokenOffset: Int,
        dropAnchorTail: Int
    ) -> Bool {
        let anchorEnd = overlapAnchorWords.count - dropAnchorTail
        let anchorStart = anchorEnd - anchorCount
        guard anchorStart >= 0 else {
            return false
        }
        for offset in 0..<anchorCount
        where overlapAnchorWords[anchorStart + offset] != tokens[tokenOffset + offset].normalized {
            return false
        }
        return true
    }

    // MARK: - Audio Trim Planning

    private struct TrimPlan {
        let trimThroughAbsoluteOffset: Int
        let overlapAnchorWords: [String]
        let hasExplicitOverlap: Bool
        let overlapMaxTimeSeconds: Double
    }

    private func computeTrimPlan(
        commitTokens: [TimedToken],
        firstRemaining: TimedToken?,
        snapshotBaseOffset: Int,
        snapshotSampleCount: Int
    ) -> TrimPlan {
        guard let lastCommitted = commitTokens.last else {
            return TrimPlan(
                trimThroughAbsoluteOffset: snapshotBaseOffset,
                overlapAnchorWords: overlapAnchorWords,
                hasExplicitOverlap: hasExplicitOverlap,
                overlapMaxTimeSeconds: overlapMaxTimeSeconds
            )
        }

        let maxAbsoluteOffset = snapshotBaseOffset + snapshotSampleCount

        if let nextToken = firstRemaining,
            lastCommitted.isExactEnd,
            nextToken.isExactStart,
            (nextToken.startTime - lastCommitted.endTime) >= configuration.exactGapMinimumSeconds
        {
            let cutSeconds = (lastCommitted.endTime + nextToken.startTime) / 2.0
            let trimOffset = min(
                maxAbsoluteOffset,
                snapshotBaseOffset + max(0, Int((cutSeconds * configuration.sampleRate).rounded()))
            )
            return TrimPlan(
                trimThroughAbsoluteOffset: trimOffset,
                overlapAnchorWords: [],
                hasExplicitOverlap: false,
                overlapMaxTimeSeconds: 0
            )
        }

        let margin =
            lastCommitted.isExactEnd
            ? configuration.tightOverlapSeconds
            : configuration.interpolatedOverlapSeconds
        let cutSeconds = max(0, lastCommitted.endTime - margin)
        let trimOffset = min(
            maxAbsoluteOffset,
            snapshotBaseOffset + max(0, Int((cutSeconds * configuration.sampleRate).rounded()))
        )

        let committedNormalized = commitTokens.map(\.normalized)
        if trimOffset <= snapshotBaseOffset {
            let combined = (overlapAnchorWords + committedNormalized).suffix(64)
            return TrimPlan(
                trimThroughAbsoluteOffset: snapshotBaseOffset,
                overlapAnchorWords: Array(combined),
                hasExplicitOverlap: true,
                overlapMaxTimeSeconds: lastCommitted.endTime + 1.5
            )
        }

        let overlapWindowStart = max(0, cutSeconds - 1.0)
        var tailWords =
            commitTokens
            .filter { $0.endTime >= overlapWindowStart }
            .map(\.normalized)
        if tailWords.count < min(commitTokens.count, 8) {
            tailWords = Array(committedNormalized.suffix(8))
        }
        if tailWords.count > 16 {
            tailWords = Array(tailWords.suffix(16))
        }

        let overlapSpan = max(0, lastCommitted.endTime - cutSeconds)
        return TrimPlan(
            trimThroughAbsoluteOffset: trimOffset,
            overlapAnchorWords: tailWords,
            hasExplicitOverlap: true,
            overlapMaxTimeSeconds: overlapSpan + 1.5
        )
    }

    private mutating func appendCommittedRawTail(_ rawCommitText: String) {
        let trimmed = rawCommitText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return
        }
        let combined = committedRawTail.isEmpty ? trimmed : "\(committedRawTail) \(trimmed)"
        let limit = configuration.maxContextPromptCharacters
        guard combined.count > limit else {
            committedRawTail = combined
            return
        }
        let dropCount = combined.count - limit
        let cutIndex = combined.index(combined.startIndex, offsetBy: dropCount)
        if let spaceIndex = combined[cutIndex...].firstIndex(where: \.isWhitespace) {
            committedRawTail = String(combined[combined.index(after: spaceIndex)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            committedRawTail = String(combined[cutIndex...])
        }
    }

    // MARK: - Tokenization & Timing Extraction

    private static func extractTokens(
        from output: TranscriptionOutput,
        totalDurationSeconds: Double
    ) -> [TimedToken] {
        let safeTotalDuration = max(0, totalDurationSeconds)
        if output.segments.isEmpty {
            return interpolatedTokens(
                from: output.text,
                startTime: 0,
                endTime: safeTotalDuration,
                segmentHasExactBounds: false
            )
        }

        var tokens: [TimedToken] = []
        for segment in output.segments {
            let textParts = splitWhitespaceTokens(segment.text)
            guard !textParts.isEmpty else {
                continue
            }

            let segStart = max(0, segment.startTime)
            let segEnd = max(segStart, segment.endTime)

            if !segment.words.isEmpty {
                let isOneToOne = segment.words.count == textParts.count
                for (index, rawText) in textParts.enumerated() {
                    let wordTiming: TimedTranscriptWord
                    if isOneToOne {
                        wordTiming = segment.words[index]
                    } else {
                        let mappedIndex = min(
                            segment.words.count - 1,
                            (index * segment.words.count) / max(1, textParts.count)
                        )
                        wordTiming = segment.words[mappedIndex]
                    }
                    let start = max(0, wordTiming.startTime)
                    let end = max(start, wordTiming.endTime)
                    tokens.append(
                        makeToken(
                            rawText: rawText,
                            startTime: start,
                            endTime: end,
                            isExactStart: isOneToOne || index == 0,
                            isExactEnd: isOneToOne || index == textParts.count - 1
                        )
                    )
                }
            } else {
                tokens.append(
                    contentsOf: interpolatedTokens(
                        from: segment.text,
                        startTime: segStart,
                        endTime: segEnd,
                        segmentHasExactBounds: true
                    )
                )
            }
        }
        return tokens
    }

    private static func interpolatedTokens(
        from text: String,
        startTime: Double,
        endTime: Double,
        segmentHasExactBounds: Bool
    ) -> [TimedToken] {
        let parts = splitWhitespaceTokens(text)
        guard !parts.isEmpty else {
            return []
        }
        let duration = max(0, endTime - startTime)
        let totalWeight = parts.reduce(0) { $0 + max(1, $1.count) }
        var cursorWeight = 0
        var tokens: [TimedToken] = []
        tokens.reserveCapacity(parts.count)

        for (index, rawText) in parts.enumerated() {
            let weight = max(1, rawText.count)
            let tokenStart = startTime + duration * (Double(cursorWeight) / Double(totalWeight))
            cursorWeight += weight
            let tokenEnd = startTime + duration * (Double(cursorWeight) / Double(totalWeight))
            tokens.append(
                makeToken(
                    rawText: rawText,
                    startTime: tokenStart,
                    endTime: tokenEnd,
                    isExactStart: segmentHasExactBounds && index == 0,
                    isExactEnd: segmentHasExactBounds && index == parts.count - 1
                )
            )
        }
        return tokens
    }

    private static func makeToken(
        rawText: String,
        startTime: Double,
        endTime: Double,
        isExactStart: Bool,
        isExactEnd: Bool
    ) -> TimedToken {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let endsSentence = SentencePunctuationProcessor.isSentenceTerminatingToken(trimmed)
        let endsClause: Bool
        if let last = trimmed.last {
            endsClause = ",;:—–".contains(last)
        } else {
            endsClause = false
        }
        return TimedToken(
            rawText: trimmed,
            normalized: normalizeWord(trimmed),
            startTime: startTime,
            endTime: endTime,
            isExactStart: isExactStart,
            isExactEnd: isExactEnd,
            endsSentence: endsSentence,
            endsClause: endsClause
        )
    }

    private static func splitWhitespaceTokens(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func normalizeWord(_ token: String) -> String {
        var result = ""
        result.reserveCapacity(token.count)
        for char in token {
            if char.isLetter || char.isNumber {
                result.append(contentsOf: char.lowercased())
            } else if char == "'" || char == "’" {
                result.append("'")
            }
        }
        return result.isEmpty ? token.lowercased() : result
    }
}
