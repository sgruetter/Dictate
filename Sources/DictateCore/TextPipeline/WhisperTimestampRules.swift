import Foundation

public struct WhisperTimestampSpecialTokens: Equatable, Sendable {
    public let endToken: Int
    public let noTimestampsToken: Int
    public let timeTokenBegin: Int
    public let transcribeToken: Int
    public let translateToken: Int

    public init(
        endToken: Int,
        noTimestampsToken: Int,
        timeTokenBegin: Int,
        transcribeToken: Int,
        translateToken: Int
    ) {
        self.endToken = endToken
        self.noTimestampsToken = noTimestampsToken
        self.timeTokenBegin = timeTokenBegin
        self.transcribeToken = transcribeToken
        self.translateToken = translateToken
    }
}

/// Applies Whisper timestamp decoding rules when prompt tokens shift the task token past index 2.
public enum WhisperTimestampRules {
    public static func apply<T: BinaryFloatingPoint>(
        to logits: UnsafeMutableBufferPointer<T>,
        tokens: [Int],
        specialTokens: WhisperTimestampSpecialTokens
    ) {
        // WhisperKit's built-in TimestampRulesFilter only checks tokens.prefix(3) for the task token,
        // leaving timestamp rules disabled whenever promptTokens precede <|startoftranscript|>.
        let builtInActive = tokens.prefix(3).contains {
            $0 == specialTokens.transcribeToken || $0 == specialTokens.translateToken
        }
        guard !builtInActive else {
            return
        }

        guard
            let taskIndex = tokens.lastIndex(where: {
                $0 == specialTokens.transcribeToken || $0 == specialTokens.translateToken
            })
        else {
            return
        }

        let tokenAfterTask = taskIndex + 1
        if tokenAfterTask < tokens.count, tokens[tokenAfterTask] == specialTokens.noTimestampsToken {
            return
        }

        let sampleBegin = taskIndex + 2
        guard sampleBegin <= tokens.count else {
            return
        }

        let vocabCount = logits.count
        let timeTokenBegin = specialTokens.timeTokenBegin
        guard timeTokenBegin > 0, timeTokenBegin < vocabCount else {
            return
        }

        if specialTokens.noTimestampsToken >= 0, specialTokens.noTimestampsToken < vocabCount {
            logits[specialTokens.noTimestampsToken] = -T.infinity
        }

        if tokens.count > sampleBegin {
            let sampled = tokens[sampleBegin...]
            let lastWasTimestamp = sampled.last.map { $0 >= timeTokenBegin } ?? false
            let penultimateWasTimestamp: Bool
            if sampled.count < 2 {
                penultimateWasTimestamp = true
            } else {
                let penultimateIndex = sampled.index(before: sampled.index(before: sampled.endIndex))
                penultimateWasTimestamp = sampled[penultimateIndex] >= timeTokenBegin
            }

            if lastWasTimestamp {
                if penultimateWasTimestamp {
                    for index in timeTokenBegin..<vocabCount {
                        logits[index] = -T.infinity
                    }
                } else {
                    let endUpper = min(max(0, specialTokens.endToken), vocabCount)
                    for index in 0..<endUpper {
                        logits[index] = -T.infinity
                    }
                }
            }

            if let lastTimestamp = sampled.last(where: { $0 >= timeTokenBegin }) {
                let minAllowed =
                    (lastWasTimestamp && !penultimateWasTimestamp) ? lastTimestamp : (lastTimestamp + 1)
                let upper = min(max(timeTokenBegin, minAllowed), vocabCount)
                for index in timeTokenBegin..<upper {
                    logits[index] = -T.infinity
                }
            }
        }

        var maxLogit: Float = -.infinity
        for index in 0..<vocabCount {
            let value = Float(logits[index])
            if value > maxLogit {
                maxLogit = value
            }
        }
        guard maxLogit.isFinite else {
            return
        }

        var maxNonTimestamp: Float = -.infinity
        for index in 0..<timeTokenBegin {
            let value = Float(logits[index])
            if value > maxNonTimestamp {
                maxNonTimestamp = value
            }
        }

        var timestampExpSum: Float = 0
        for index in timeTokenBegin..<vocabCount {
            let value = Float(logits[index])
            if value.isFinite {
                timestampExpSum += exp(value - maxLogit)
            }
        }
        let timestampLogSumExp = timestampExpSum > 0 ? (maxLogit + log(timestampExpSum)) : -.infinity
        if timestampLogSumExp > maxNonTimestamp {
            for index in 0..<timeTokenBegin {
                logits[index] = -T.infinity
            }
        }
    }
}
