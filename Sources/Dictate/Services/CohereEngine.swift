import DictateCore
import FluidAudio
import Foundation

public actor CohereEngine {
    private static let completionMarkerName = ".dictate-complete"

    private let layout: ModelStorageLayout
    private let pipeline = CoherePipeline()
    private var loadedModelID: String?
    private var loadedModels: CoherePipeline.LoadedModels?
    private var loadGeneration: UInt64 = 0

    public init(layout: ModelStorageLayout = ModelStorageLayout()) {
        self.layout = layout
    }

    public func status(for model: SpeechModelDescriptor) -> SpeechModelStatus {
        guard let variant = model.cohereVariant else {
            return .notDownloaded
        }
        if loadedModelID == model.id, loadedModels != nil {
            return .loaded
        }
        let directory = layout.cohereModelDirectory(for: variant)
        guard layout.isContainedModelDirectory(directory) else {
            return .notDownloaded
        }
        return hasCompletedBundles(at: directory) ? .downloaded : .notDownloaded
    }

    public func downloadModel(
        _ model: SpeechModelDescriptor,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        guard let variant = model.cohereVariant else {
            throw SpeechEngineError.downloadFailed("Unsupported Cohere model: \(model.id)")
        }
        let directory = layout.cohereModelDirectory(for: variant)
        try PrivateFileWriter.ensurePrivateDirectory(at: layout.rootDirectory)
        try PrivateFileWriter.ensurePrivateDirectory(at: layout.cohereRootDirectory)
        guard layout.isContainedModelDirectory(directory) else {
            throw SpeechEngineError.downloadFailed("Model path is outside the Dictate models directory.")
        }

        let existedCompleteBefore = hasCompletedBundles(at: directory)

        do {
            // Default variant downloads the v3 encoder and v4 decoder bundles required on Apple Silicon Neural Engines.
            try await ModelHub.download(
                repo(for: variant),
                to: layout.cohereRootDirectory,
                progressHandler: { progress in
                    onProgress(progress.fractionCompleted)
                }
            )
            try Task.checkCancellation()
            let markerURL = directory.appendingPathComponent(Self.completionMarkerName)
            try PrivateFileWriter.writeAtomically(Data("ok\n".utf8), to: markerURL)
            onProgress(1.0)
        } catch {
            if !existedCompleteBefore {
                let repoDirectory = directory.deletingLastPathComponent()
                let cleanupTarget = layout.isContainedModelDirectory(repoDirectory) ? repoDirectory : directory
                if layout.isContainedModelDirectory(cleanupTarget) {
                    try? FileManager.default.removeItem(at: cleanupTarget)
                }
            }
            if Self.isCancellation(error) {
                throw CancellationError()
            }
            throw SpeechEngineError.downloadFailed(error.localizedDescription)
        }
    }

    public func deleteModel(_ model: SpeechModelDescriptor) async throws {
        guard let variant = model.cohereVariant else {
            return
        }
        if loadedModelID == model.id {
            await unloadAllModels()
        }
        let directory = layout.cohereModelDirectory(for: variant)
        let repoDirectory = directory.deletingLastPathComponent()
        let removalTarget = layout.isContainedModelDirectory(repoDirectory) ? repoDirectory : directory
        guard layout.isContainedModelDirectory(removalTarget) else {
            throw SpeechEngineError.deleteFailed("Refused to delete path outside the Dictate models directory.")
        }
        guard FileManager.default.fileExists(atPath: removalTarget.path(percentEncoded: false)) else {
            return
        }
        do {
            try FileManager.default.removeItem(at: removalTarget)
        } catch {
            throw SpeechEngineError.deleteFailed(error.localizedDescription)
        }
    }

    public func loadModel(_ model: SpeechModelDescriptor) async throws {
        guard let variant = model.cohereVariant else {
            throw SpeechEngineError.loadFailed("Unsupported Cohere model: \(model.id)")
        }
        if loadedModelID == model.id, loadedModels != nil {
            return
        }
        let directory = layout.cohereModelDirectory(for: variant)
        guard layout.isContainedModelDirectory(directory) else {
            throw SpeechEngineError.loadFailed("Refused to load model outside the Dictate models directory.")
        }
        guard hasCompletedBundles(at: directory) else {
            throw SpeechEngineError.modelNotDownloaded(model.displayName)
        }

        await unloadAllModels()
        loadGeneration &+= 1
        let generation = loadGeneration

        do {
            let models = try await CoherePipeline.loadModels(
                encoderDir: directory,
                decoderDir: directory,
                vocabDir: directory,
                model: cohereModel(for: variant),
                wordTimestamps: false
            )
            if Task.isCancelled || loadGeneration != generation {
                throw CancellationError()
            }
            _ = try? await pipeline.transcribe(
                audio: Array(repeating: Float(0), count: 16_000),
                models: models,
                language: .english,
                transcriptMode: .clean
            )
            if Task.isCancelled || loadGeneration != generation {
                throw CancellationError()
            }
            loadedModels = models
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
        loadedModels = nil
        loadedModelID = nil
    }

    public func transcribe(
        samples: [Float],
        model: SpeechModelDescriptor,
        languageCode: String?
    ) async throws -> String {
        if loadedModelID != model.id || loadedModels == nil {
            try await loadModel(model)
        }
        guard loadedModelID == model.id, let models = loadedModels else {
            throw SpeechEngineError.loadFailed("Cohere recognizer is not initialized.")
        }

        let language = languageCode.flatMap { CohereAsrConfig.Language(rawValue: $0.lowercased()) }
        do {
            let result = try await pipeline.transcribeLong(
                audio: samples,
                models: models,
                language: language,
                transcriptMode: .clean
            )
            return result.text
        } catch {
            if Self.isCancellation(error) {
                throw CancellationError()
            }
            throw SpeechEngineError.transcriptionFailed(error.localizedDescription)
        }
    }

    private func repo(for variant: CohereModelVariant) -> Repo {
        switch variant {
        case .transcribe2Nano:
            return .cohereTranscribe2NanoCoreml
        }
    }

    private func cohereModel(for variant: CohereModelVariant) -> CohereAsrConfig.Model {
        switch variant {
        case .transcribe2Nano:
            return .transcribe2Nano
        }
    }

    private func hasCompletedBundles(at directory: URL) -> Bool {
        let markerPath = directory.appendingPathComponent(Self.completionMarkerName).path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: markerPath) else {
            return false
        }
        let required = [
            ModelNames.CohereTranscribe.encoderV3CompiledFile,
            ModelNames.CohereTranscribe.decoderCacheExternalV4CompiledFile,
            ModelNames.CohereTranscribe.vocab,
        ]
        for fileName in required {
            let path = directory.appendingPathComponent(fileName).path(percentEncoded: false)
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
