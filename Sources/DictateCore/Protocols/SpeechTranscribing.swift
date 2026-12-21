import Foundation

public enum SpeechEngineError: LocalizedError, Equatable, Sendable {
    case modelNotDownloaded(String)
    case downloadFailed(String)
    case loadFailed(String)
    case transcriptionFailed(String)
    case deleteFailed(String)

    public var errorDescription: String? {
        switch self {
        case .modelNotDownloaded(let name):
            return "\(name) is not downloaded. Download it in Settings -> Models."
        case .downloadFailed(let detail):
            return "Model download failed: \(detail)"
        case .loadFailed(let detail):
            return "Could not load speech model: \(detail)"
        case .transcriptionFailed(let detail):
            return "Transcription failed: \(detail)"
        case .deleteFailed(let detail):
            return "Could not delete model: \(detail)"
        }
    }
}

public struct TimedTranscriptWord: Equatable, Sendable {
    public let text: String
    public let startTime: Double
    public let endTime: Double

    public init(text: String, startTime: Double, endTime: Double) {
        self.text = text
        self.startTime = startTime
        self.endTime = endTime
    }
}

public struct TimedTranscriptSegment: Equatable, Sendable {
    public let text: String
    public let startTime: Double
    public let endTime: Double
    public let words: [TimedTranscriptWord]

    public init(
        text: String,
        startTime: Double,
        endTime: Double,
        words: [TimedTranscriptWord] = []
    ) {
        self.text = text
        self.startTime = startTime
        self.endTime = endTime
        self.words = words
    }
}

public struct TranscriptionOutput: Equatable, Sendable {
    public let text: String
    public let segments: [TimedTranscriptSegment]

    public init(text: String, segments: [TimedTranscriptSegment] = []) {
        self.text = text
        self.segments = segments
    }
}

public protocol SpeechTranscribing: Sendable {
    func status(for model: SpeechModelDescriptor) async -> SpeechModelStatus
    func downloadModel(
        _ model: SpeechModelDescriptor,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws
    func deleteModel(_ model: SpeechModelDescriptor) async throws
    func loadModel(_ model: SpeechModelDescriptor) async throws
    func unloadAllModels() async
    func transcribe(
        samples: [Float],
        model: SpeechModelDescriptor,
        languageCode: String?,
        vocabulary: [VocabularyEntry]
    ) async throws -> String
    func transcribeDetailed(
        samples: [Float],
        model: SpeechModelDescriptor,
        languageCode: String?,
        vocabulary: [VocabularyEntry],
        contextPrompt: String?
    ) async throws -> TranscriptionOutput
}

extension SpeechTranscribing {
    public func transcribeDetailed(
        samples: [Float],
        model: SpeechModelDescriptor,
        languageCode: String?,
        vocabulary: [VocabularyEntry],
        contextPrompt: String?
    ) async throws -> TranscriptionOutput {
        _ = contextPrompt
        let text = try await transcribe(
            samples: samples,
            model: model,
            languageCode: languageCode,
            vocabulary: vocabulary
        )
        return TranscriptionOutput(text: text)
    }
}
