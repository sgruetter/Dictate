import DictateCore
import FluidAudio
import Foundation

public actor FluidAudioEngine {
    private let layout: ModelStorageLayout
    private var loadedModelID: String?
    private var activeManager: AsrManager?
    private var loadGeneration: UInt64 = 0

    public init(layout: ModelStorageLayout = ModelStorageLayout()) {
        self.layout = layout
    }

    public func status(for model: SpeechModelDescriptor) -> SpeechModelStatus {
        guard let variant = model.parakeetVariant else {
            return .notDownloaded
        }
        if loadedModelID == model.id, activeManager != nil {
            return .loaded
        }
        let directory = layout.parakeetModelDirectory(for: variant)
        guard layout.isContainedModelDirectory(directory) else {
            return .notDownloaded
        }
        return AsrModels.modelsExist(at: directory, version: asrVersion(for: variant)) ? .downloaded : .notDownloaded
    }

    public func downloadModel(
        _ model: SpeechModelDescriptor,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        guard let variant = model.parakeetVariant else {
            throw SpeechEngineError.downloadFailed("Unsupported Parakeet model: \(model.id)")
        }
        let directory = layout.parakeetModelDirectory(for: variant)
        try PrivateFileWriter.ensurePrivateDirectory(at: layout.rootDirectory)
        try PrivateFileWriter.ensurePrivateDirectory(at: layout.parakeetRootDirectory)
        guard layout.isContainedModelDirectory(directory) else {
            throw SpeechEngineError.downloadFailed("Model path is outside the Dictate models directory.")
        }

        do {
            _ = try await AsrModels.download(
                to: directory,
                force: false,
                version: asrVersion(for: variant),
                progressHandler: { progress in
                    onProgress(progress.fractionCompleted)
                }
            )
            try Task.checkCancellation()
            onProgress(1.0)
        } catch {
            if Self.isCancellation(error) {
                throw CancellationError()
            }
            throw SpeechEngineError.downloadFailed(error.localizedDescription)
        }
    }

    public func deleteModel(_ model: SpeechModelDescriptor) async throws {
        guard let variant = model.parakeetVariant else {
            return
        }
        if loadedModelID == model.id {
            await unloadAllModels()
        }
        let directory = layout.parakeetModelDirectory(for: variant)
        guard layout.isContainedModelDirectory(directory) else {
            throw SpeechEngineError.deleteFailed("Refused to delete path outside the Dictate models directory.")
        }
        guard FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) else {
            return
        }
        do {
            try FileManager.default.removeItem(at: directory)
        } catch {
            throw SpeechEngineError.deleteFailed(error.localizedDescription)
        }
    }

    public func loadModel(_ model: SpeechModelDescriptor) async throws {
        guard let variant = model.parakeetVariant else {
            throw SpeechEngineError.loadFailed("Unsupported Parakeet model: \(model.id)")
        }
        if loadedModelID == model.id, activeManager != nil {
            return
        }
        let directory = layout.parakeetModelDirectory(for: variant)
        let version = asrVersion(for: variant)
        guard layout.isContainedModelDirectory(directory) else {
            throw SpeechEngineError.loadFailed("Refused to load model outside the Dictate models directory.")
        }
        guard AsrModels.modelsExist(at: directory, version: version) else {
            throw SpeechEngineError.modelNotDownloaded(model.displayName)
        }

        await unloadAllModels()
        loadGeneration &+= 1
        let generation = loadGeneration

        do {
            let models = try await AsrModels.load(from: directory, version: version)
            let manager = AsrManager(config: .default, models: models)
            if Task.isCancelled || loadGeneration != generation {
                await manager.cleanup()
                throw CancellationError()
            }
            let layers = await manager.decoderLayerCount
            if var warmupState = try? TdtDecoderState(decoderLayers: layers) {
                _ = try? await manager.transcribe(Array(repeating: Float(0), count: 16_000), decoderState: &warmupState)
            }
            if Task.isCancelled || loadGeneration != generation {
                await manager.cleanup()
                throw CancellationError()
            }
            activeManager = manager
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
        let previousManager = activeManager
        activeManager = nil
        loadedModelID = nil
        if let previousManager {
            await previousManager.cleanup()
        }
    }

    public func transcribe(
        samples: [Float],
        model: SpeechModelDescriptor,
        vocabulary: [VocabularyEntry] = []
    ) async throws -> String {
        let output = try await transcribeDetailed(samples: samples, model: model, vocabulary: vocabulary)
        return output.text
    }

    public func transcribeDetailed(
        samples: [Float],
        model: SpeechModelDescriptor,
        vocabulary: [VocabularyEntry] = []
    ) async throws -> TranscriptionOutput {
        if loadedModelID != model.id || activeManager == nil {
            try await loadModel(model)
        }
        guard loadedModelID == model.id, let manager = activeManager else {
            throw SpeechEngineError.loadFailed("Parakeet recognizer is not initialized.")
        }

        // Only pad clips below FluidAudio's 0.3 s minimum; longer right-padding inside declared length causes hallucinations.
        let minimumSamples = ASRConstants.minimumRequiredSamples(forSampleRate: ASRConstants.sampleRate)
        let preparedSamples: [Float]
        if samples.count < minimumSamples {
            preparedSamples = samples + Array(repeating: Float(0), count: minimumSamples - samples.count)
        } else {
            preparedSamples = samples
        }

        await manager.setCustomVocabulary(Self.customVocabularyTerms(from: vocabulary))

        do {
            let layers = await manager.decoderLayerCount
            var decoderState = try TdtDecoderState(decoderLayers: layers)
            let result = try await manager.transcribe(preparedSamples, decoderState: &decoderState)
            let trimmedText = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedText.isEmpty else {
                return TranscriptionOutput(text: "", segments: [])
            }
            let words: [TimedTranscriptWord]
            if let tokenTimings = result.tokenTimings, !tokenTimings.isEmpty {
                words = buildWordTimings(from: tokenTimings).map {
                    let wordStart = max(0, $0.startTime)
                    return TimedTranscriptWord(
                        text: $0.word,
                        startTime: wordStart,
                        endTime: max(wordStart, $0.endTime)
                    )
                }
            } else {
                words = []
            }
            let startTime = words.first?.startTime ?? 0
            let endTime = max(startTime, words.last?.endTime ?? result.duration)
            let segment = TimedTranscriptSegment(
                text: trimmedText,
                startTime: startTime,
                endTime: endTime,
                words: words
            )
            return TranscriptionOutput(text: trimmedText, segments: [segment])
        } catch {
            if Self.isCancellation(error) {
                throw CancellationError()
            }
            throw SpeechEngineError.transcriptionFailed(error.localizedDescription)
        }
    }

    private func asrVersion(for variant: ParakeetModelVariant) -> AsrModelVersion {
        switch variant {
        case .ultra:
            return .ultra
        }
    }

    private static func customVocabularyTerms(from entries: [VocabularyEntry]) -> [CustomVocabularyTerm] {
        var aliasesByCanonical: [String: (text: String, aliases: [String])] = [:]
        var order: [String] = []
        for entry in entries {
            let canonical = entry.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !canonical.isEmpty else {
                continue
            }
            let key = canonical.lowercased()
            let alias = entry.spoken.trimmingCharacters(in: .whitespacesAndNewlines)
            if var existing = aliasesByCanonical[key] {
                if !alias.isEmpty,
                    alias.caseInsensitiveCompare(canonical) != .orderedSame,
                    !existing.aliases.contains(where: { $0.caseInsensitiveCompare(alias) == .orderedSame })
                {
                    existing.aliases.append(alias)
                    aliasesByCanonical[key] = existing
                }
            } else {
                order.append(key)
                let initialAliases: [String] =
                    (!alias.isEmpty && alias.caseInsensitiveCompare(canonical) != .orderedSame) ? [alias] : []
                aliasesByCanonical[key] = (text: canonical, aliases: initialAliases)
            }
        }
        return order.compactMap { key in
            guard let item = aliasesByCanonical[key] else {
                return nil
            }
            return CustomVocabularyTerm(
                text: item.text,
                aliases: item.aliases.isEmpty ? nil : item.aliases
            )
        }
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
