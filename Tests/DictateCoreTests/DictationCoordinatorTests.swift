import DictateCore
import Foundation
import Testing
import os

private final class InMemorySettingsStore: SettingsStoring, Sendable {
    private let current: OSAllocatedUnfairLock<DictationSettings>

    init(_ initial: DictationSettings = .default) {
        self.current = OSAllocatedUnfairLock(initialState: initial)
    }

    func load() -> DictationSettings {
        current.withLock { $0 }
    }

    func save(_ settings: DictationSettings) throws {
        current.withLock { $0 = settings }
    }
}

private final class InMemoryTranscriptStore: RecentTranscriptStoring, Sendable {
    private struct State: Sendable {
        var stored: [RecentTranscript]
        var saveCount = 0
        var clearCount = 0
    }

    private let state: OSAllocatedUnfairLock<State>

    init(_ initial: [RecentTranscript] = []) {
        self.state = OSAllocatedUnfairLock(initialState: State(stored: initial))
    }

    func load() -> [RecentTranscript] {
        state.withLock { $0.stored }
    }

    func save(_ transcripts: [RecentTranscript]) throws {
        state.withLock { current in
            current.stored = transcripts
            current.saveCount += 1
        }
    }

    func clear() throws {
        state.withLock { current in
            current.stored.removeAll()
            current.clearCount += 1
        }
    }

    var stored: [RecentTranscript] {
        state.withLock { $0.stored }
    }

    var saveCount: Int {
        state.withLock { $0.saveCount }
    }

    var clearCount: Int {
        state.withLock { $0.clearCount }
    }
}

private func fakeSpeechSamples(count: Int) -> [Float] {
    (0..<count).map { index in
        0.1 * sin(2.0 * Float.pi * 400.0 * Float(index) / 16_000.0)
    }
}

private actor FakeAudioCapture: AudioCapturing {
    var samplesToReturn: [Float] = fakeSpeechSamples(count: 4_000)
    var baseSampleOffset = 0
    var trimOffsets: [Int] = []
    var startCount = 0
    var stopCount = 0
    var cancelCount = 0
    private var meterHandler: (@Sendable (AudioMeterSample) -> Void)?

    func availableInputDevices() async -> [AudioInputDevice] {
        [AudioInputDevice(uid: "default-mic", name: "Built-in Mic", isDefault: true)]
    }

    func startCapture(deviceUID: String?, onMeter: @escaping @Sendable (AudioMeterSample) -> Void) async throws {
        _ = deviceUID
        startCount += 1
        baseSampleOffset = 0
        trimOffsets.removeAll()
        meterHandler = onMeter
    }

    func setSamples(_ samples: [Float]) {
        samplesToReturn = samples
        baseSampleOffset = 0
    }

    func appendSamples(_ moreSamples: [Float]) {
        samplesToReturn.append(contentsOf: moreSamples)
    }

    func emitLevel(_ level: Float) {
        meterHandler?(AudioMeterSample(uniformLevel: level))
    }

    func bufferedSampleCount() async -> Int {
        samplesToReturn.count
    }

    func snapshotSamples() async -> AudioCaptureSnapshot {
        AudioCaptureSnapshot(baseSampleOffset: baseSampleOffset, samples: samplesToReturn)
    }

    func trimCapturedSamples(throughAbsoluteOffset absoluteOffset: Int) async {
        trimOffsets.append(absoluteOffset)
        let dropCount = min(samplesToReturn.count, max(0, absoluteOffset - baseSampleOffset))
        guard dropCount > 0 else {
            return
        }
        samplesToReturn.removeFirst(dropCount)
        baseSampleOffset += dropCount
    }

    func stopCapture() async -> [Float] {
        stopCount += 1
        meterHandler = nil
        return samplesToReturn
    }

    func cancelCapture() async {
        cancelCount += 1
        meterHandler = nil
    }
}

private actor FakeSpeechEngine: SpeechTranscribing {
    var statuses: [String: SpeechModelStatus] = [
        SpeechModelCatalog.defaultModelID: .downloaded
    ]
    var transcriptToReturn = "Uh, hello swift pm."
    var shouldFailNextTranscription = false
    var shouldFailNextDownload = false
    var downloadGate: CheckedContinuation<Void, Never>?
    var pauseNextDownload = false
    var loadGate: CheckedContinuation<Void, Never>?
    var pauseNextLoad = false
    var transcribeGate: CheckedContinuation<Void, Never>?
    var pauseNextTranscribe = false
    var downloadedModelIDs: [String] = []
    var loadedModelIDs: Set<String> = []
    var unloadCount = 0
    var transcribeCount = 0
    var detailedTranscribeCount = 0
    var detailedOutputsQueue: [TranscriptionOutput] = []
    var receivedContextPrompts: [String?] = []
    var lastLanguageHint: String?
    var lastVocabulary: [VocabularyEntry] = []

    func status(for model: SpeechModelDescriptor) async -> SpeechModelStatus {
        if loadedModelIDs.contains(model.id) {
            return .loaded
        }
        return statuses[model.id] ?? .notDownloaded
    }

    func downloadModel(
        _ model: SpeechModelDescriptor,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        downloadedModelIDs.append(model.id)
        onProgress(0.5)
        if pauseNextDownload {
            pauseNextDownload = false
            await withCheckedContinuation { continuation in
                downloadGate = continuation
            }
        }
        try Task.checkCancellation()
        if shouldFailNextDownload {
            shouldFailNextDownload = false
            throw SpeechEngineError.downloadFailed("Network unavailable")
        }
        onProgress(1.0)
        statuses[model.id] = .downloaded
    }

    func resumePausedDownload() {
        downloadGate?.resume()
        downloadGate = nil
    }

    func setPauseNextDownload(_ pause: Bool) {
        pauseNextDownload = pause
    }

    func setFailNextDownload(_ fail: Bool) {
        shouldFailNextDownload = fail
    }

    func setPauseNextLoad(_ pause: Bool) {
        pauseNextLoad = pause
    }

    func resumePausedLoad() {
        loadGate?.resume()
        loadGate = nil
    }

    func setPauseNextTranscribe(_ pause: Bool) {
        pauseNextTranscribe = pause
    }

    var isPausedInTranscribe: Bool {
        transcribeGate != nil
    }

    func resumePausedTranscribe() {
        transcribeGate?.resume()
        transcribeGate = nil
    }

    func deleteModel(_ model: SpeechModelDescriptor) async throws {
        loadedModelIDs.remove(model.id)
        statuses[model.id] = .notDownloaded
    }

    func loadModel(_ model: SpeechModelDescriptor) async throws {
        guard (statuses[model.id] ?? .notDownloaded).isReadyLocally else {
            throw SpeechEngineError.modelNotDownloaded(model.displayName)
        }
        if pauseNextLoad {
            pauseNextLoad = false
            await withCheckedContinuation { continuation in
                loadGate = continuation
            }
        }
        try Task.checkCancellation()
        loadedModelIDs = [model.id]
    }

    func unloadAllModels() async {
        unloadCount += 1
        loadedModelIDs.removeAll()
    }

    func transcribe(
        samples: [Float],
        model: SpeechModelDescriptor,
        languageCode: String?,
        vocabulary: [VocabularyEntry]
    ) async throws -> String {
        _ = samples
        _ = model
        transcribeCount += 1
        lastLanguageHint = languageCode
        lastVocabulary = vocabulary
        let capturedTranscript = transcriptToReturn
        if pauseNextTranscribe {
            pauseNextTranscribe = false
            await withCheckedContinuation { continuation in
                transcribeGate = continuation
            }
        }
        try Task.checkCancellation()
        if shouldFailNextTranscription {
            shouldFailNextTranscription = false
            throw SpeechEngineError.transcriptionFailed("Simulated engine failure")
        }
        return capturedTranscript
    }

    func transcribeDetailed(
        samples: [Float],
        model: SpeechModelDescriptor,
        languageCode: String?,
        vocabulary: [VocabularyEntry],
        contextPrompt: String?
    ) async throws -> TranscriptionOutput {
        _ = samples
        _ = model
        detailedTranscribeCount += 1
        lastLanguageHint = languageCode
        lastVocabulary = vocabulary
        receivedContextPrompts.append(contextPrompt)
        if shouldFailNextTranscription {
            shouldFailNextTranscription = false
            throw SpeechEngineError.transcriptionFailed("Simulated engine failure")
        }
        if !detailedOutputsQueue.isEmpty {
            return detailedOutputsQueue.removeFirst()
        }
        return TranscriptionOutput(text: transcriptToReturn)
    }

    func enqueueDetailedOutputs(_ outputs: [TranscriptionOutput]) {
        detailedOutputsQueue.append(contentsOf: outputs)
    }

    func setStatus(_ status: SpeechModelStatus, for modelID: String) {
        statuses[modelID] = status
    }

    func setFailNext(_ fail: Bool) {
        shouldFailNextTranscription = fail
    }

    func setTranscript(_ text: String) {
        transcriptToReturn = text
    }
}

private actor FakeTextInserter: TextInserting {
    var outcome: TextInsertionOutcome = .pasted
    var activeTargetApp: InsertionTargetApp? = InsertionTargetApp(processIdentifier: 100, localizedName: "Notes")
    var insertedTexts: [String] = []
    var copiedTexts: [String] = []
    var pauseNextInsert = false
    var insertGate: CheckedContinuation<Void, Never>?

    func currentTargetApp() async -> InsertionTargetApp? {
        activeTargetApp
    }

    func setActiveTargetApp(_ app: InsertionTargetApp?) {
        activeTargetApp = app
    }

    func insert(text: String) async -> TextInsertionOutcome {
        await insert(text: text, requiredTargetApp: nil, allowClipboardFallback: true)
    }

    func insert(
        text: String,
        requiredTargetApp: InsertionTargetApp?,
        allowClipboardFallback: Bool
    ) async -> TextInsertionOutcome {
        if let requiredTargetApp, activeTargetApp?.processIdentifier != requiredTargetApp.processIdentifier {
            return .targetAppNotFocused
        }
        if !allowClipboardFallback, outcome == .copiedToClipboardFallback {
            return .accessibilityUnavailable
        }
        if outcome == .pasted || (allowClipboardFallback && outcome == .copiedToClipboardFallback) {
            insertedTexts.append(text)
        }
        if pauseNextInsert {
            pauseNextInsert = false
            await withCheckedContinuation { continuation in
                insertGate = continuation
            }
        }
        return outcome
    }

    func copyToClipboard(text: String) async {
        copiedTexts.append(text)
    }

    func setOutcome(_ newOutcome: TextInsertionOutcome) {
        outcome = newOutcome
    }

    var isPausedInInsert: Bool {
        insertGate != nil
    }

    func setPauseNextInsert(_ pause: Bool) {
        pauseNextInsert = pause
    }

    func resumePausedInsert() {
        insertGate?.resume()
        insertGate = nil
    }
}

