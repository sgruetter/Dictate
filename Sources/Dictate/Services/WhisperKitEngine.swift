import CoreML
import DictateCore
import Foundation
@preconcurrency import WhisperKit

private struct PromptAwareTimestampRulesFilter: LogitsFiltering, Sendable {
    let specialTokens: WhisperTimestampSpecialTokens

    func filterLogits(_ logits: MLMultiArray, withTokens tokens: [Int]) -> MLMultiArray {
        guard logits.strides.last?.intValue == 1 else {
            return logits
        }
        let count = logits.count
        switch logits.dataType {
        case .float16:
            let pointer = logits.dataPointer.assumingMemoryBound(to: Float16.self)
            WhisperTimestampRules.apply(
                to: UnsafeMutableBufferPointer(start: pointer, count: count),
                tokens: tokens,
                specialTokens: specialTokens
            )
        case .float32:
            let pointer = logits.dataPointer.assumingMemoryBound(to: Float.self)
            WhisperTimestampRules.apply(
                to: UnsafeMutableBufferPointer(start: pointer, count: count),
                tokens: tokens,
                specialTokens: specialTokens
            )
        default:
            break
        }
        return logits
    }
}

public actor WhisperKitEngine {
    private static let completionMarkerName = ".dictate-complete"
    // Keep vocabulary prompts safely below Whisper's 224-token prompt window.
    private static let maxPromptTokenCount = 180

    private let layout: ModelStorageLayout
    private var loadedModelID: String?
    private var whisperKit: WhisperKit?
    private var loadGeneration: UInt64 = 0

    public init(layout: ModelStorageLayout = ModelStorageLayout()) {
        self.layout = layout
    }

    public func status(for model: SpeechModelDescriptor) -> SpeechModelStatus {
        guard let variant = model.whisperVariant else {
            return .notDownloaded
        }
        if loadedModelID == model.id, whisperKit != nil {
            return .loaded
        }
        return existingModelFolder(for: variant) != nil ? .downloaded : .notDownloaded
    }

    public func downloadModel(
        _ model: SpeechModelDescriptor,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        guard let variant = model.whisperVariant, let expectedFolder = layout.whisperModelFolder(for: variant) else {
            throw SpeechEngineError.downloadFailed("Unsupported Whisper model: \(model.id)")
        }
        try PrivateFileWriter.ensurePrivateDirectory(at: layout.rootDirectory)
        try PrivateFileWriter.ensurePrivateDirectory(at: layout.whisperRootDirectory)

        let existedCompleteBefore = existingModelFolder(for: variant) != nil

        do {
            let downloadedFolder = try await WhisperKit.download(
                variant: variant,
                downloadBase: layout.whisperRootDirectory,
                progressCallback: { progress in
                    onProgress(progress.fractionCompleted)
                }
            )
            try Task.checkCancellation()
            guard layout.isContainedModelDirectory(downloadedFolder) else {
                throw SpeechEngineError.downloadFailed("Downloaded model path is outside Dictate models directory.")
            }
            let markerURL = downloadedFolder.appendingPathComponent(Self.completionMarkerName)
            try PrivateFileWriter.writeAtomically(Data("ok\n".utf8), to: markerURL)
            onProgress(1.0)
        } catch {
            if !existedCompleteBefore, layout.isContainedModelDirectory(expectedFolder) {
                try? FileManager.default.removeItem(at: expectedFolder)
            }
            if Self.isCancellation(error) {
                throw CancellationError()
            }
            throw SpeechEngineError.downloadFailed(error.localizedDescription)
        }
    }

    public func deleteModel(_ model: SpeechModelDescriptor) async throws {
        guard let variant = model.whisperVariant, let folder = layout.whisperModelFolder(for: variant) else {
            return
        }
        if loadedModelID == model.id {
            await unloadAllModels()
        }
        guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else {
            return
        }
        guard layout.isContainedModelDirectory(folder) else {
            throw SpeechEngineError.deleteFailed("Refused to delete path outside the Dictate models directory.")
        }
        do {
            try FileManager.default.removeItem(at: folder)
        } catch {
            throw SpeechEngineError.deleteFailed(error.localizedDescription)
        }
    }

    public func loadModel(_ model: SpeechModelDescriptor) async throws {
        guard let variant = model.whisperVariant else {
            throw SpeechEngineError.loadFailed("Unsupported Whisper model: \(model.id)")
        }
        if loadedModelID == model.id, whisperKit != nil {
            return
        }
        guard let folder = existingModelFolder(for: variant) else {
            throw SpeechEngineError.modelNotDownloaded(model.displayName)
        }
        guard layout.isContainedModelDirectory(folder) else {
            throw SpeechEngineError.loadFailed("Refused to load model outside the Dictate models directory.")
        }

        await unloadAllModels()
        loadGeneration &+= 1
        let generation = loadGeneration

        do {
            let config = WhisperKitConfig(
                model: variant,
                downloadBase: layout.whisperRootDirectory,
                modelFolder: folder.path(percentEncoded: false),
                verbose: false,
                logLevel: .error,
                prewarm: true,
                load: true,
                download: false
            )
            let pipe = try await WhisperKit(config)
            if Task.isCancelled || loadGeneration != generation {
                await pipe.unloadModels()
                throw CancellationError()
            }
            if let specialTokens = pipe.tokenizer?.specialTokens {
                let mapped = WhisperTimestampSpecialTokens(
                    endToken: specialTokens.endToken,
                    noTimestampsToken: specialTokens.noTimestampsToken,
                    timeTokenBegin: specialTokens.timeTokenBegin,
                    transcribeToken: specialTokens.transcribeToken,
                    translateToken: specialTokens.translateToken
                )
                pipe.textDecoder.logitsFilters = [PromptAwareTimestampRulesFilter(specialTokens: mapped)]
            }
            whisperKit = pipe
            loadedModelID = model.id
        } catch {
            if Self.isCancellation(error) {
                throw CancellationError()
            }
            throw SpeechEngineError.loadFailed(error.localizedDescription)
        }
    }

    public func unloadAllModels() async {
        loadGeneration &+= 1
        let previousPipe = whisperKit
        whisperKit = nil
        loadedModelID = nil
        if let previousPipe {
            await previousPipe.unloadModels()
        }
    }

    public func transcribe(
        samples: [Float],
        model: SpeechModelDescriptor,
        languageCode: String?,
        vocabulary: [VocabularyEntry] = []
    ) async throws -> String {
        let output = try await performTranscribe(
            samples: samples,
            model: model,
            languageCode: languageCode,
            vocabulary: vocabulary,
            contextPrompt: nil,
            includeTimestamps: false
        )
        return output.text
    }

    public func transcribeDetailed(
        samples: [Float],
        model: SpeechModelDescriptor,
        languageCode: String?,
        vocabulary: [VocabularyEntry] = [],
        contextPrompt: String? = nil
    ) async throws -> TranscriptionOutput {
        try await performTranscribe(
            samples: samples,
            model: model,
            languageCode: languageCode,
            vocabulary: vocabulary,
            contextPrompt: contextPrompt,
            includeTimestamps: true
        )
    }

    private func performTranscribe(
        samples: [Float],
        model: SpeechModelDescriptor,
        languageCode: String?,
        vocabulary: [VocabularyEntry],
        contextPrompt: String?,
        includeTimestamps: Bool
    ) async throws -> TranscriptionOutput {
        if loadedModelID != model.id || whisperKit == nil {
            try await loadModel(model)
        }
        guard loadedModelID == model.id, let pipe = whisperKit else {
            throw SpeechEngineError.loadFailed("WhisperKit is not initialized.")
        }

        let promptTokens = Self.encodePrompt(
            vocabulary: vocabulary,
            contextPrompt: contextPrompt,
            using: pipe.tokenizer
        )
        let options = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: languageCode,
            temperatureFallbackCount: 2,
            detectLanguage: languageCode == nil,
            skipSpecialTokens: true,
            withoutTimestamps: false,
            wordTimestamps: false,
            promptTokens: promptTokens,
            suppressBlank: true
        )

        do {
            let results = try await pipe.transcribe(audioArray: samples, decodeOptions: options)
            let specialTokenBegin = pipe.tokenizer?.specialTokens.specialTokenBegin ?? Int.max
            let decodedSegments = results.flatMap(\.segments).map { segment in
                Self.makeDecodedSegment(segment, specialTokenBegin: specialTokenBegin)
            }
            let filteredSegments = WhisperTranscriptFilter.filter(
                segments: decodedSegments,
                samples: samples,
                vocabulary: vocabulary
            )
            let combinedText = filteredSegments.map(\.text).joined(separator: " ")
            guard includeTimestamps else {
                return TranscriptionOutput(text: combinedText)
            }
            return TranscriptionOutput(text: combinedText, segments: filteredSegments)
        } catch {
            if Self.isCancellation(error) {
                throw CancellationError()
            }
            throw SpeechEngineError.transcriptionFailed(error.localizedDescription)
        }
    }

    private static func makeDecodedSegment(
        _ segment: TranscriptionSegment,
        specialTokenBegin: Int
    ) -> WhisperDecodedSegment {
        // Compute word-token log probabilities directly because WhisperKit averages in 0.0 prefill logprobs.
        var firstWordLogProb: Float?
        var logProbSum: Float = 0
        var wordTokenCount = 0
        for entry in segment.tokenLogProbs {
            for (tokenID, logProb) in entry where tokenID < specialTokenBegin {
                if firstWordLogProb == nil {
                    firstWordLogProb = logProb
                }
                logProbSum += logProb
                wordTokenCount += 1
            }
        }
        let avgWordLogProb = wordTokenCount > 0 ? (logProbSum / Float(wordTokenCount)) : nil
        return WhisperDecodedSegment(
            text: segment.text,
            startTime: Double(segment.start),
            endTime: Double(segment.end),
            temperature: segment.temperature,
            firstWordLogProb: firstWordLogProb,
            avgWordLogProb: avgWordLogProb,
            compressionRatio: segment.compressionRatio
        )
    }

    private static func encodePrompt(
        vocabulary: [VocabularyEntry],
        contextPrompt: String?,
        using tokenizer: (any WhisperTokenizer)?
    ) -> [Int]? {
        guard let tokenizer else {
            return nil
        }

        let trimmedContext = contextPrompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let vocabularyBudget = trimmedContext.isEmpty ? maxPromptTokenCount : (maxPromptTokenCount / 2)
        let vocabTokens = encodeVocabularyTokens(vocabulary, budget: vocabularyBudget, using: tokenizer)

        guard !trimmedContext.isEmpty else {
            return vocabTokens.isEmpty ? nil : vocabTokens
        }

        let remainingBudget = max(1, maxPromptTokenCount - vocabTokens.count)
        let encodedContext = tokenizer.encode(text: " " + trimmedContext).filter {
            $0 < tokenizer.specialTokens.specialTokenBegin
        }
        let contextTail = Array(encodedContext.suffix(remainingBudget))
        let combined = vocabTokens + contextTail
        return combined.isEmpty ? nil : combined
    }

    private static func encodeVocabularyTokens(
        _ entries: [VocabularyEntry],
        budget: Int,
        using tokenizer: any WhisperTokenizer
    ) -> [Int] {
        let terms = DictationSettings.recognitionTerms(from: entries)
        guard !terms.isEmpty, budget > 0 else {
            return []
        }
        let periodTokens = tokenizer.encode(text: ".").filter {
            $0 < tokenizer.specialTokens.specialTokenBegin
        }
        let bodyBudget = max(1, budget - periodTokens.count)
        let joined = terms.joined(separator: ", ")
        let bodyTokens = tokenizer.encode(text: " " + joined).filter {
            $0 < tokenizer.specialTokens.specialTokenBegin
        }
        guard !bodyTokens.isEmpty else {
            return []
        }
        var result = Array(bodyTokens.prefix(bodyBudget))
        // End the vocabulary list with a period so Whisper does not mimic an unpunctuated fragment list.
        let endsWithTerminal = joined.last.map { ".!?".contains($0) } == true
        if !periodTokens.isEmpty, !endsWithTerminal || bodyTokens.count > bodyBudget {
            result.append(contentsOf: periodTokens)
        }
        return result
    }

    private func existingModelFolder(for variant: String) -> URL? {
        guard let expected = layout.whisperModelFolder(for: variant) else {
            return nil
        }
        guard layout.isContainedModelDirectory(expected), hasCompletedBundles(at: expected) else {
            return nil
        }
        return expected
    }

    private func hasCompletedBundles(at folder: URL) -> Bool {
        let markerPath = folder.appendingPathComponent(Self.completionMarkerName).path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: markerPath) else {
            return false
        }
        let required = ["AudioEncoder.mlmodelc", "TextDecoder.mlmodelc", "MelSpectrogram.mlmodelc"]
        for fileName in required {
            let path = folder.appendingPathComponent(fileName).path(percentEncoded: false)
            if !FileManager.default.fileExists(atPath: path) {
                return false
            }
        }
        return true
    }

    private static func isCancellation(_ error: any Error) -> Bool {
        if Task.isCancelled || error is CancellationError {
            return true
        }
        if let urlError = error as? URLError, urlError.code == .cancelled {
            return true
        }
        return false
    }
}
