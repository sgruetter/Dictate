import DictateCore
import Foundation

public actor CompositeSpeechEngine: SpeechTranscribing {
    private let fluidAudio: FluidAudioEngine
    private let whisperKit: WhisperKitEngine
    private var loadGeneration: UInt64 = 0

    public init(layout: ModelStorageLayout = ModelStorageLayout()) {
        self.fluidAudio = FluidAudioEngine(layout: layout)
        self.whisperKit = WhisperKitEngine(layout: layout)
    }

    public func status(for model: SpeechModelDescriptor) async -> SpeechModelStatus {
        switch model.engine {
        case .parakeet:
            return await fluidAudio.status(for: model)
        case .whisper:
            return await whisperKit.status(for: model)
        }
    }

    public func downloadModel(
        _ model: SpeechModelDescriptor,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        switch model.engine {
        case .parakeet:
            try await fluidAudio.downloadModel(model, onProgress: onProgress)
        case .whisper:
            try await whisperKit.downloadModel(model, onProgress: onProgress)
        }
    }

    public func deleteModel(_ model: SpeechModelDescriptor) async throws {
        switch model.engine {
        case .parakeet:
            try await fluidAudio.deleteModel(model)
        case .whisper:
            try await whisperKit.deleteModel(model)
        }
    }

    public func loadModel(_ model: SpeechModelDescriptor) async throws {
        loadGeneration &+= 1
        let generation = loadGeneration
        switch model.engine {
        case .parakeet:
            await whisperKit.unloadAllModels()
            try await fluidAudio.loadModel(model)
            if loadGeneration != generation {
                await fluidAudio.unloadAllModels()
            }
        case .whisper:
            await fluidAudio.unloadAllModels()
            try await whisperKit.loadModel(model)
            if loadGeneration != generation {
                await whisperKit.unloadAllModels()
            }
        }
    }

    public func unloadAllModels() async {
        loadGeneration &+= 1
        await fluidAudio.unloadAllModels()
        await whisperKit.unloadAllModels()
    }

    public func transcribe(
        samples: [Float],
        model: SpeechModelDescriptor,
        languageCode: String?
    ) async throws -> String {
        switch model.engine {
        case .parakeet:
            return try await fluidAudio.transcribe(samples: samples, model: model)
        case .whisper:
            return try await whisperKit.transcribe(
                samples: samples,
                model: model,
                languageCode: languageCode
            )
        }
    }
}