private actor FakeShortcutMonitor: ShortcutListening {
    var activeBindings: [ShortcutBinding] = []
    var keyboards: [KeyboardDevice] = [
        KeyboardDevice(name: "Apple Internal Keyboard", isBuiltIn: true)
    ]
    var suspended = false

    func start(
        bindings: [ShortcutBinding],
        onEvent: @escaping @Sendable (ShortcutInputEvent) -> Void
    ) async {
        _ = onEvent
        activeBindings = bindings
    }

    func updateBindings(_ bindings: [ShortcutBinding]) async {
        activeBindings = bindings
    }

    func availableKeyboards() async -> [KeyboardDevice] {
        keyboards
    }

    func setKeyboards(_ keyboards: [KeyboardDevice]) {
        self.keyboards = keyboards
    }

    func setSuspended(_ suspended: Bool) async {
        self.suspended = suspended
    }

    func stop() async {
        activeBindings = []
    }
}

private actor FakeSoundPlayer: SoundFeedbackPlaying {
    var playedCues: [SoundCue] = []

    func play(_ cue: SoundCue) async {
        playedCues.append(cue)
    }
}

private actor FakePermissions: PermissionChecking {
    var snapshot = PermissionSnapshot(
        microphone: .granted,
        accessibilityGranted: true,
        inputMonitoringGranted: true
    )
    var microphoneRequestCount = 0
    var accessibilityRequestCount = 0
    var inputMonitoringRequestCount = 0
    var openMicrophoneSettingsCount = 0
    var grantMicrophoneOnRequest = true
    var grantInputMonitoringOnRequest = true

    func currentPermissions() async -> PermissionSnapshot {
        snapshot
    }

    func requestMicrophonePermission() async -> Bool {
        microphoneRequestCount += 1
        if grantMicrophoneOnRequest {
            snapshot = PermissionSnapshot(
                microphone: .granted,
                accessibilityGranted: snapshot.accessibilityGranted,
                inputMonitoringGranted: snapshot.inputMonitoringGranted
            )
            return true
        }
        snapshot = PermissionSnapshot(
            microphone: .denied,
            accessibilityGranted: snapshot.accessibilityGranted,
            inputMonitoringGranted: snapshot.inputMonitoringGranted
        )
        return false
    }

    func requestAccessibilityPermission() async -> Bool {
        accessibilityRequestCount += 1
        return snapshot.accessibilityGranted
    }

    func requestInputMonitoringPermission() async -> Bool {
        inputMonitoringRequestCount += 1
        if grantInputMonitoringOnRequest {
            snapshot = PermissionSnapshot(
                microphone: snapshot.microphone,
                accessibilityGranted: snapshot.accessibilityGranted,
                inputMonitoringGranted: true
            )
            return true
        }
        return false
    }

    func openMicrophoneSettings() async {
        openMicrophoneSettingsCount += 1
    }

    func openAccessibilitySettings() async {}

    func openInputMonitoringSettings() async {}

    func setSnapshot(_ newSnapshot: PermissionSnapshot) {
        snapshot = newSnapshot
    }

    func setGrantMicrophoneOnRequest(_ grant: Bool) {
        grantMicrophoneOnRequest = grant
    }
}

private actor FakeLaunchAtLogin: LaunchAtLoginManaging {
    var enabled = false

    func isEnabled() async -> Bool {
        enabled
    }

    func setEnabled(_ enabled: Bool) async throws {
        self.enabled = enabled
    }
}

private actor FakeNotifier: UserNotifying {
    var messages: [UserNotificationMessage] = []

    func notify(_ message: UserNotificationMessage) async {
        messages.append(message)
    }
}

private actor FakeSoftwareUpdater: SoftwareUpdating {
    var currentCapabilities = SoftwareUpdateCapabilities(
        isConfigured: true,
        canCheckForUpdates: true,
        automaticallyUpdates: true
    )
    var checkCount = 0
    var probeCount = 0
    private var onStateChange: (@Sendable (SoftwareUpdateCapabilities) -> Void)?

    func start(onStateChange: @escaping @Sendable (SoftwareUpdateCapabilities) -> Void) async {
        self.onStateChange = onStateChange
        onStateChange(currentCapabilities)
    }

    func capabilities() async -> SoftwareUpdateCapabilities {
        currentCapabilities
    }

    func checkForUpdates() async {
        checkCount += 1
    }

    func probeForUpdatesInBackground() async {
        probeCount += 1
    }

    func setAutomaticallyUpdates(_ enabled: Bool) async {
        currentCapabilities = SoftwareUpdateCapabilities(
            isConfigured: currentCapabilities.isConfigured,
            canCheckForUpdates: currentCapabilities.canCheckForUpdates,
            automaticallyUpdates: enabled,
            availableUpdateVersion: enabled ? currentCapabilities.availableUpdateVersion : nil,
            lastCheckDate: currentCapabilities.lastCheckDate
        )
        onStateChange?(currentCapabilities)
    }

    func simulateAvailableUpdate(_ version: String?) {
        currentCapabilities = SoftwareUpdateCapabilities(
            isConfigured: currentCapabilities.isConfigured,
            canCheckForUpdates: currentCapabilities.canCheckForUpdates,
            automaticallyUpdates: currentCapabilities.automaticallyUpdates,
            availableUpdateVersion: version,
            lastCheckDate: currentCapabilities.lastCheckDate
        )
        onStateChange?(currentCapabilities)
    }
}

/// Deterministic test clock whose sleeps advance only when `advance(by:)` is called.
private final class ManualClock: DictationClock, Sendable {
    private struct Waiter: Sendable {
        let id: UUID
        let deadline: Duration
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct State: Sendable {
        var now: Duration = .zero
        var waiters: [Waiter] = []
    }

    private let state = OSAllocatedUnfairLock<State>(initialState: State())

    var waiterCount: Int {
        state.withLock { $0.waiters.count }
    }

    func now() -> Duration {
        state.withLock { $0.now }
    }

    func sleep(for duration: Duration) async throws {
        try Task.checkCancellation()
        guard duration > .zero else {
            return
        }
        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let shouldResumeImmediately: Bool = state.withLock { current in
                    if Task.isCancelled {
                        return true
                    }
                    current.waiters.append(
                        Waiter(id: waiterID, deadline: current.now + duration, continuation: continuation)
                    )
                    return false
                }
                if shouldResumeImmediately {
                    continuation.resume(throwing: CancellationError())
                }
            }
        } onCancel: {
            let cancelled: CheckedContinuation<Void, any Error>? = self.state.withLock { current in
                guard let index = current.waiters.firstIndex(where: { $0.id == waiterID }) else {
                    return nil
                }
                return current.waiters.remove(at: index).continuation
            }
            cancelled?.resume(throwing: CancellationError())
        }
    }

    func advance(by delta: Duration) {
        let ready: [CheckedContinuation<Void, any Error>] = state.withLock { current in
            current.now += delta
            var readyWaiters: [CheckedContinuation<Void, any Error>] = []
            var remaining: [Waiter] = []
            for waiter in current.waiters {
                if waiter.deadline <= current.now {
                    readyWaiters.append(waiter.continuation)
                } else {
                    remaining.append(waiter)
                }
            }
            current.waiters = remaining
            return readyWaiters
        }
        for continuation in ready {
            continuation.resume()
        }
    }
}

@MainActor
private struct CoordinatorFixture {
    let coordinator: DictationCoordinator
    let transcriptStore: InMemoryTranscriptStore
    let audio: FakeAudioCapture
    let speech: FakeSpeechEngine
    let inserter: FakeTextInserter
    let shortcuts: FakeShortcutMonitor
    let sounds: FakeSoundPlayer
    let permissions: FakePermissions
    let notifier: FakeNotifier
    let updater: FakeSoftwareUpdater
    let clock: ManualClock

    init(
        settings: DictationSettings = .default,
        initialStoredTranscripts: [RecentTranscript] = [],
        timing: DictationTimingConfiguration = DictationTimingConfiguration(
            stopTailDuration: .milliseconds(250),
            silencePollInterval: .seconds(10),
            speechActivityThreshold: 0.03,
            minimumAudioSamples: 100,
            noticeDuration: .seconds(4)
        )
    ) {
        let store = InMemorySettingsStore(settings)
        let transcriptStore = InMemoryTranscriptStore(initialStoredTranscripts)
        let audio = FakeAudioCapture()
        let speech = FakeSpeechEngine()
        let inserter = FakeTextInserter()
        let shortcuts = FakeShortcutMonitor()
        let sounds = FakeSoundPlayer()
        let permissions = FakePermissions()
        let launchAtLogin = FakeLaunchAtLogin()
        let notifier = FakeNotifier()
        let updater = FakeSoftwareUpdater()
        let clock = ManualClock()

        let dependencies = DictationCoordinatorDependencies(
            settingsStore: store,
            transcriptStore: transcriptStore,
            audioCapture: audio,
            speechEngine: speech,
            textInserter: inserter,
            shortcutMonitor: shortcuts,
            soundPlayer: sounds,
            permissions: permissions,
            launchAtLogin: launchAtLogin,
            notifications: notifier,
            softwareUpdater: updater,
            clock: clock
        )

        self.transcriptStore = transcriptStore
        self.audio = audio
        self.speech = speech
        self.inserter = inserter
        self.shortcuts = shortcuts
        self.sounds = sounds
        self.permissions = permissions
        self.notifier = notifier
        self.updater = updater
        self.clock = clock
        self.coordinator = DictationCoordinator(dependencies: dependencies, timing: timing)
    }

    func waitUntil(
        maxYields: Int = 400,
        condition: @MainActor () async -> Bool
    ) async -> Bool {
        for _ in 0..<maxYields {
            if await condition() {
                return true
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(1))
        }
        return await condition()
    }

    /// Waits until at least `expectedWaiters` timers are registered on `clock`, then advances time.
    func advanceClock(by delta: Duration, waitingForAtLeast expectedWaiters: Int = 1) async {
        _ = await waitUntil { clock.waiterCount >= expectedWaiters }
        clock.advance(by: delta)
    }
}

