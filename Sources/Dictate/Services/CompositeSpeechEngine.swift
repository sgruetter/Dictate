import DictateCore
import Foundation

public actor CompositeSpeechEngine: SpeechTranscribing {
    private final class LoadSlot {
        let modelID: String
        let generation: UInt64
        let task: Task<Void, any Error>
        var waiterCount: Int = 0

        init(modelID: String, generation: UInt64, task: Task<Void, any Error>) {
            self.modelID = modelID
            self.generation = generation
            self.task = task
        }
    }

    private let fluidAudio: FluidAudioEngine
    private let whisperKit: WhisperKitEngine
    private var loadGeneration: UInt64 = 0
    private var activeLoad: LoadSlot?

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
        if let pending = activeLoad, pending.modelID == model.id {
            loadGeneration &+= 1
            activeLoad = nil
            pending.task.cancel()
            _ = try? await pending.task.value
        }
        switch model.engine {
        case .parakeet:
            try await fluidAudio.deleteModel(model)
        case .whisper:
            try await whisperKit.deleteModel(model)
        }
    }

    public func loadModel(_ model: SpeechModelDescriptor) async throws {
        // Coalesce concurrent loads for the same model so dictation joins an in-flight background compile.
        if let current = activeLoad, current.modelID == model.id {
            try await awaitLoad(slot: current)
            return
        }

        if let previous = activeLoad {
            loadGeneration &+= 1
            activeLoad = nil
            previous.task.cancel()
            _ = try? await previous.task.value
        }

        try Task.checkCancellation()
        // Re-check after awaiting previous load cancellation in case another caller started loading the same model.
        if let current = activeLoad, current.modelID == model.id {
            try await awaitLoad(slot: current)
            return
        }

        loadGeneration &+= 1
        let generation = loadGeneration
        let task = Task {
            try await self.performLoad(model, generation: generation)
        }
        let slot = LoadSlot(modelID: model.id, generation: generation, task: task)
        activeLoad = slot
        try await awaitLoad(slot: slot)
    }

    public func unloadAllModels() async {
        loadGeneration &+= 1
        let pending = activeLoad?.task
        activeLoad = nil
        pending?.cancel()
        if let pending {
            _ = try? await pending.value
        }
        await fluidAudio.unloadAllModels()
        await whisperKit.unloadAllModels()
    }

    public func transcribe(
        samples: [Float],
        model: SpeechModelDescriptor,
        languageCode: String?,
        vocabulary: [VocabularyEntry]
    ) async throws -> String {
        try await joinPendingLoadIfNeeded(for: model)
        switch model.engine {
        case .parakeet:
            return try await fluidAudio.transcribe(
                samples: samples,
                model: model,
                vocabulary: vocabulary
            )
        case .whisper:
            return try await whisperKit.transcribe(
                samples: samples,
                model: model,
                languageCode: languageCode,
                vocabulary: vocabulary
            )
        }
    }

    public func transcribeDetailed(
        samples: [Float],
        model: SpeechModelDescriptor,
        languageCode: String?,
        vocabulary: [VocabularyEntry],
        contextPrompt: String?
    ) async throws -> TranscriptionOutput {
        try await joinPendingLoadIfNeeded(for: model)
        switch model.engine {
        case .parakeet:
            return try await fluidAudio.transcribeDetailed(
                samples: samples,
                model: model,
                vocabulary: vocabulary
            )
        case .whisper:
            return try await whisperKit.transcribeDetailed(
                samples: samples,
                model: model,
                languageCode: languageCode,
                vocabulary: vocabulary,
                contextPrompt: contextPrompt
            )
        }
    }

    private func joinPendingLoadIfNeeded(for model: SpeechModelDescriptor) async throws {
        if activeLoad?.modelID == model.id {
            try await loadModel(model)
        }
    }

    private func awaitLoad(slot: LoadSlot) async throws {
        slot.waiterCount += 1
        let generation = slot.generation
        defer {
            releaseWaiter(for: slot)
        }

        try await withTaskCancellationHandler {
            try await slot.task.value
        } onCancel: {
            Task {
                await self.handleWaiterCancelled(generation: generation)
            }
        }
    }

    private func handleWaiterCancelled(generation: UInt64) {
        guard let current = activeLoad, current.generation == generation else {
            return
        }
        if current.waiterCount <= 1 {
            current.task.cancel()
        }
    }

    private func releaseWaiter(for slot: LoadSlot) {
        slot.waiterCount = max(0, slot.waiterCount - 1)
        if slot.waiterCount == 0, activeLoad?.generation == slot.generation {
            activeLoad = nil
        }
    }

    private func performLoad(_ model: SpeechModelDescriptor, generation: UInt64) async throws {
        try checkGeneration(generation)
        switch model.engine {
        case .parakeet:
            await whisperKit.unloadAllModels()
            try checkGeneration(generation)
            try await fluidAudio.loadModel(model)
            try await verifyGenerationOrUnload(generation) { await self.fluidAudio.unloadAllModels() }
        case .whisper:
            await fluidAudio.unloadAllModels()
            try checkGeneration(generation)
            try await whisperKit.loadModel(model)
            try await verifyGenerationOrUnload(generation) { await self.whisperKit.unloadAllModels() }
        }
    }

    private func checkGeneration(_ generation: UInt64) throws {
        guard !Task.isCancelled, loadGeneration == generation else {
            throw CancellationError()
        }
    }

    private func verifyGenerationOrUnload(
        _ generation: UInt64,
        unload: () async -> Void
    ) async throws {
        if Task.isCancelled || loadGeneration != generation {
            await unload()
            throw CancellationError()
        }
    }
}