@Suite("DictationCoordinator")
@MainActor
struct DictationCoordinatorTests {
    @Test("Full hold-to-talk lifecycle respects stop-tail, cleans fillers, applies vocabulary, and inserts text")
    func fullDictationLifecycle() async {
        let settings = DictationSettings(
            modelUnloadDelay: .never,
            removeFillerWords: true,
            vocabulary: [VocabularyEntry(spoken: "swift pm", replacement: "SwiftPM")]
        )
        let fixture = CoordinatorFixture(settings: settings)
        await fixture.coordinator.bootstrap()

        fixture.coordinator.handleShortcutEvent(.shortcutDown(at: .milliseconds(0), isSingleModifier: true))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        fixture.coordinator.handleShortcutEvent(.shortcutUp(at: .milliseconds(500)))
        #expect(fixture.coordinator.session.phase == .stopping)

        // Stop-tail holds audio capture open until 250 ms elapses.
        #expect(await fixture.waitUntil { fixture.clock.waiterCount >= 1 })
        #expect(await fixture.audio.stopCount == 0)

        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })

        #expect(await fixture.inserter.insertedTexts == ["Hello SwiftPM. "])
        #expect(fixture.coordinator.lastTranscript == "Hello SwiftPM.")
        #expect(await fixture.speech.lastVocabulary == settings.vocabulary)
    }

    @Test("Disabling appendTrailingSpace inserts text without a trailing space")
    func disablingAppendTrailingSpaceInsertsExactTranscript() async {
        let fixture = CoordinatorFixture(
            settings: DictationSettings(
                modelUnloadDelay: .never,
                appendTrailingSpace: false
            )
        )
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })

        #expect(await fixture.inserter.insertedTexts == ["Hello swift pm."])
        #expect(fixture.coordinator.lastTranscript == "Hello swift pm.")
    }

    @Test("Cancel discards capture and never inserts text")
    func cancelDiscardsWithoutInserting() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        fixture.coordinator.handleShortcutEvent(.escapePressed)
        #expect(fixture.coordinator.session.phase == .idle)

        #expect(await fixture.waitUntil { await fixture.audio.cancelCount >= 1 })
        #expect(await fixture.inserter.insertedTexts.isEmpty)
        #expect(await fixture.audio.cancelCount >= 1)
    }

    @Test("Escape cancels during stopping phase and never inserts text")
    func escapeCancelsDuringStopping() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        fixture.coordinator.stopDictation()
        #expect(fixture.coordinator.session.phase == .stopping)

        fixture.coordinator.handleShortcutEvent(.escapePressed)
        #expect(fixture.coordinator.session.phase == .idle)

        fixture.clock.advance(by: .milliseconds(250))
        await Task.yield()
        #expect(await fixture.inserter.insertedTexts.isEmpty)
    }

    @Test("Shutdown aborts an active stop-tail without pasting")
    func shutdownAbortsStopTail() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        fixture.coordinator.stopDictation()
        #expect(fixture.coordinator.session.phase == .stopping)

        await fixture.coordinator.shutdown()
        fixture.clock.advance(by: .milliseconds(250))
        await Task.yield()
        #expect(fixture.coordinator.session.phase == .idle)
        #expect(await fixture.inserter.insertedTexts.isEmpty)
    }

    @Test("Blocked secure input shows notice and avoids error state")
    func secureInputOutcomeShowsNotice() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.inserter.setOutcome(.blockedBySecureInput)
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })
        #expect(fixture.coordinator.transientNotice?.contains("Secure input") == true)
    }

    @Test("Retained retry audio expires automatically after retry retention timeout")
    func retainedRetryAudioExpiresAfterTimeout() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.speech.setFailNext(true)
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))

        let errored = await fixture.waitUntil {
            if case .error = fixture.coordinator.session.phase {
                return true
            }
            return false
        }
        #expect(errored)
        #expect(fixture.coordinator.canRetryLastFailure == true)

        await fixture.advanceClock(by: .seconds(300))
        #expect(await fixture.waitUntil { fixture.coordinator.canRetryLastFailure == false })
    }

    @Test("Failed transcription retains audio for retry and succeeds on retry")
    func failedTranscriptionCanBeRetried() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.speech.setFailNext(true)
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))

        let errored = await fixture.waitUntil {
            if case .error = fixture.coordinator.session.phase {
                return true
            }
            return false
        }
        #expect(errored)
        #expect(fixture.coordinator.canRetryLastFailure == true)

        fixture.coordinator.retryLastFailedTranscription()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })
        #expect(await fixture.inserter.insertedTexts == ["Hello swift pm. "])
        #expect(fixture.coordinator.canRetryLastFailure == false)
    }

    @Test("Starting without any downloaded model auto-downloads the recommended model, notifies twice, and then works")
    func missingModelAutoDownloadsRecommendedAndNotifies() async {
        // Start with a non-recommended model selected while no models exist on disk.
        let fixture = CoordinatorFixture(
            settings: DictationSettings(
                selectedModelID: "whisper-small",
                modelUnloadDelay: .never
            )
        )
        await fixture.speech.setStatus(.notDownloaded, for: SpeechModelCatalog.defaultModelID)
        await fixture.speech.setPauseNextDownload(true)
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()

        let recommendedID = SpeechModelCatalog.recommendedModel.id
        let startedDownload = await fixture.waitUntil {
            guard fixture.coordinator.settings.selectedModelID == recommendedID,
                fixture.coordinator.modelStatuses[recommendedID] == .downloading(progress: 0.5),
                fixture.coordinator.session.phase == .idle
            else {
                return false
            }
            return await fixture.notifier.messages.count == 1
        }
        #expect(startedDownload)
        #expect(fixture.coordinator.session.phase == .idle)

        let firstNotifications = await fixture.notifier.messages
        #expect(firstNotifications.count == 1)
        #expect(firstNotifications.first?.title.contains("Downloading") == true)

        // Pressing dictation again while downloading notifies progress without launching a second download.
        fixture.coordinator.startDictation()
        let secondNoticePosted = await fixture.waitUntil {
            guard fixture.coordinator.transientNotice?.contains("50%") == true else {
                return false
            }
            return await fixture.notifier.messages.count == 2
        }
        #expect(secondNoticePosted)
        #expect(await fixture.speech.downloadedModelIDs == [recommendedID])

        // Finish download: wait until preload and Ready notification both complete before dictating.
        await fixture.speech.resumePausedDownload()
        let becameReady = await fixture.waitUntil {
            guard fixture.coordinator.modelStatuses[recommendedID] == .loaded else {
                return false
            }
            return await fixture.notifier.messages.last?.title.contains("Ready") == true
        }
        #expect(becameReady)

        let allNotifications = await fixture.notifier.messages
        #expect(allNotifications.last?.title.contains("Ready") == true)

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })
        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })
        #expect(await fixture.inserter.insertedTexts == ["Hello swift pm. "])
    }

    @Test("Auto-download failure marks model failed and notifies the user")
    func autoDownloadFailureNotifiesUser() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.speech.setStatus(.notDownloaded, for: SpeechModelCatalog.defaultModelID)
        await fixture.speech.setFailNextDownload(true)
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        let recommendedID = SpeechModelCatalog.recommendedModel.id
        let failed = await fixture.waitUntil {
            guard case .failed = fixture.coordinator.modelStatuses[recommendedID] else {
                return false
            }
            return await fixture.notifier.messages.last?.title.contains("Download Failed") == true
        }
        #expect(failed)

        let messages = await fixture.notifier.messages
        #expect(messages.last?.title.contains("Download Failed") == true)
    }

    @Test("Permissions are not requested on startup and are requested only when dictation starts")
    func permissionsRequestedOnlyOnDictationStart() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.permissions.setSnapshot(
            PermissionSnapshot(microphone: .notDetermined, accessibilityGranted: false)
        )

        await fixture.coordinator.bootstrap()
        #expect(await fixture.permissions.microphoneRequestCount == 0)
        #expect(await fixture.permissions.accessibilityRequestCount == 0)

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })
        #expect(await fixture.permissions.microphoneRequestCount == 1)
        #expect(await fixture.permissions.accessibilityRequestCount == 1)
        #expect(await fixture.permissions.openMicrophoneSettingsCount == 0)
    }

    @Test("Previously denied microphone opens Microphone settings when starting dictation")
    func deniedMicrophoneOpensSettingsOnStart() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.permissions.setSnapshot(
            PermissionSnapshot(microphone: .denied, accessibilityGranted: true)
        )
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        let errored = await fixture.waitUntil {
            if case .error = fixture.coordinator.session.phase {
                return true
            }
            return false
        }
        #expect(errored)
        #expect(await fixture.permissions.openMicrophoneSettingsCount == 1)
        #expect(await fixture.permissions.microphoneRequestCount == 0)
    }

    @Test("First start with no model triggers recommended download and requests missing permissions")
    func missingModelAlsoRequestsMissingPermissionsOnStart() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.speech.setStatus(.notDownloaded, for: SpeechModelCatalog.defaultModelID)
        await fixture.permissions.setSnapshot(
            PermissionSnapshot(microphone: .notDetermined, accessibilityGranted: false)
        )
        await fixture.coordinator.bootstrap()

        #expect(await fixture.permissions.microphoneRequestCount == 0)
        #expect(await fixture.permissions.accessibilityRequestCount == 0)

        fixture.coordinator.startDictation()
        let requestedBoth = await fixture.waitUntil {
            guard fixture.coordinator.modelStatuses[SpeechModelCatalog.recommendedModel.id] == .loaded else {
                return false
            }
            let micRequested = await fixture.permissions.microphoneRequestCount == 1
            let axRequested = await fixture.permissions.accessibilityRequestCount == 1
            return micRequested && axRequested
        }
        #expect(requestedBoth)
        #expect(await fixture.permissions.microphoneRequestCount == 1)
        #expect(await fixture.permissions.accessibilityRequestCount == 1)
    }

    @Test("Delayed idle unload releases models only after the configured duration")
    func delayedUnloadReleasesModelsAfterTimeout() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .minutes5))
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })

        // Still resident in memory before 5 minutes elapse.
        #expect(await fixture.waitUntil { fixture.clock.waiterCount >= 1 })
        #expect(await fixture.speech.unloadCount == 0)

        await fixture.advanceClock(by: .seconds(300))
        let unloaded = await fixture.waitUntil {
            fixture.coordinator.modelStatuses[SpeechModelCatalog.defaultModelID] == .downloaded
        }
        #expect(unloaded)
        #expect(await fixture.speech.unloadCount == 1)
    }

    @Test("Accessibility fallback shows transient clipboard notice and clears after 4 seconds")
    func accessibilityFallbackShowsNotice() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.inserter.setOutcome(.copiedToClipboardFallback)
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })
        #expect(fixture.coordinator.transientNotice?.contains("Accessibility") == true)

        await fixture.advanceClock(by: .seconds(4))
        #expect(await fixture.waitUntil { fixture.coordinator.transientNotice == nil })
    }

    @Test("Silence auto-stop finishes listening once silence threshold elapses")
    func silenceAutoStopFinishesSession() async {
        let fixture = CoordinatorFixture(
            settings: DictationSettings(
                silenceAutoStop: .seconds30,
                modelUnloadDelay: .never
            )
        )
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        // Advance in polling intervals up to 30 seconds of silence.
        for _ in 0..<3 {
            await fixture.advanceClock(by: .seconds(10))
        }
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .stopping })

        // Advance past the 250 ms stop-tail to complete transcription.
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })
        #expect(await fixture.inserter.insertedTexts == ["Hello swift pm. "])
    }

    @Test("Keeps at most 10 recent transcripts, copies any selected entry, and clears history")
    func recentTranscriptsCapCopyAndClear() async throws {
        let fixture = CoordinatorFixture(
            settings: DictationSettings(
                silenceAutoStop: .off,
                modelUnloadDelay: .never,
                removeFillerWords: false,
                autoPunctuateSentences: false
            )
        )
        await fixture.coordinator.bootstrap()

        for index in 1...12 {
            await fixture.speech.setTranscript("Utterance \(index)")
            fixture.coordinator.startDictation()
            #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })
            fixture.coordinator.stopDictation()
            await fixture.advanceClock(by: .milliseconds(250))
            #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })
        }

        let recent = fixture.coordinator.recentTranscripts
        #expect(recent.count == 10)
        #expect(recent.first?.text == "Utterance 12")
        #expect(recent.last?.text == "Utterance 3")

        let selected = try #require(recent.dropFirst(2).first)
        fixture.coordinator.copyTranscript(selected)
        let copied = await fixture.waitUntil {
            fixture.coordinator.transientNotice == "Copied transcript."
        }
        #expect(copied)
        #expect(await fixture.inserter.copiedTexts == ["Utterance 10"])

        fixture.coordinator.clearRecentTranscripts()
        #expect(fixture.coordinator.recentTranscripts.isEmpty)
        #expect(fixture.coordinator.lastTranscript == nil)
    }

    @Test("RecentTranscript menuPreview collapses whitespace and truncates long text")
    func recentTranscriptMenuPreview() {
        let singleLine = RecentTranscript(text: "Short note.")
        #expect(singleLine.menuPreview(maxLength: 55) == "Short note.")
        #expect(singleLine.menuTooltip(previewMaxLength: 55) == nil)

        let short = RecentTranscript(text: "Line one\n\n   line two")
        #expect(short.menuPreview(maxLength: 55) == "Line one line two")
        #expect(short.menuTooltip(previewMaxLength: 55) == "Line one\n\n   line two")

        let long = RecentTranscript(text: "This is a much longer transcript intended for menu truncation")
        let preview = long.menuPreview(maxLength: 20)
        #expect(preview.count == 20)
        #expect(preview.hasSuffix("…"))
        #expect(long.menuTooltip(preview: preview) == long.text)
    }

    @Test("Recent transcripts are not persisted or loaded when opt-in persistence is off")
    func recentTranscriptsStayInMemoryByDefault() async {
        let fixture = CoordinatorFixture(
            settings: DictationSettings(
                silenceAutoStop: .off,
                modelUnloadDelay: .never,
                persistRecentTranscripts: false
            ),
            initialStoredTranscripts: [RecentTranscript(text: "Stale disk entry")]
        )
        await fixture.coordinator.bootstrap()

        #expect(fixture.coordinator.recentTranscripts.isEmpty)

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })
        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })

        #expect(fixture.coordinator.recentTranscripts.count == 1)
        #expect(fixture.transcriptStore.saveCount == 0)
    }

    @Test("Opt-in persistence loads saved transcripts, saves new ones, and clears disk when disabled")
    func optInTranscriptPersistenceLifecycle() async {
        let existing = RecentTranscript(text: "Previous session note")
        let fixture = CoordinatorFixture(
            settings: DictationSettings(
                silenceAutoStop: .off,
                modelUnloadDelay: .never,
                removeFillerWords: false,
                autoPunctuateSentences: false,
                persistRecentTranscripts: true
            ),
            initialStoredTranscripts: [existing]
        )
        await fixture.coordinator.bootstrap()

        #expect(fixture.coordinator.recentTranscripts == [existing])

        await fixture.speech.setTranscript("New note")
        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })
        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })

        #expect(fixture.transcriptStore.stored.map(\.text) == ["New note", "Previous session note"])

        // Disabling persistence clears saved transcripts from disk immediately.
        fixture.coordinator.updateSettings { $0.persistRecentTranscripts = false }
        #expect(fixture.transcriptStore.stored.isEmpty)
        #expect(fixture.transcriptStore.clearCount == 1)
    }

    @Test("Transcript history limit Off discards new transcripts, skips loading disk, and wipes existing history")
    func transcriptHistoryLimitOffRetainsNothing() async {
        let existing = RecentTranscript(text: "Old note")
        let offAtLaunch = CoordinatorFixture(
            settings: DictationSettings(
                silenceAutoStop: .off,
                modelUnloadDelay: .never,
                transcriptHistoryLimit: .off,
                persistRecentTranscripts: true
            ),
            initialStoredTranscripts: [existing]
        )
        await offAtLaunch.coordinator.bootstrap()
        #expect(offAtLaunch.coordinator.recentTranscripts.isEmpty)

        await offAtLaunch.speech.setTranscript("Secret phrase")
        offAtLaunch.coordinator.startDictation()
        #expect(await offAtLaunch.waitUntil { offAtLaunch.coordinator.session.phase == .listening })
        offAtLaunch.coordinator.stopDictation()
        await offAtLaunch.advanceClock(by: .milliseconds(250))
        #expect(await offAtLaunch.waitUntil { offAtLaunch.coordinator.session.phase == .idle })

        #expect(offAtLaunch.coordinator.recentTranscripts.isEmpty)
        #expect(offAtLaunch.transcriptStore.saveCount == 0)

        // Switching from enabled to Off wipes both in-memory and disk history immediately.
        let active = CoordinatorFixture(
            settings: DictationSettings(
                silenceAutoStop: .off,
                modelUnloadDelay: .never,
                removeFillerWords: false,
                autoPunctuateSentences: false,
                transcriptHistoryLimit: .entries25,
                persistRecentTranscripts: true
            ),
            initialStoredTranscripts: (1...15).map { RecentTranscript(text: "Item \($0)") }
        )
        await active.coordinator.bootstrap()
        #expect(active.coordinator.recentTranscripts.count == 15)

        active.coordinator.updateSettings { $0.transcriptHistoryLimit = .entries10 }
        #expect(active.coordinator.recentTranscripts.count == 10)
        #expect(active.transcriptStore.stored.count == 10)

        active.coordinator.updateSettings { $0.transcriptHistoryLimit = .off }
        #expect(active.coordinator.recentTranscripts.isEmpty)
        #expect(active.transcriptStore.stored.isEmpty)
        #expect(active.transcriptStore.clearCount == 1)
    }

    @Test("Input Monitoring is needed only when per-keyboard shortcuts exist and updates monitor on grant")
    func inputMonitoringNeededOnlyForPerKeyboardBindings() async {
        let externalKeyboard = KeyboardDevice(
            name: "Keychron Q1",
            isBuiltIn: false,
            vendorID: 13_364,
            productID: 1_000
        )
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.permissions.setSnapshot(
            PermissionSnapshot(
                microphone: .granted,
                accessibilityGranted: true,
                inputMonitoringGranted: false
            )
        )
        await fixture.coordinator.bootstrap()

        #expect(fixture.coordinator.availableKeyboards.count == 1)
        #expect(fixture.coordinator.needsInputMonitoringPermission == false)
        #expect(await fixture.permissions.inputMonitoringRequestCount == 0)

        fixture.coordinator.updateSettings { settings in
            settings.shortcutBindings.append(
                ShortcutBinding(
                    scope: .specific(externalKeyboard),
                    shortcut: .keyCombo(keyCode: 0x4F, modifiers: [], keyLabel: "F18")
                )
            )
        }
        #expect(fixture.coordinator.needsInputMonitoringPermission == true)
        #expect(await fixture.waitUntil { await fixture.shortcuts.activeBindings.count == 2 })

        await fixture.coordinator.requestInputMonitoringPermission()
        #expect(await fixture.permissions.inputMonitoringRequestCount == 1)
        #expect(fixture.coordinator.needsInputMonitoringPermission == false)
    }

    @Test("Starting dictation opens Settings on Permissions tab when Microphone or Accessibility is missing")
    func missingPermissionsOpenSettingsOnDictationStart() async {
        // When Microphone and Accessibility are granted, starting dictation does not steal focus.
        let grantedFixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await grantedFixture.coordinator.bootstrap()
        grantedFixture.coordinator.startDictation()
        #expect(await grantedFixture.waitUntil { grantedFixture.coordinator.session.phase == .listening })
        #expect(grantedFixture.coordinator.settingsPresentationRequestCount == 0)
        grantedFixture.coordinator.cancelDictation()

        // When Microphone is denied, starting dictation requests opening Settings on the Permissions tab.
        let deniedMicFixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await deniedMicFixture.permissions.setSnapshot(
            PermissionSnapshot(microphone: .denied, accessibilityGranted: true, inputMonitoringGranted: true)
        )
        await deniedMicFixture.coordinator.bootstrap()
        #expect(deniedMicFixture.coordinator.hasMissingPermissions == true)
        deniedMicFixture.coordinator.startDictation()
        let errored = await deniedMicFixture.waitUntil {
            if case .error = deniedMicFixture.coordinator.session.phase {
                return true
            }
            return false
        }
        #expect(errored)
        #expect(deniedMicFixture.coordinator.settingsPresentationRequestCount == 1)
        #expect(deniedMicFixture.coordinator.selectedSettingsTab == .permissions)

        // When Accessibility is missing, starting dictation also opens Settings on the Permissions tab.
        let missingAXFixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await missingAXFixture.permissions.setSnapshot(
            PermissionSnapshot(microphone: .granted, accessibilityGranted: false, inputMonitoringGranted: true)
        )
        await missingAXFixture.coordinator.bootstrap()
        #expect(missingAXFixture.coordinator.hasMissingPermissions == true)
        missingAXFixture.coordinator.startDictation()
        #expect(await missingAXFixture.waitUntil { missingAXFixture.coordinator.settingsPresentationRequestCount == 1 })
        #expect(missingAXFixture.coordinator.selectedSettingsTab == .permissions)
        missingAXFixture.coordinator.cancelDictation()
    }

    @Test("Software updater probes quietly with cooldown, publishes available versions, and toggles auto-updates")
    func softwareUpdaterLifecycle() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.coordinator.bootstrap()

        #expect(fixture.coordinator.updateCapabilities.isConfigured == true)
        #expect(fixture.coordinator.updateCapabilities.canCheckForUpdates == true)
        #expect(fixture.coordinator.updateCapabilities.automaticallyUpdates == true)

        #expect(await fixture.waitUntil { await fixture.updater.probeCount == 1 })

        // Immediate repeat probe is suppressed by cooldown until 5 minutes elapse.
        fixture.coordinator.probeForUpdatesIfNeeded()
        await Task.yield()
        #expect(await fixture.updater.probeCount == 1)

        fixture.clock.advance(by: DictationCoordinator.updateProbeCooldown)
        fixture.coordinator.probeForUpdatesIfNeeded()
        #expect(await fixture.waitUntil { await fixture.updater.probeCount == 2 })

        await fixture.updater.simulateAvailableUpdate("0.2.0")
        #expect(await fixture.waitUntil { fixture.coordinator.updateCapabilities.availableUpdateVersion == "0.2.0" })

        fixture.coordinator.checkForUpdates()
        #expect(await fixture.waitUntil { await fixture.updater.checkCount == 1 })

        fixture.coordinator.setAutomaticallyUpdates(false)
        #expect(
            await fixture.waitUntil {
                !fixture.coordinator.updateCapabilities.automaticallyUpdates
                    && fixture.coordinator.updateCapabilities.availableUpdateVersion == nil
            }
        )

        fixture.clock.advance(by: DictationCoordinator.updateProbeCooldown)
        fixture.coordinator.probeForUpdatesIfNeeded()
        await Task.yield()
        #expect(await fixture.updater.probeCount == 2)
    }

    @Test("Bootstrap preloads the downloaded active model unless unload is immediate")
    func bootstrapPreloadsDownloadedActiveModel() async {
        let defaultID = SpeechModelCatalog.defaultModelID
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .minutes15))
        await fixture.speech.setPauseNextLoad(true)
        await fixture.coordinator.bootstrap()

        #expect(await fixture.waitUntil { fixture.coordinator.modelStatuses[defaultID] == .preparing })
        await fixture.speech.resumePausedLoad()
        #expect(await fixture.waitUntil { fixture.coordinator.modelStatuses[defaultID] == .loaded })

        let immediateFixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .immediately))
        await immediateFixture.coordinator.bootstrap()
        await Task.yield()
        #expect(immediateFixture.coordinator.modelStatuses[defaultID] == .downloaded)
    }

    @Test("Selecting a downloaded model preloads it through preparing into loaded unless unload is immediate")
    func selectModelPreloadsInBackground() async throws {
        let ultra = try #require(SpeechModelCatalog.model(for: "parakeet-ultra"))
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .minutes5))
        await fixture.speech.setStatus(.downloaded, for: ultra.id)
        await fixture.coordinator.bootstrap()
        #expect(
            await fixture.waitUntil {
                fixture.coordinator.modelStatuses[SpeechModelCatalog.defaultModelID] == .loaded
            }
        )

        await fixture.speech.setPauseNextLoad(true)
        fixture.coordinator.selectModel(ultra)
        #expect(await fixture.waitUntil { fixture.coordinator.modelStatuses[ultra.id] == .preparing })

        await fixture.speech.resumePausedLoad()
        #expect(await fixture.waitUntil { fixture.coordinator.modelStatuses[ultra.id] == .loaded })

        // Immediate unload mode skips background preloading.
        let immediateFixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .immediately))
        await immediateFixture.speech.setStatus(.downloaded, for: ultra.id)
        await immediateFixture.coordinator.bootstrap()
        immediateFixture.coordinator.selectModel(ultra)
        await Task.yield()
        #expect(immediateFixture.coordinator.modelStatuses[ultra.id] == .downloaded)
    }

    @Test("Cold model load during transcription surfaces loading state until model is ready")
    func coldLoadSurfacesLoadingStateDuringTranscription() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .immediately))
        await fixture.speech.setPauseNextLoad(true)
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))

        #expect(await fixture.waitUntil { fixture.coordinator.isLoadingModelForTranscription == true })
        await fixture.speech.resumePausedLoad()

        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })
        #expect(fixture.coordinator.isLoadingModelForTranscription == false)
        #expect(await fixture.inserter.insertedTexts == ["Hello swift pm. "])
    }

    @Test("Standalone spoken formatting command inserts cleanly without adding a blank recent transcript")
    func standaloneFormattingCommandSkipsRecentTranscriptHistory() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.speech.setTranscript("New paragraph")
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })
        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })

        #expect(await fixture.inserter.insertedTexts == ["\n\n"])
        #expect(fixture.coordinator.recentTranscripts.isEmpty)
    }

    @Test("Downloading a model selects and preloads it automatically, while cancelling preserves the active model")
    func downloadAutoSelectsAndCancelPreloadLifecycle() async throws {
        let defaultModel = SpeechModelCatalog.defaultModel
        let ultra = try #require(SpeechModelCatalog.model(for: "parakeet-ultra"))
        let small = try #require(SpeechModelCatalog.model(for: "whisper-small"))
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .minutes15))
        await fixture.coordinator.bootstrap()
        #expect(
            await fixture.waitUntil {
                fixture.coordinator.modelStatuses[defaultModel.id] == .loaded
            }
        )

        await fixture.speech.setPauseNextDownload(true)
        fixture.coordinator.downloadModel(ultra)
        #expect(
            await fixture.waitUntil {
                fixture.coordinator.modelStatuses[ultra.id] == .downloading(progress: 0.5)
            }
        )
        #expect(fixture.coordinator.settings.selectedModelID == defaultModel.id)
        fixture.coordinator.cancelModelDownload(ultra)
        await fixture.speech.resumePausedDownload()
        #expect(await fixture.waitUntil { fixture.coordinator.modelStatuses[ultra.id] == .notDownloaded })
        #expect(fixture.coordinator.settings.selectedModelID == defaultModel.id)
        #expect(fixture.coordinator.modelStatuses[defaultModel.id] == .loaded)

        fixture.coordinator.downloadModel(ultra)
        #expect(
            await fixture.waitUntil {
                fixture.coordinator.settings.selectedModelID == ultra.id
                    && fixture.coordinator.modelStatuses[ultra.id] == .loaded
            }
        )
        #expect(fixture.coordinator.modelStatuses[defaultModel.id] == .downloaded)

        await fixture.speech.setPauseNextLoad(true)
        fixture.coordinator.selectModel(defaultModel)
        #expect(await fixture.waitUntil { fixture.coordinator.modelStatuses[defaultModel.id] == .preparing })

        fixture.coordinator.selectModel(ultra)
        await fixture.speech.resumePausedLoad()
        #expect(await fixture.waitUntil { fixture.coordinator.modelStatuses[defaultModel.id] == .downloaded })
        #expect(fixture.coordinator.modelStatuses[ultra.id] == .loaded)

        await fixture.speech.setStatus(.downloaded, for: small.id)
        fixture.coordinator.selectModel(small)
        #expect(await fixture.waitUntil { fixture.coordinator.modelStatuses[small.id] == .loaded })
    }

    @Test("Silent recording skips speech engine and inserts nothing")
    func silentRecordingSkipsTranscription() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.audio.setSamples(Array(repeating: 0, count: 16_000))
        await fixture.speech.setTranscript("Thank you.")
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })
        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })

        #expect(await fixture.speech.transcribeCount == 0)
        #expect(await fixture.inserter.insertedTexts.isEmpty)
        #expect(fixture.coordinator.recentTranscripts.isEmpty)
    }

    @Test("Floating HUD starts dismissing before text insertion finishes its clipboard restore window")
    func hudDismissesBeforeClipboardRestoreCompletes() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.inserter.setPauseNextInsert(true)
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })
        #expect(fixture.coordinator.isHUDVisible == true)

        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))

        // While insert() is still waiting out clipboard restoration, the HUD is already dismissed.
        #expect(await fixture.waitUntil { await fixture.inserter.isPausedInInsert })
        #expect(fixture.coordinator.isInsertingTranscript == true)
        #expect(fixture.coordinator.session.phase == .stopping)
        #expect(fixture.coordinator.isHUDVisible == false)

        await fixture.inserter.resumePausedInsert()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })
        #expect(fixture.coordinator.isInsertingTranscript == false)
        #expect(fixture.coordinator.isHUDVisible == false)
    }

    @Test("Model-ready notification uses the connected external keyboard shortcut without +N suffix")
    func readyNotificationUsesConnectedKeyboardShortcut() async {
        let builtIn = KeyboardDevice(name: "Apple Internal Keyboard", isBuiltIn: true)
        let external = KeyboardDevice(
            name: "NuPhy Air75 V2",
            isBuiltIn: false,
            vendorID: 6_645,
            productID: 12_870
        )
        let fixture = CoordinatorFixture(
            settings: DictationSettings(
                shortcutBindings: [
                    ShortcutBinding(scope: .anyKeyboard, shortcut: .singleModifier(.rightOption)),
                    ShortcutBinding(
                        scope: .specific(external),
                        shortcut: .keyCombo(keyCode: 0x4F, modifiers: [], keyLabel: "F18")
                    ),
                ],
                modelUnloadDelay: .never
            )
        )
        await fixture.shortcuts.setKeyboards([builtIn, external])
        await fixture.speech.setStatus(.notDownloaded, for: SpeechModelCatalog.defaultModelID)
        await fixture.coordinator.bootstrap()

        #expect(fixture.coordinator.primaryShortcutDisplayString == "F18")

        fixture.coordinator.startDictation()
        let notified = await fixture.waitUntil {
            await fixture.notifier.messages.last?.title.contains("Ready") == true
        }
        #expect(notified)

        let readyMessage = await fixture.notifier.messages.last
        #expect(readyMessage?.body == "Press F18 to start dictating.")
        #expect(fixture.coordinator.transientNotice?.contains("Press F18 to dictate.") == true)

        await fixture.shortcuts.setKeyboards([builtIn])
        await fixture.coordinator.refreshEnvironment()
        #expect(fixture.coordinator.primaryShortcutDisplayString == "Right Option")
    }

    @Test("Download finishing during active dictation defers model activation until the session ends")
    func downloadDuringActiveSessionDefersActivation() async throws {
        let defaultModel = SpeechModelCatalog.defaultModel
        let ultra = try #require(SpeechModelCatalog.model(for: "parakeet-ultra"))
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .minutes15))
        await fixture.coordinator.bootstrap()
        #expect(
            await fixture.waitUntil {
                fixture.coordinator.modelStatuses[defaultModel.id] == .loaded
            }
        )

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        fixture.coordinator.downloadModel(ultra)
        #expect(await fixture.waitUntil { fixture.coordinator.modelStatuses[ultra.id] == .downloaded })
        #expect(fixture.coordinator.settings.selectedModelID == defaultModel.id)

        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })
        #expect(
            await fixture.waitUntil {
                fixture.coordinator.settings.selectedModelID == ultra.id
                    && fixture.coordinator.modelStatuses[ultra.id] == .loaded
            }
        )
    }

    @Test("Long dictation incrementally pastes confirmed sentences, trims audio, and stores one history entry")
    func longDictationStreamsAndStoresSingleHistoryEntry() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.audio.setSamples(fakeSpeechSamples(count: 16_000 * 10))
        let pass1 = TranscriptionOutput(
            text: "First sentence is done. Second sentence starts",
            segments: [
                TimedTranscriptSegment(
                    text: "First sentence is done. Second sentence starts",
                    startTime: 0.0,
                    endTime: 5.0,
                    words: [
                        TimedTranscriptWord(text: "First", startTime: 0.0, endTime: 0.4),
                        TimedTranscriptWord(text: "sentence", startTime: 0.5, endTime: 1.0),
                        TimedTranscriptWord(text: "is", startTime: 1.1, endTime: 1.3),
                        TimedTranscriptWord(text: "done.", startTime: 1.4, endTime: 2.0),
                        TimedTranscriptWord(text: "Second", startTime: 2.6, endTime: 3.0),
                        TimedTranscriptWord(text: "sentence", startTime: 3.1, endTime: 3.6),
                        TimedTranscriptWord(text: "starts", startTime: 3.7, endTime: 4.2),
                    ]
                )
            ]
        )
        let pass2 = TranscriptionOutput(
            text: "First sentence is done. Second sentence starts here",
            segments: [
                TimedTranscriptSegment(
                    text: "First sentence is done. Second sentence starts here",
                    startTime: 0.0,
                    endTime: 6.0,
                    words: [
                        TimedTranscriptWord(text: "First", startTime: 0.0, endTime: 0.4),
                        TimedTranscriptWord(text: "sentence", startTime: 0.5, endTime: 1.0),
                        TimedTranscriptWord(text: "is", startTime: 1.1, endTime: 1.3),
                        TimedTranscriptWord(text: "done.", startTime: 1.4, endTime: 2.0),
                        TimedTranscriptWord(text: "Second", startTime: 2.6, endTime: 3.0),
                        TimedTranscriptWord(text: "sentence", startTime: 3.1, endTime: 3.6),
                        TimedTranscriptWord(text: "starts", startTime: 3.7, endTime: 4.2),
                        TimedTranscriptWord(text: "here", startTime: 4.3, endTime: 4.9),
                    ]
                )
            ]
        )
        let finalPass = TranscriptionOutput(
            text: "Second sentence starts here and finishes cleanly.",
            segments: [
                TimedTranscriptSegment(
                    text: "Second sentence starts here and finishes cleanly.",
                    startTime: 0.3,
                    endTime: 4.0,
                    words: [
                        TimedTranscriptWord(text: "Second", startTime: 0.3, endTime: 0.7),
                        TimedTranscriptWord(text: "sentence", startTime: 0.8, endTime: 1.3),
                        TimedTranscriptWord(text: "starts", startTime: 1.4, endTime: 1.9),
                        TimedTranscriptWord(text: "here", startTime: 2.0, endTime: 2.4),
                        TimedTranscriptWord(text: "and", startTime: 2.5, endTime: 2.8),
                        TimedTranscriptWord(text: "finishes", startTime: 2.9, endTime: 3.4),
                        TimedTranscriptWord(text: "cleanly.", startTime: 3.5, endTime: 4.0),
                    ]
                )
            ]
        )
        await fixture.speech.enqueueDetailedOutputs([pass1, pass2, finalPass])
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        // First poll runs pass 1 (builds hypothesis, does not commit yet).
        await fixture.advanceClock(by: .seconds(3), waitingForAtLeast: 2)
        #expect(await fixture.waitUntil { await fixture.speech.detailedTranscribeCount == 1 })
        #expect(await fixture.inserter.insertedTexts.isEmpty)

        // Add 3 s of new speech and advance to pass 2 -> confirms and pastes first sentence mid-session.
        await fixture.audio.appendSamples(fakeSpeechSamples(count: 16_000 * 3))
        await fixture.advanceClock(by: .seconds(3), waitingForAtLeast: 2)
        #expect(await fixture.waitUntil { await fixture.inserter.insertedTexts == ["First sentence is done."] })
        #expect(await fixture.audio.trimOffsets == [36_800])

        // Stop dictation -> finalizes only the tail and records one combined transcript in history.
        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })

        #expect(
            await fixture.inserter.insertedTexts == [
                "First sentence is done.",
                " Second sentence starts here and finishes cleanly. ",
            ]
        )
        #expect(fixture.coordinator.recentTranscripts.count == 1)
        #expect(
            fixture.coordinator.recentTranscripts.first?.text
                == "First sentence is done. Second sentence starts here and finishes cleanly."
        )
        #expect(await fixture.speech.receivedContextPrompts.last == "First sentence is done.")
    }

    @Test("Temporary app switch buffers incremental commits and flushes them when focus returns")
    func temporaryAppSwitchBuffersAndFlushesOnReturn() async {
        let notesApp = InsertionTargetApp(processIdentifier: 100, localizedName: "Notes")
        let browserApp = InsertionTargetApp(processIdentifier: 200, localizedName: "Safari")
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.inserter.setActiveTargetApp(notesApp)
        await fixture.audio.setSamples(fakeSpeechSamples(count: 16_000 * 10))

        let pass = TranscriptionOutput(
            text: "First sentence is ready. Second sentence begins",
            segments: [
                TimedTranscriptSegment(
                    text: "First sentence is ready. Second sentence begins",
                    startTime: 0.0,
                    endTime: 5.0,
                    words: [
                        TimedTranscriptWord(text: "First", startTime: 0.0, endTime: 0.4),
                        TimedTranscriptWord(text: "sentence", startTime: 0.5, endTime: 1.0),
                        TimedTranscriptWord(text: "is", startTime: 1.1, endTime: 1.3),
                        TimedTranscriptWord(text: "ready.", startTime: 1.4, endTime: 2.0),
                        TimedTranscriptWord(text: "Second", startTime: 2.6, endTime: 3.0),
                        TimedTranscriptWord(text: "sentence", startTime: 3.1, endTime: 3.6),
                        TimedTranscriptWord(text: "begins", startTime: 3.7, endTime: 4.3),
                    ]
                )
            ]
        )
        let finalPass = TranscriptionOutput(
            text: "Second sentence begins and ends.",
            segments: [
                TimedTranscriptSegment(text: "Second sentence begins and ends.", startTime: 0.2, endTime: 3.0)
            ]
        )
        await fixture.speech.enqueueDetailedOutputs([pass, pass, finalPass])
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        await fixture.advanceClock(by: .seconds(3), waitingForAtLeast: 2)
        #expect(await fixture.waitUntil { await fixture.speech.detailedTranscribeCount == 1 })

        // User switches to Safari before the second pass commits.
        await fixture.inserter.setActiveTargetApp(browserApp)
        await fixture.audio.appendSamples(fakeSpeechSamples(count: 16_000 * 3))
        await fixture.advanceClock(by: .seconds(3), waitingForAtLeast: 2)
        #expect(await fixture.waitUntil { await fixture.audio.trimOffsets.count == 1 })
        #expect(await fixture.inserter.insertedTexts.isEmpty)

        // User returns to Notes; wait until silence, continuous, and pending-flush timers are all armed before advancing.
        await fixture.inserter.setActiveTargetApp(notesApp)
        await fixture.advanceClock(by: .seconds(1), waitingForAtLeast: 3)
        #expect(await fixture.waitUntil { await fixture.inserter.insertedTexts == ["First sentence is ready."] })

        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })
        #expect(
            await fixture.inserter.insertedTexts == [
                "First sentence is ready.",
                " Second sentence begins and ends. ",
            ]
        )
    }

    @Test("Stopping in a different app defers remaining paste silently until focus returns within 60 seconds")
    func stoppingInDifferentAppDefersRemainingPasteUntilFocusReturns() async {
        let notesApp = InsertionTargetApp(processIdentifier: 100, localizedName: "Notes")
        let browserApp = InsertionTargetApp(processIdentifier: 200, localizedName: "Safari")
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.inserter.setActiveTargetApp(notesApp)
        await fixture.audio.setSamples(fakeSpeechSamples(count: 16_000 * 10))

        let pass = TranscriptionOutput(
            text: "First sentence is pasted. Second sentence starts",
            segments: [
                TimedTranscriptSegment(
                    text: "First sentence is pasted. Second sentence starts",
                    startTime: 0.0,
                    endTime: 5.0,
                    words: [
                        TimedTranscriptWord(text: "First", startTime: 0.0, endTime: 0.4),
                        TimedTranscriptWord(text: "sentence", startTime: 0.5, endTime: 1.0),
                        TimedTranscriptWord(text: "is", startTime: 1.1, endTime: 1.3),
                        TimedTranscriptWord(text: "pasted.", startTime: 1.4, endTime: 2.0),
                        TimedTranscriptWord(text: "Second", startTime: 2.6, endTime: 3.0),
                        TimedTranscriptWord(text: "sentence", startTime: 3.1, endTime: 3.6),
                        TimedTranscriptWord(text: "starts", startTime: 3.7, endTime: 4.2),
                    ]
                )
            ]
        )
        let finalPass = TranscriptionOutput(
            text: "Second sentence starts here.",
            segments: [
                TimedTranscriptSegment(text: "Second sentence starts here.", startTime: 0.2, endTime: 2.5)
            ]
        )
        await fixture.speech.enqueueDetailedOutputs([pass, pass, finalPass])
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        await fixture.advanceClock(by: .seconds(3), waitingForAtLeast: 2)
        #expect(await fixture.waitUntil { await fixture.speech.detailedTranscribeCount == 1 })
        await fixture.audio.appendSamples(fakeSpeechSamples(count: 16_000 * 3))
        await fixture.advanceClock(by: .seconds(3), waitingForAtLeast: 2)
        #expect(await fixture.waitUntil { await fixture.inserter.insertedTexts == ["First sentence is pasted."] })

        // Switch away to Safari and stop -> remaining tail waits silently without overwriting clipboard or showing a notice.
        await fixture.inserter.setActiveTargetApp(browserApp)
        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })

        #expect(await fixture.inserter.insertedTexts == ["First sentence is pasted."])
        #expect(await fixture.inserter.copiedTexts.isEmpty)
        #expect(fixture.coordinator.transientNotice == nil)
        #expect(
            fixture.coordinator.recentTranscripts.first?.text
                == "First sentence is pasted. Second sentence starts here."
        )

        // Stay in Safari briefly; nothing pastes into Safari.
        await fixture.advanceClock(by: .milliseconds(500))
        #expect(await fixture.inserter.insertedTexts == ["First sentence is pasted."])

        // Return to Notes within 60 seconds -> deferred tail pastes automatically.
        await fixture.inserter.setActiveTargetApp(notesApp)
        await fixture.advanceClock(by: .milliseconds(500))
        #expect(
            await fixture.waitUntil {
                await fixture.inserter.insertedTexts == [
                    "First sentence is pasted.",
                    " Second sentence starts here. ",
                ]
            }
        )
    }

    @Test("Deferred post-stop paste expires cleanly after 60 seconds without returning to the original app")
    func deferredPostStopPasteExpiresAfterTimeout() async {
        let notesApp = InsertionTargetApp(processIdentifier: 100, localizedName: "Notes")
        let browserApp = InsertionTargetApp(processIdentifier: 200, localizedName: "Safari")
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.inserter.setActiveTargetApp(notesApp)
        await fixture.audio.setSamples(fakeSpeechSamples(count: 16_000 * 10))

        let pass = TranscriptionOutput(
            text: "First sentence is pasted. Second sentence starts",
            segments: [
                TimedTranscriptSegment(
                    text: "First sentence is pasted. Second sentence starts",
                    startTime: 0.0,
                    endTime: 5.0,
                    words: [
                        TimedTranscriptWord(text: "First", startTime: 0.0, endTime: 0.4),
                        TimedTranscriptWord(text: "sentence", startTime: 0.5, endTime: 1.0),
                        TimedTranscriptWord(text: "is", startTime: 1.1, endTime: 1.3),
                        TimedTranscriptWord(text: "pasted.", startTime: 1.4, endTime: 2.0),
                        TimedTranscriptWord(text: "Second", startTime: 2.6, endTime: 3.0),
                        TimedTranscriptWord(text: "sentence", startTime: 3.1, endTime: 3.6),
                        TimedTranscriptWord(text: "starts", startTime: 3.7, endTime: 4.2),
                    ]
                )
            ]
        )
        let finalPass = TranscriptionOutput(
            text: "Second sentence expires.",
            segments: [
                TimedTranscriptSegment(text: "Second sentence expires.", startTime: 0.2, endTime: 2.5)
            ]
        )
        await fixture.speech.enqueueDetailedOutputs([pass, pass, finalPass])
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        await fixture.advanceClock(by: .seconds(3), waitingForAtLeast: 2)
        #expect(await fixture.waitUntil { await fixture.speech.detailedTranscribeCount == 1 })
        await fixture.audio.appendSamples(fakeSpeechSamples(count: 16_000 * 3))
        await fixture.advanceClock(by: .seconds(3), waitingForAtLeast: 2)
        #expect(await fixture.waitUntil { await fixture.inserter.insertedTexts == ["First sentence is pasted."] })

        await fixture.inserter.setActiveTargetApp(browserApp)
        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })

        // Advance past the 60-second window while staying in Safari.
        await fixture.advanceClock(by: .seconds(61))
        #expect(await fixture.waitUntil { fixture.clock.waiterCount == 0 })

        // Returning to Notes after expiry does not paste stale text; full transcript remains in history.
        await fixture.inserter.setActiveTargetApp(notesApp)
        #expect(await fixture.inserter.insertedTexts == ["First sentence is pasted."])
        #expect(
            fixture.coordinator.recentTranscripts.first?.text == "First sentence is pasted. Second sentence expires."
        )
    }

    @Test("Pasting a transcript from history waits for menu dismissal and pastes directly")
    func pasteTranscriptFromHistoryPastesDirectly() async throws {
        let fixture = CoordinatorFixture(
            settings: DictationSettings(
                modelUnloadDelay: .never,
                transcriptHistoryLimit: .entries10,
                persistRecentTranscripts: true
            ),
            initialStoredTranscripts: [RecentTranscript(text: "Saved paragraph.")]
        )
        await fixture.coordinator.bootstrap()

        let entry = try #require(fixture.coordinator.recentTranscripts.first)
        fixture.coordinator.pasteTranscript(entry)
        await fixture.advanceClock(by: .milliseconds(120))
        #expect(await fixture.waitUntil { await fixture.inserter.insertedTexts == ["Saved paragraph. "] })
        #expect(fixture.coordinator.transientNotice == nil)

        // Falls back to clipboard copy with notice when Accessibility is missing.
        await fixture.inserter.setOutcome(.copiedToClipboardFallback)
        fixture.coordinator.pasteTranscript(entry)
        await fixture.advanceClock(by: .milliseconds(120))
        #expect(
            await fixture.waitUntil {
                fixture.coordinator.transientNotice?.contains("Accessibility") == true
            }
        )
    }

    @Test("Final tail failure during continuous dictation retains remaining audio and succeeds on retry")
    func finalTailFailureRetriesAndPreservesCombinedHistory() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.audio.setSamples(fakeSpeechSamples(count: 16_000 * 10))
        let pass = TranscriptionOutput(
            text: "First sentence already pasted. Tail starts",
            segments: [
                TimedTranscriptSegment(
                    text: "First sentence already pasted. Tail starts",
                    startTime: 0.0,
                    endTime: 5.0,
                    words: [
                        TimedTranscriptWord(text: "First", startTime: 0.0, endTime: 0.4),
                        TimedTranscriptWord(text: "sentence", startTime: 0.5, endTime: 1.0),
                        TimedTranscriptWord(text: "already", startTime: 1.1, endTime: 1.5),
                        TimedTranscriptWord(text: "pasted.", startTime: 1.6, endTime: 2.1),
                        TimedTranscriptWord(text: "Tail", startTime: 2.7, endTime: 3.1),
                        TimedTranscriptWord(text: "starts", startTime: 3.2, endTime: 3.7),
                    ]
                )
            ]
        )
        let retryPass = TranscriptionOutput(
            text: "Tail starts and recovers cleanly.",
            segments: [
                TimedTranscriptSegment(text: "Tail starts and recovers cleanly.", startTime: 0.2, endTime: 2.5)
            ]
        )
        await fixture.speech.enqueueDetailedOutputs([pass, pass, retryPass])
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        await fixture.advanceClock(by: .seconds(3), waitingForAtLeast: 2)
        #expect(await fixture.waitUntil { await fixture.speech.detailedTranscribeCount == 1 })
        await fixture.audio.appendSamples(fakeSpeechSamples(count: 16_000 * 3))
        await fixture.advanceClock(by: .seconds(3), waitingForAtLeast: 2)
        #expect(await fixture.waitUntil { await fixture.inserter.insertedTexts == ["First sentence already pasted."] })

        await fixture.speech.setFailNext(true)
        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(
            await fixture.waitUntil {
                if case .error = fixture.coordinator.session.phase {
                    return true
                }
                return false
            }
        )
        #expect(fixture.coordinator.canRetryLastFailure == true)

        fixture.coordinator.retryLastFailedTranscription()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })
        #expect(
            await fixture.inserter.insertedTexts == [
                "First sentence already pasted.",
                " Tail starts and recovers cleanly. ",
            ]
        )
        #expect(
            fixture.coordinator.recentTranscripts.first?.text
                == "First sentence already pasted. Tail starts and recovers cleanly."
        )
    }

    @Test("Cancel during continuous dictation discards pending buffered commits without further pastes")
    func cancelDuringContinuousDictationDiscardsPendingBuffer() async {
        let notesApp = InsertionTargetApp(processIdentifier: 100, localizedName: "Notes")
        let browserApp = InsertionTargetApp(processIdentifier: 200, localizedName: "Safari")
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.inserter.setActiveTargetApp(notesApp)
        await fixture.audio.setSamples(fakeSpeechSamples(count: 16_000 * 10))
        let pass = TranscriptionOutput(
            text: "Buffered sentence waits. Next words start",
            segments: [
                TimedTranscriptSegment(
                    text: "Buffered sentence waits. Next words start",
                    startTime: 0.0,
                    endTime: 5.0,
                    words: [
                        TimedTranscriptWord(text: "Buffered", startTime: 0.0, endTime: 0.5),
                        TimedTranscriptWord(text: "sentence", startTime: 0.6, endTime: 1.1),
                        TimedTranscriptWord(text: "waits.", startTime: 1.2, endTime: 1.8),
                        TimedTranscriptWord(text: "Next", startTime: 2.4, endTime: 2.8),
                        TimedTranscriptWord(text: "words", startTime: 2.9, endTime: 3.3),
                        TimedTranscriptWord(text: "start", startTime: 3.4, endTime: 3.9),
                    ]
                )
            ]
        )
        await fixture.speech.enqueueDetailedOutputs([pass, pass])
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        await fixture.advanceClock(by: .seconds(3), waitingForAtLeast: 2)
        #expect(await fixture.waitUntil { await fixture.speech.detailedTranscribeCount == 1 })

        // Switch away so the commit buffers instead of pasting, then cancel with Escape.
        await fixture.inserter.setActiveTargetApp(browserApp)
        await fixture.audio.appendSamples(fakeSpeechSamples(count: 16_000 * 3))
        await fixture.advanceClock(by: .seconds(3), waitingForAtLeast: 2)
        #expect(await fixture.waitUntil { await fixture.audio.trimOffsets.count == 1 })

        fixture.coordinator.cancelDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })

        await fixture.inserter.setActiveTargetApp(notesApp)
        await fixture.advanceClock(by: .seconds(2))
        #expect(await fixture.inserter.insertedTexts.isEmpty)
        #expect(await fixture.inserter.copiedTexts.isEmpty)
        #expect(fixture.coordinator.recentTranscripts.isEmpty)
    }

    @Test("Subsequent sentences commit on the shorter ongoing buffer threshold without waiting to re-activate")
    func subsequentSentencesCommitQuicklyAfterActivation() async {
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        // Start with 5.5 s of speech (above the 5.0 s initial activation threshold).
        await fixture.audio.setSamples(fakeSpeechSamples(count: 16_000 * 5 + 8_000))

        let pass1 = TranscriptionOutput(
            text: "First sentence is done. Second sentence finishes here. Third starts",
            segments: [
                TimedTranscriptSegment(
                    text: "First sentence is done. Second sentence finishes here. Third starts",
                    startTime: 0.0,
                    endTime: 5.5,
                    words: [
                        TimedTranscriptWord(text: "First", startTime: 0.0, endTime: 0.4),
                        TimedTranscriptWord(text: "sentence", startTime: 0.5, endTime: 1.0),
                        TimedTranscriptWord(text: "is", startTime: 1.1, endTime: 1.3),
                        TimedTranscriptWord(text: "done.", startTime: 1.4, endTime: 1.8),
                        TimedTranscriptWord(text: "Second", startTime: 2.2, endTime: 2.6),
                        TimedTranscriptWord(text: "sentence", startTime: 2.7, endTime: 3.1),
                        TimedTranscriptWord(text: "finishes", startTime: 3.2, endTime: 3.6),
                        TimedTranscriptWord(text: "here.", startTime: 3.7, endTime: 4.1),
                        TimedTranscriptWord(text: "Third", startTime: 4.6, endTime: 4.9),
                        TimedTranscriptWord(text: "starts", startTime: 5.0, endTime: 5.4),
                    ]
                )
            ]
        )
        let pass2 = TranscriptionOutput(
            text: "First sentence is done. Second sentence finishes",
            segments: [
                TimedTranscriptSegment(
                    text: "First sentence is done. Second sentence finishes",
                    startTime: 0.0,
                    endTime: 4.0,
                    words: [
                        TimedTranscriptWord(text: "First", startTime: 0.0, endTime: 0.4),
                        TimedTranscriptWord(text: "sentence", startTime: 0.5, endTime: 1.0),
                        TimedTranscriptWord(text: "is", startTime: 1.1, endTime: 1.3),
                        TimedTranscriptWord(text: "done.", startTime: 1.4, endTime: 1.8),
                        TimedTranscriptWord(text: "Second", startTime: 2.2, endTime: 2.6),
                        TimedTranscriptWord(text: "sentence", startTime: 2.7, endTime: 3.1),
                        TimedTranscriptWord(text: "finishes", startTime: 3.2, endTime: 3.6),
                    ]
                )
            ]
        )
        // After trimming at 2.0 s, only ~3.5 s remains (below 5.0 s initial threshold, above 3.0 s ongoing threshold).
        // Because Pass 2 already carried forward the remaining hypothesis, Pass 3 confirms and commits sentence 2 directly.
        let pass3 = TranscriptionOutput(
            text: "Second sentence finishes here. Third starts now",
            segments: [
                TimedTranscriptSegment(
                    text: "Second sentence finishes here. Third starts now",
                    startTime: 0.2,
                    endTime: 3.8,
                    words: [
                        TimedTranscriptWord(text: "Second", startTime: 0.2, endTime: 0.6),
                        TimedTranscriptWord(text: "sentence", startTime: 0.7, endTime: 1.1),
                        TimedTranscriptWord(text: "finishes", startTime: 1.2, endTime: 1.6),
                        TimedTranscriptWord(text: "here.", startTime: 1.7, endTime: 2.1),
                        TimedTranscriptWord(text: "Third", startTime: 2.6, endTime: 2.9),
                        TimedTranscriptWord(text: "starts", startTime: 3.0, endTime: 3.3),
                        TimedTranscriptWord(text: "now", startTime: 3.4, endTime: 3.7),
                    ]
                )
            ]
        )
        let finalPass = TranscriptionOutput(
            text: "Third starts now and continues cleanly.",
            segments: [
                TimedTranscriptSegment(text: "Third starts now and continues cleanly.", startTime: 0.2, endTime: 2.5)
            ]
        )
        await fixture.speech.enqueueDetailedOutputs([pass2, pass1, pass3, finalPass])
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        await fixture.advanceClock(by: .milliseconds(1200), waitingForAtLeast: 2)
        #expect(await fixture.waitUntil { await fixture.speech.detailedTranscribeCount == 1 })

        await fixture.audio.appendSamples(fakeSpeechSamples(count: 16_000 * 2))
        await fixture.advanceClock(by: .milliseconds(1200), waitingForAtLeast: 2)
        #expect(await fixture.waitUntil { await fixture.inserter.insertedTexts == ["First sentence is done."] })

        // Remaining buffer after trim is below 5 s; appending 1.5 s reaches the 3 s ongoing threshold and commits sentence 2 immediately.
        await fixture.audio.appendSamples(fakeSpeechSamples(count: 24_000))
        await fixture.advanceClock(by: .milliseconds(1200), waitingForAtLeast: 2)
        #expect(
            await fixture.waitUntil {
                await fixture.inserter.insertedTexts == [
                    "First sentence is done.",
                    " Second sentence finishes here.",
                ]
            }
        )

        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })
        #expect(
            fixture.coordinator.recentTranscripts.first?.text
                == "First sentence is done. Second sentence finishes here. Third starts now and continues cleanly."
        )
    }

    @Test("Starting a new dictation while the previous one is transcribing finishes both in order without blocking")
    func overlappingStartWhilePreviousTranscribingPreservesOrder() async {
        let notesApp = InsertionTargetApp(processIdentifier: 100, localizedName: "Notes")
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.inserter.setActiveTargetApp(notesApp)
        await fixture.speech.setTranscript("First dictation.")
        await fixture.speech.setPauseNextTranscribe(true)
        await fixture.coordinator.bootstrap()

        // Start and stop Dictation #1; pause inside its transcription pass.
        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })
        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { await fixture.speech.isPausedInTranscribe })
        #expect(fixture.coordinator.session.phase == .stopping)

        // Immediately start Dictation #2 while Dictation #1 is still transcribing.
        await fixture.speech.setTranscript("Second dictation.")
        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        // Let Dictation #1 finish in the background while Dictation #2 keeps listening.
        await fixture.speech.resumePausedTranscribe()
        #expect(await fixture.waitUntil { await fixture.inserter.insertedTexts == ["First dictation. "] })
        #expect(fixture.coordinator.session.phase == .listening)

        // Stop Dictation #2 -> pastes second and keeps both in recentTranscripts in reverse-chronological order.
        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })
        #expect(
            await fixture.inserter.insertedTexts == [
                "First dictation. ",
                "Second dictation. ",
            ]
        )
        #expect(fixture.coordinator.recentTranscripts.map(\.text) == ["Second dictation.", "First dictation."])
    }

    @Test("Starting a new dictation in a different app defers the prior dictation until original focus returns")
    func overlappingStartInDifferentAppDefersPriorAndFlushesOnAppActivation() async {
        let notesApp = InsertionTargetApp(processIdentifier: 100, localizedName: "Notes")
        let slackApp = InsertionTargetApp(processIdentifier: 300, localizedName: "Slack")
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.inserter.setActiveTargetApp(notesApp)
        await fixture.speech.setTranscript("Notes paragraph.")
        await fixture.speech.setPauseNextTranscribe(true)
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })
        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { await fixture.speech.isPausedInTranscribe })

        // Switch to Slack and start Dictation #2 immediately.
        await fixture.inserter.setActiveTargetApp(slackApp)
        await fixture.speech.setTranscript("Slack reply.")
        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })

        // Dictation #1 finishes while Slack is focused -> does not paste into Slack; defers for Notes.
        await fixture.speech.resumePausedTranscribe()
        #expect(await fixture.waitUntil { fixture.coordinator.recentTranscripts.first?.text == "Notes paragraph." })
        #expect(await fixture.inserter.insertedTexts.isEmpty)

        // Finish Dictation #2 in Slack -> pastes into Slack cleanly.
        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250), waitingForAtLeast: 2)
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })
        #expect(await fixture.inserter.insertedTexts == ["Slack reply. "])

        // Activate Notes -> focus activation handler flushes Notes paragraph after 80 ms settle delay.
        await fixture.inserter.setActiveTargetApp(notesApp)
        fixture.coordinator.handleTargetAppActivated(notesApp)
        await fixture.advanceClock(by: .milliseconds(80), waitingForAtLeast: 2)
        #expect(
            await fixture.waitUntil {
                await fixture.inserter.insertedTexts == [
                    "Slack reply. ",
                    "Notes paragraph. ",
                ]
            }
        )
    }

    @Test("Starting a new dictation during stop-tail drains the prior audio without losing it")
    func startingDuringStopTailDrainsPriorAudioInBackground() async {
        let notesApp = InsertionTargetApp(processIdentifier: 100, localizedName: "Notes")
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .never))
        await fixture.inserter.setActiveTargetApp(notesApp)
        await fixture.speech.setTranscript("Rapid first.")
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })
        fixture.coordinator.stopDictation()
        #expect(fixture.coordinator.session.phase == .stopping)

        // Start Dictation #2 immediately before the 250 ms stop-tail elapses.
        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })
        #expect(await fixture.waitUntil { await fixture.inserter.insertedTexts == ["Rapid first. "] })

        await fixture.speech.setTranscript("Rapid second.")
        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })
        #expect(await fixture.inserter.insertedTexts == ["Rapid first. ", "Rapid second. "])
    }

    @Test("Cancelling a new dictation keeps an earlier background finalization alive and delays immediate model unload")
    func cancellingNewDictationDoesNotAbortEarlierBackgroundFinalizationOrUnloadEarly() async {
        let notesApp = InsertionTargetApp(processIdentifier: 100, localizedName: "Notes")
        let fixture = CoordinatorFixture(settings: DictationSettings(modelUnloadDelay: .immediately))
        await fixture.inserter.setActiveTargetApp(notesApp)
        await fixture.speech.setTranscript("Earlier dictation.")
        await fixture.speech.setPauseNextTranscribe(true)
        await fixture.coordinator.bootstrap()

        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })
        fixture.coordinator.stopDictation()
        await fixture.advanceClock(by: .milliseconds(250))
        #expect(await fixture.waitUntil { await fixture.speech.isPausedInTranscribe })

        // Start and immediately cancel Dictation #2 while Dictation #1 is still transcribing.
        fixture.coordinator.startDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .listening })
        fixture.coordinator.cancelDictation()
        #expect(await fixture.waitUntil { fixture.coordinator.session.phase == .idle })
        // Model must not unload while Dictation #1 is still transcribing.
        #expect(await fixture.speech.unloadCount == 0)

        await fixture.speech.resumePausedTranscribe()
        #expect(await fixture.waitUntil { await fixture.inserter.insertedTexts == ["Earlier dictation. "] })
        // Once the last background finalization completes while idle, immediate unload fires cleanly.
        #expect(await fixture.waitUntil { await fixture.speech.unloadCount == 1 })
    }
}
