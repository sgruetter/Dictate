import Foundation
import Observation

public struct DictationCoordinatorDependencies: Sendable {
    public let settingsStore: any SettingsStoring
    public let transcriptStore: any RecentTranscriptStoring
    public let audioCapture: any AudioCapturing
    public let speechEngine: any SpeechTranscribing
    public let textInserter: any TextInserting
    public let shortcutMonitor: any ShortcutListening
    public let soundPlayer: any SoundFeedbackPlaying
    public let permissions: any PermissionChecking
    public let launchAtLogin: any LaunchAtLoginManaging
    public let notifications: any UserNotifying
    public let softwareUpdater: any SoftwareUpdating
    public let clock: any DictationClock

    public init(
        settingsStore: any SettingsStoring,
        transcriptStore: any RecentTranscriptStoring = NoOpRecentTranscriptStore(),
        audioCapture: any AudioCapturing,
        speechEngine: any SpeechTranscribing,
        textInserter: any TextInserting,
        shortcutMonitor: any ShortcutListening,
        soundPlayer: any SoundFeedbackPlaying,
        permissions: any PermissionChecking,
        launchAtLogin: any LaunchAtLoginManaging,
        notifications: any UserNotifying = NoOpUserNotifier(),
        softwareUpdater: any SoftwareUpdating = NoOpSoftwareUpdater(),
        clock: any DictationClock = SystemDictationClock()
    ) {
        self.settingsStore = settingsStore
        self.transcriptStore = transcriptStore
        self.audioCapture = audioCapture
        self.speechEngine = speechEngine
        self.textInserter = textInserter
        self.shortcutMonitor = shortcutMonitor
        self.soundPlayer = soundPlayer
        self.permissions = permissions
        self.launchAtLogin = launchAtLogin
        self.notifications = notifications
        self.softwareUpdater = softwareUpdater
        self.clock = clock
    }
}

public struct DictationTimingConfiguration: Sendable {
    /// Captures briefly after stop so the final spoken syllable reaches the recognizer.
    public let stopTailDuration: Duration
    public let silencePollInterval: Duration
    public let speechActivityThreshold: Float
    public let minimumAudioSamples: Int
    public let noticeDuration: Duration
    /// Automatically wipes failed-transcription audio retained for retry after this duration.
    public let retryRetentionDuration: Duration
    public let continuousPollInterval: Duration
    public let continuousFlushRetryInterval: Duration
    public let deferredInsertionTimeout: Duration
    public let deferredInsertionPollInterval: Duration
    public let focusActivationPasteDelay: Duration
    public let menuPasteDelay: Duration
    public let continuousConfiguration: ContinuousTranscriptionConfiguration

    public init(
        stopTailDuration: Duration = .milliseconds(250),
        silencePollInterval: Duration = .seconds(1),
        speechActivityThreshold: Float = 0.03,
        minimumAudioSamples: Int = 1_600,
        noticeDuration: Duration = .seconds(4),
        retryRetentionDuration: Duration = .seconds(300),
        continuousPollInterval: Duration = .milliseconds(1200),
        continuousFlushRetryInterval: Duration = .seconds(1),
        deferredInsertionTimeout: Duration = .seconds(60),
        deferredInsertionPollInterval: Duration = .milliseconds(500),
        focusActivationPasteDelay: Duration = .milliseconds(80),
        menuPasteDelay: Duration = .milliseconds(120),
        continuousConfiguration: ContinuousTranscriptionConfiguration = .default
    ) {
        self.stopTailDuration = stopTailDuration
        self.silencePollInterval = silencePollInterval
        self.speechActivityThreshold = speechActivityThreshold
        self.minimumAudioSamples = minimumAudioSamples
        self.noticeDuration = noticeDuration
        self.retryRetentionDuration = retryRetentionDuration
        self.continuousPollInterval = continuousPollInterval
        self.continuousFlushRetryInterval = continuousFlushRetryInterval
        self.deferredInsertionTimeout = deferredInsertionTimeout
        self.deferredInsertionPollInterval = deferredInsertionPollInterval
        self.focusActivationPasteDelay = focusActivationPasteDelay
        self.menuPasteDelay = menuPasteDelay
        self.continuousConfiguration = continuousConfiguration
    }

    public static let `default` = DictationTimingConfiguration()
}

public struct RecentTranscript: Identifiable, Codable, Equatable, Sendable {
    public static let maxHistoryCount = TranscriptHistoryLimitOption.maxStoredCount

    public let id: UUID
    public let text: String
    public let createdAt: Date

    public init(id: UUID = UUID(), text: String, createdAt: Date = Date()) {
        self.id = id
        self.text = text
        self.createdAt = createdAt
    }

    public func menuPreview(maxLength: Int = 55) -> String {
        let singleLine =
            text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard singleLine.count > maxLength, maxLength > 1 else {
            return singleLine
        }
        let prefixEnd = singleLine.index(singleLine.startIndex, offsetBy: maxLength - 1)
        return "\(singleLine[..<prefixEnd])…"
    }

    public func menuTooltip(preview: String? = nil, previewMaxLength: Int = 55) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedPreview = preview ?? menuPreview(maxLength: previewMaxLength)
        guard !trimmed.isEmpty, trimmed != resolvedPreview else {
            return nil
        }
        return trimmed
    }
}

public enum SettingsTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case general
    case shortcuts
    case models
    case vocabulary
    case permissions
    case about

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .general:
            return "General"
        case .shortcuts:
            return "Shortcuts"
        case .models:
            return "Models"
        case .vocabulary:
            return "Vocabulary"
        case .permissions:
            return "Permissions"
        case .about:
            return "About"
        }
    }
}

private struct TrackedDownload {
    let token: UUID
    let task: Task<Void, Never>
}

private struct TrackedPreload {
    let modelID: String
    let token: UUID
    let task: Task<Void, Never>
}

private struct ActiveContinuousState {
    var session: ContinuousTranscriptionSession
    var pinnedTargetApp: InsertionTargetApp?
    var pendingInsertionText: String = ""
    var didPasteAnyChunk: Bool = false
    var lastTranscribedEndOffset: Int = 0
}

private struct DeferredTailPaste {
    let id: UUID
    var text: String
    let targetApp: InsertionTargetApp
}

private struct PendingStopDrain {
    let run: UInt64
    let continuous: ActiveContinuousState?
    let model: SpeechModelDescriptor
    let settings: DictationSettings
}

@MainActor
private final class FinalizationJob {
    let run: UInt64
    var samples: [Float]
    let continuous: ActiveContinuousState?
    let pinnedTargetApp: InsertionTargetApp?
    let model: SpeechModelDescriptor
    let settings: DictationSettings

    init(
        run: UInt64,
        samples: [Float],
        continuous: ActiveContinuousState?,
        pinnedTargetApp: InsertionTargetApp?,
        model: SpeechModelDescriptor,
        settings: DictationSettings
    ) {
        self.run = run
        self.samples = samples
        self.continuous = continuous
        self.pinnedTargetApp = pinnedTargetApp
        self.model = model
        self.settings = settings
    }

    deinit {
        if !samples.isEmpty {
            SecureMemory.zero(&samples)
        }
    }
}

@MainActor
@Observable
public final class DictationCoordinator {
    public static let updateProbeCooldown: Duration = .seconds(300)

    public private(set) var settings: DictationSettings
    public private(set) var session: DictationSessionState = .initial
    public private(set) var audioBands: AudioSpectrumBands = .zero
    public private(set) var recentTranscripts: [RecentTranscript] = []
    public private(set) var transientNotice: String?
    public private(set) var modelStatuses: [String: SpeechModelStatus] = [:]
    public private(set) var availableMicrophones: [AudioInputDevice] = []
    public private(set) var availableKeyboards: [KeyboardDevice] = []
    public private(set) var permissions: PermissionSnapshot = .unknown
    public private(set) var updateCapabilities = SoftwareUpdateCapabilities()
    public private(set) var isRecordingShortcut = false
    public private(set) var isLoadingModelForTranscription = false
    public private(set) var isInsertingTranscript = false
    public var selectedSettingsTab: SettingsTab = .general
    public private(set) var settingsPresentationRequestCount: UInt64 = 0

    public var isHUDVisible: Bool {
        (session.phase.isPillVisible && !isInsertingTranscript) || transientNotice != nil
    }

    public var needsInputMonitoringPermission: Bool {
        settings.hasKeyboardSpecificShortcuts && !permissions.inputMonitoringGranted
    }

    public var hasMissingPermissions: Bool {
        permissions.microphone != .granted || !permissions.accessibilityGranted || needsInputMonitoringPermission
    }

    public func requestOpenSettings(tab: SettingsTab? = nil) {
        if let tab {
            selectedSettingsTab = tab
        }
        settingsPresentationRequestCount &+= 1
    }

    public var lastTranscript: String? {
        recentTranscripts.first?.text
    }

    public var primaryShortcutDisplayString: String? {
        settings.primaryShortcutDisplayString(
            connectedKeyboards: availableKeyboards,
            perKeyboardEnabled: permissions.inputMonitoringGranted
        )
    }

    private let dependencies: DictationCoordinatorDependencies
    private let timing: DictationTimingConfiguration
    private var gestureEngine = ShortcutGestureEngine()
    private var audioMeterNormalizer = AudioMeterNormalizer()
    private var retainedSamplesForRetry: [Float]?
    private var retainedContinuousStateForRetry: ActiveContinuousState?
    private var continuousState: ActiveContinuousState?
    private var deferredTailPaste: DeferredTailPaste?
    private var isAttemptingDeferredPaste = false
    private var pendingStopDrain: PendingStopDrain?
    private var lastSpeechTimestamp: Duration = .zero
    private var captureStartTask: Task<Void, Never>?
    private var stopTask: Task<Void, Never>?
    private var cancelTask: Task<Void, Never>?
    private var silenceTask: Task<Void, Never>?
    private var continuousTask: Task<Void, Never>?
    private var pendingFlushTask: Task<Void, Never>?
    private var deferredPasteTask: Task<Void, Never>?
    private var focusActivationFlushTask: Task<Void, Never>?
    private var menuPasteTask: Task<Void, Never>?
    private var activeIncrementalInsertTask: Task<Void, Never>?
    private var activeStopDrain: (run: UInt64, task: Task<Void, Never>)?
    private var backgroundFinalizationTail: Task<Void, Never>?
    private var foregroundFinalizationTask: (run: UInt64, task: Task<Void, Never>)?
    private var allFinalizationTasks: [UUID: Task<Void, Never>] = [:]
    private var unloadTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var retryExpiryTask: Task<Void, Never>?
    private var downloadTasks: [String: TrackedDownload] = [:]
    private var preloadTask: TrackedPreload?
    private var notifyWhenDownloadReady: Set<String> = []
    private var preloadWhenDownloadReady: Set<String> = []
    private var pendingActivatedModelID: String?
    private var hasPromptedAccessibilityThisSession = false
    private var lastUpdateProbeTimestamp: Duration?

    public init(
        dependencies: DictationCoordinatorDependencies,
        timing: DictationTimingConfiguration = .default
    ) {
        self.dependencies = dependencies
        self.timing = timing
        let loadedSettings = dependencies.settingsStore.load()
        self.settings = loadedSettings
        if loadedSettings.transcriptHistoryLimit.isEnabled, loadedSettings.persistRecentTranscripts {
            self.recentTranscripts = Array(
                dependencies.transcriptStore.load().prefix(loadedSettings.transcriptHistoryLimit.maxCount)
            )
        }
        for model in SpeechModelCatalog.all {
            self.modelStatuses[model.id] = .notDownloaded
        }
    }

    public var activeModel: SpeechModelDescriptor {
        SpeechModelCatalog.model(for: settings.selectedModelID) ?? SpeechModelCatalog.defaultModel
    }

    public var activeModelStatus: SpeechModelStatus {
        modelStatuses[activeModel.id] ?? .notDownloaded
    }

    public var isReadyForDictation: Bool {
        guard !hasMissingPermissions else {
            return false
        }
        switch activeModelStatus {
        case .downloaded, .loaded:
            return true
        case .notDownloaded, .downloading, .preparing, .failed:
            return false
        }
    }

    public var canRetryLastFailure: Bool {
        if case .error = session.phase, retainedSamplesForRetry != nil {
            return true
        }
        return false
    }

    public func bootstrap() async {
        await dependencies.softwareUpdater.start { [weak self] capabilities in
            Task { @MainActor [weak self] in
                self?.updateCapabilities = capabilities
            }
        }
        await refreshEnvironment()
        let isLaunchEnabled = await dependencies.launchAtLogin.isEnabled()
        if settings.launchAtLogin != isLaunchEnabled {
            settings.launchAtLogin = isLaunchEnabled
        }
        await dependencies.shortcutMonitor.start(bindings: settings.shortcutBindings) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleShortcutEvent(event)
            }
        }
        probeForUpdatesIfNeeded()
        preloadModelIfDownloaded(activeModel)
    }

    public func shutdown() async {
        // Advance session.run so any in-flight stop-tail or transcription aborts immediately.
        session.apply(.cancel)
        clearRetainedRetrySamples()
        pendingStopDrain = nil
        activeStopDrain?.task.cancel()
        activeStopDrain = nil
        cancelAllFinalizationTasks()
        cancelTimersAndTasks()
        let activeDownloads = Array(downloadTasks.values)
        downloadTasks.removeAll()
        preloadTask?.task.cancel()
        preloadTask = nil
        isLoadingModelForTranscription = false
        isInsertingTranscript = false
        notifyWhenDownloadReady.removeAll()
        preloadWhenDownloadReady.removeAll()
        pendingActivatedModelID = nil
        for entry in activeDownloads {
            entry.task.cancel()
        }
        await dependencies.shortcutMonitor.stop()
        await dependencies.audioCapture.cancelCapture()
        await dependencies.speechEngine.unloadAllModels()
    }

    public func refreshEnvironment() async {
        let previousInputMonitoring = permissions.inputMonitoringGranted
        let nextPermissions = await dependencies.permissions.currentPermissions()
        if permissions != nextPermissions {
            permissions = nextPermissions
        }
        let nextUpdateCapabilities = await dependencies.softwareUpdater.capabilities()
        if updateCapabilities != nextUpdateCapabilities {
            updateCapabilities = nextUpdateCapabilities
        }
        let nextMicrophones = await dependencies.audioCapture.availableInputDevices()
        if availableMicrophones != nextMicrophones {
            availableMicrophones = nextMicrophones
        }
        let nextKeyboards = await dependencies.shortcutMonitor.availableKeyboards()
        if availableKeyboards != nextKeyboards {
            availableKeyboards = nextKeyboards
        }
        if permissions.inputMonitoringGranted != previousInputMonitoring {
            await dependencies.shortcutMonitor.updateBindings(settings.shortcutBindings)
        }
        await refreshModelStatuses()
    }

    public func refreshModelStatuses() async {
        for model in SpeechModelCatalog.all {
            if downloadTasks[model.id] != nil || preloadTask?.modelID == model.id {
                continue
            }
            let nextStatus = await dependencies.speechEngine.status(for: model)
            if modelStatuses[model.id] != nextStatus {
                modelStatuses[model.id] = nextStatus
            }
        }
    }

    public func setShortcutRecording(_ recording: Bool) async {
        isRecordingShortcut = recording
        gestureEngine.reset()
        await dependencies.shortcutMonitor.setSuspended(recording)
    }

    public func handleShortcutEvent(_ event: ShortcutInputEvent) {
        guard !isRecordingShortcut else {
            return
        }
        let action = gestureEngine.handle(
            event,
            mode: settings.shortcutMode,
            isUnderway: session.phase.isUnderway,
            canStart: session.phase.canStart,
            canCancel: session.activeSessionID != nil
        )
        switch action {
        case .none:
            break
        case .start:
            startDictation()
        case .stop:
            stopDictation()
        case .cancel:
            cancelDictation()
        }
    }

    public func toggleDictationManually() {
        if session.phase.isUnderway {
            stopDictation()
        } else if session.phase.canStart {
            startDictation()
        }
    }

    public func startDictation() {
        let handoffDrain = pendingStopDrain
        let priorCaptureStart = captureStartTask
        guard session.apply(.start) else {
            return
        }
        let run = session.run
        pendingStopDrain = nil
        // Promote any in-flight transcription from a prior stopped session to finish in the background.
        foregroundFinalizationTask = nil
        isLoadingModelForTranscription = false
        isInsertingTranscript = false
        clearRetainedRetrySamples()
        continuousState = nil
        transientNotice = nil
        noticeTask?.cancel()
        noticeTask = nil
        unloadTask?.cancel()
        unloadTask = nil
        cancelTask?.cancel()
        cancelTask = nil
        stopTask?.cancel()
        stopTask = nil
        cancelContinuousTasks()
        priorCaptureStart?.cancel()

        // Start draining the handed-off stop-tail independently so cancelling the new session cannot drop prior audio.
        if let drain = handoffDrain {
            startSerializedStopDrain(for: drain)
        }

        captureStartTask = Task { [weak self] in
            await self?.runStartSequence(forRun: run, priorCaptureStart: priorCaptureStart)
        }
    }

    public func stopDictation() {
        guard session.apply(.stop) else {
            return
        }
        let run = session.run
        silenceTask?.cancel()
        silenceTask = nil
        cancelContinuousTasks()

        // If audio capture has not finished starting yet, runStartSequence handles `.stopping`.
        guard captureStartTask == nil else {
            return
        }

        let capturedContinuous = continuousState
        continuousState = nil
        pendingStopDrain = PendingStopDrain(
            run: run,
            continuous: capturedContinuous,
            model: activeModel,
            settings: settings
        )

        stopTask?.cancel()
        stopTask = Task { [weak self] in
            await self?.runStopSequence(forRun: run, waitStopTail: true)
        }
    }

    public func cancelDictation() {
        let cancelledRun = session.run
        guard session.apply(.cancel) else {
            return
        }
        let cancelRun = session.run
        audioMeterNormalizer.reset()
        audioBands = .zero
        isLoadingModelForTranscription = false
        isInsertingTranscript = false
        continuousState = nil
        if pendingStopDrain?.run == cancelledRun {
            pendingStopDrain = nil
        }
        if let drain = activeStopDrain, drain.run == cancelledRun {
            drain.task.cancel()
            activeStopDrain = nil
        }
        if let foreground = foregroundFinalizationTask, foreground.run == cancelledRun {
            foreground.task.cancel()
            foregroundFinalizationTask = nil
        }
        clearRetainedRetrySamples()
        cancelActiveSessionTasks()
        gestureEngine.noteSessionEndedExternally()

        cancelTask = Task { [weak self] in
            guard let self else {
                return
            }
            defer {
                if self.session.run == cancelRun {
                    self.cancelTask = nil
                }
            }
            guard !Task.isCancelled, self.session.run == cancelRun else {
                return
            }
            await self.dependencies.audioCapture.cancelCapture()
            guard !Task.isCancelled, self.session.run == cancelRun else {
                return
            }
            await self.playCueIfEnabled(.cancel)
            guard !Task.isCancelled, self.session.run == cancelRun else {
                return
            }
            if !self.activatePendingDownloadedModelIfNeeded() {
                self.scheduleIdleModelUnload()
            }
        }
    }

    public func dismissError() {
        clearRetainedRetrySamples()
        session.apply(.dismissError)
        activatePendingDownloadedModelIfNeeded()
    }

    public func retryLastFailedTranscription() {
        guard var samples = retainedSamplesForRetry else {
            return
        }
        let retainedContinuous = retainedContinuousStateForRetry
        guard session.apply(.retry) else {
            return
        }
        // Detach retained storage before handing off so the buffer stays uniquely owned for in-place zeroing.
        retainedSamplesForRetry = nil
        retainedContinuousStateForRetry = nil
        let run = session.run
        retryExpiryTask?.cancel()
        retryExpiryTask = nil
        unloadTask?.cancel()
        unloadTask = nil
        stopTask?.cancel()
        stopTask = nil
        var handedOff: [Float] = []
        swap(&handedOff, &samples)
        enqueueFinalizationJob(
            FinalizationJob(
                run: run,
                samples: handedOff,
                continuous: retainedContinuous,
                pinnedTargetApp: retainedContinuous?.pinnedTargetApp,
                model: activeModel,
                settings: settings
            )
        )
    }

    /// Notifies the coordinator when macOS activates a different app so buffered or deferred pastes
    /// flush promptly on return to the original target application.
    public func handleTargetAppActivated(_ app: InsertionTargetApp) {
        let matchesListeningPending =
            session.phase == .listening
            && !(continuousState?.pendingInsertionText.isEmpty ?? true)
            && continuousState?.pinnedTargetApp?.processIdentifier == app.processIdentifier
        let matchesDeferred = deferredTailPaste?.targetApp.processIdentifier == app.processIdentifier

        guard matchesListeningPending || matchesDeferred else {
            return
        }

        focusActivationFlushTask?.cancel()
        let activeRun = session.run
        let settleDelay = timing.focusActivationPasteDelay
        focusActivationFlushTask = Task { [weak self] in
            if settleDelay > .zero {
                do {
                    try await self?.dependencies.clock.sleep(for: settleDelay)
                } catch {
                    return
                }
            }
            guard let self, !Task.isCancelled else {
                return
            }
            // Flush any older deferred tail before newer incremental chunks for the same app.
            if self.deferredTailPaste?.targetApp.processIdentifier == app.processIdentifier {
                await self.attemptDeferredTailPasteNow()
            }
            guard !Task.isCancelled else {
                return
            }
            if self.session.phase == .listening, self.session.run == activeRun {
                await self.flushPendingIncrementalInsertion(forRun: activeRun)
            }
        }
    }

    public func copyLastTranscript() {
        guard let latest = recentTranscripts.first else {
            return
        }
        copyTranscript(latest)
    }

    public func copyTranscript(_ transcript: RecentTranscript) {
        guard !transcript.text.isEmpty else {
            return
        }
        Task { [weak self] in
            await self?.dependencies.textInserter.copyToClipboard(text: transcript.text)
            self?.showTransientNotice("Copied transcript.")
        }
    }

    public func pasteTranscript(_ transcript: RecentTranscript) {
        guard !transcript.text.isEmpty else {
            return
        }
        menuPasteTask?.cancel()
        let textToInsert = DictationTextPipeline.insertionText(transcript.text, settings: settings)
        let delay = timing.menuPasteDelay
        let task = Task { [weak self] in
            guard let self else {
                return
            }
            defer {
                if self.menuPasteTask != nil, Task.isCancelled == false {
                    self.menuPasteTask = nil
                }
            }
            // Wait briefly for the menu bar submenu to finish dismissing so the previously focused app receives Cmd+V.
            if delay > .zero {
                do {
                    try await self.dependencies.clock.sleep(for: delay)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled else {
                return
            }
            if let currentApp = await self.dependencies.textInserter.currentTargetApp(),
                self.deferredTailPaste?.targetApp.processIdentifier == currentApp.processIdentifier
            {
                self.clearDeferredTailPaste()
            }
            guard !Task.isCancelled else {
                return
            }
            let outcome = await self.dependencies.textInserter.insert(
                text: textToInsert,
                requiredTargetApp: nil,
                allowClipboardFallback: true
            )
            switch outcome {
            case .pasted, .skippedEmpty, .targetAppNotFocused:
                break
            case .copiedToClipboardFallback, .accessibilityUnavailable:
                self.showTransientNotice("Copied to clipboard. Grant Accessibility to auto-paste.")
            case .blockedBySecureInput:
                self.showTransientNotice("Secure input is active. Paste skipped.")
            }
        }
        menuPasteTask = task
    }

    public func clearRecentTranscripts() {
        recentTranscripts.removeAll()
        clearPersistedTranscriptsWithNotice()
    }

    public func requestMicrophonePermission() async {
        _ = await dependencies.permissions.requestMicrophonePermission()
        permissions = await dependencies.permissions.currentPermissions()
    }

    public func requestAccessibilityPermission() async {
        _ = await dependencies.permissions.requestAccessibilityPermission()
        permissions = await dependencies.permissions.currentPermissions()
    }

    public func requestInputMonitoringPermission() async {
        _ = await dependencies.permissions.requestInputMonitoringPermission()
        permissions = await dependencies.permissions.currentPermissions()
        if permissions.inputMonitoringGranted {
            await dependencies.shortcutMonitor.updateBindings(settings.shortcutBindings)
        }
    }

    public func openMicrophoneSettings() async {
        await dependencies.permissions.openMicrophoneSettings()
    }

    public func openAccessibilitySettings() async {
        await dependencies.permissions.openAccessibilitySettings()
    }

    public func openInputMonitoringSettings() async {
        await dependencies.permissions.openInputMonitoringSettings()
    }

    public func checkForUpdates() {
        Task { [weak self] in
            guard let self else {
                return
            }
            await self.dependencies.softwareUpdater.checkForUpdates()
            self.updateCapabilities = await self.dependencies.softwareUpdater.capabilities()
        }
    }

    public func probeForUpdatesIfNeeded() {
        guard updateCapabilities.isConfigured, updateCapabilities.automaticallyUpdates else {
            return
        }
        let now = dependencies.clock.now()
        if let lastProbe = lastUpdateProbeTimestamp, (now - lastProbe) < Self.updateProbeCooldown {
            return
        }
        lastUpdateProbeTimestamp = now
        Task { [weak self] in
            guard let self else {
                return
            }
            await self.dependencies.softwareUpdater.probeForUpdatesInBackground()
        }
    }

    public func setAutomaticallyUpdates(_ enabled: Bool) {
        Task { [weak self] in
            guard let self else {
                return
            }
            await self.dependencies.softwareUpdater.setAutomaticallyUpdates(enabled)
            self.updateCapabilities = await self.dependencies.softwareUpdater.capabilities()
            if enabled {
                self.probeForUpdatesIfNeeded()
            }
        }
    }

    public func updateSettings(_ mutate: (inout DictationSettings) -> Void) {
        let previous = settings
        var updated = settings
        mutate(&updated)
        updated.languageCode = DictationSettings.sanitizeLanguageCode(updated.languageCode)
        updated.shortcutBindings = DictationSettings.sanitizeShortcutBindings(updated.shortcutBindings)
        updated.vocabulary = DictationSettings.sanitizeVocabulary(updated.vocabulary)
        settings = updated
        persistSettings()

        if updated.shortcutBindings != previous.shortcutBindings {
            gestureEngine.reset()
            Task { [weak self] in
                await self?.dependencies.shortcutMonitor.updateBindings(updated.shortcutBindings)
            }
        }
        if updated.shortcutMode != previous.shortcutMode {
            gestureEngine.reset()
        }
        if updated.launchAtLogin != previous.launchAtLogin {
            let desired = updated.launchAtLogin
            Task { [weak self] in
                guard let self else {
                    return
                }
                do {
                    try await self.dependencies.launchAtLogin.setEnabled(desired)
                } catch {
                    self.settings.launchAtLogin = await self.dependencies.launchAtLogin.isEnabled()
                    self.persistSettings()
                    self.showTransientNotice("Could not update Launch at Login.")
                }
            }
        }
        if updated.modelUnloadDelay != previous.modelUnloadDelay, session.phase == .idle {
            scheduleIdleModelUnload()
        }
        let limitChanged = updated.transcriptHistoryLimit != previous.transcriptHistoryLimit
        let persistChanged = updated.persistRecentTranscripts != previous.persistRecentTranscripts
        if limitChanged || persistChanged {
            if !updated.transcriptHistoryLimit.isEnabled {
                recentTranscripts.removeAll()
                clearPersistedTranscriptsWithNotice()
            } else {
                let limit = updated.transcriptHistoryLimit.maxCount
                let trimmed = recentTranscripts.count > limit
                if trimmed {
                    recentTranscripts.removeSubrange(limit...)
                }
                if !updated.persistRecentTranscripts {
                    if persistChanged {
                        clearPersistedTranscriptsWithNotice()
                    }
                } else if persistChanged || trimmed {
                    if !recentTranscripts.isEmpty {
                        savePersistedTranscriptsWithNotice()
                    }
                }
            }
        }
    }

    public func selectModel(_ model: SpeechModelDescriptor) {
        pendingActivatedModelID = nil
        updateSettings { $0.selectedModelID = model.id }
        preloadModelIfDownloaded(model)
    }

    public func preloadModelIfDownloaded(_ model: SpeechModelDescriptor) {
        guard settings.modelUnloadDelay != .immediately,
            session.phase == .idle,
            downloadTasks[model.id] == nil
        else {
            return
        }
        if preloadTask?.modelID == model.id {
            return
        }
        cancelPreloadTask()
        let token = UUID()
        let modelID = model.id
        let task = Task { [weak self] in
            guard let self else {
                return
            }
            defer {
                if self.preloadTask?.token == token {
                    self.preloadTask = nil
                }
            }
            let currentStatus = await self.dependencies.speechEngine.status(for: model)
            guard !Task.isCancelled, self.preloadTask?.token == token, currentStatus == .downloaded else {
                if !Task.isCancelled, self.preloadTask?.token == token {
                    self.modelStatuses[modelID] = currentStatus
                }
                return
            }
            self.modelStatuses[modelID] = .preparing
            do {
                try await self.dependencies.speechEngine.loadModel(model)
                guard !Task.isCancelled, self.preloadTask?.token == token else {
                    return
                }
                await self.refreshModelStatuses(
                    activeDownloadToken: nil, activePreloadToken: (modelID, token)
                )
                if self.session.phase == .idle {
                    self.scheduleIdleModelUnload()
                }
            } catch is CancellationError {
                if self.preloadTask?.token == token {
                    self.modelStatuses[modelID] = await self.dependencies.speechEngine.status(for: model)
                }
            } catch {
                if self.preloadTask?.token == token {
                    self.modelStatuses[modelID] = await self.dependencies.speechEngine.status(for: model)
                }
            }
        }
        preloadTask = TrackedPreload(modelID: modelID, token: token, task: task)
    }

    public func downloadModel(
        _ model: SpeechModelDescriptor,
        notifyWhenReady: Bool = false,
        preloadWhenReady: Bool = true
    ) {
        let modelID = model.id
        if notifyWhenReady {
            notifyWhenDownloadReady.insert(modelID)
        }
        if preloadWhenReady {
            preloadWhenDownloadReady.insert(modelID)
        }
        guard downloadTasks[modelID] == nil else {
            return
        }
        if preloadTask?.modelID == modelID {
            cancelPreloadTask()
        }
        let downloadToken = UUID()
        modelStatuses[modelID] = .downloading(progress: 0)

        let task = Task { [weak self] in
            guard let self else {
                return
            }
            defer {
                if self.downloadTasks[modelID]?.token == downloadToken {
                    self.downloadTasks[modelID] = nil
                    self.notifyWhenDownloadReady.remove(modelID)
                    self.preloadWhenDownloadReady.remove(modelID)
                }
            }
            do {
                try await self.dependencies.speechEngine.downloadModel(model) { [weak self] progress in
                    Task { @MainActor [weak self] in
                        guard let self, self.downloadTasks[modelID]?.token == downloadToken else {
                            return
                        }
                        self.modelStatuses[modelID] = .downloading(progress: min(max(progress, 0), 1))
                    }
                }
                try Task.checkCancellation()
                guard self.downloadTasks[modelID]?.token == downloadToken else {
                    return
                }

                if self.session.phase == .idle {
                    self.pendingActivatedModelID = nil
                    if self.settings.selectedModelID != modelID {
                        self.settings.selectedModelID = modelID
                        self.persistSettings()
                    }
                    self.cancelPreloadTask()
                } else {
                    self.pendingActivatedModelID = modelID
                }

                let shouldPreload =
                    self.preloadWhenDownloadReady.contains(modelID)
                    && self.settings.selectedModelID == modelID
                    && self.settings.modelUnloadDelay != .immediately
                    && self.session.phase == .idle
                if shouldPreload {
                    self.modelStatuses[modelID] = .preparing
                    try await self.dependencies.speechEngine.loadModel(model)
                    try Task.checkCancellation()
                    guard self.downloadTasks[modelID]?.token == downloadToken else {
                        return
                    }
                }

                await self.refreshModelStatuses(
                    activeDownloadToken: (modelID, downloadToken),
                    activePreloadToken: nil
                )
                if case .error = self.session.phase, self.settings.selectedModelID == modelID {
                    self.clearRetainedRetrySamples()
                    self.session.apply(.dismissError)
                }
                if self.notifyWhenDownloadReady.contains(modelID) {
                    let latestPermissions = await self.dependencies.permissions.currentPermissions()
                    if self.permissions != latestPermissions {
                        self.permissions = latestPermissions
                    }
                    let latestKeyboards = await self.dependencies.shortcutMonitor.availableKeyboards()
                    if self.availableKeyboards != latestKeyboards {
                        self.availableKeyboards = latestKeyboards
                    }
                    let readyNotice: String
                    let readyBody: String
                    if let shortcutLabel = self.primaryShortcutDisplayString {
                        readyNotice = "\(model.displayName) is ready. Press \(shortcutLabel) to dictate."
                        readyBody = "Press \(shortcutLabel) to start dictating."
                    } else {
                        readyNotice = "\(model.displayName) is ready."
                        readyBody = "Start dictation from the menu bar or configure a shortcut in Settings."
                    }
                    if self.session.phase == .idle {
                        self.showTransientNotice(readyNotice)
                    }
                    await self.dependencies.notifications.notify(
                        UserNotificationMessage(
                            identifier: "dictate.model.setup",
                            title: "\(model.displayName) Ready",
                            body: readyBody
                        )
                    )
                }
                if shouldPreload, self.session.phase == .idle {
                    self.scheduleIdleModelUnload()
                }
            } catch is CancellationError {
                if self.downloadTasks[modelID]?.token == downloadToken {
                    self.modelStatuses[modelID] = await self.dependencies.speechEngine.status(for: model)
                }
            } catch {
                guard self.downloadTasks[modelID]?.token == downloadToken else {
                    return
                }
                self.modelStatuses[modelID] = .failed(error.localizedDescription)
                if self.notifyWhenDownloadReady.contains(modelID) {
                    self.showTransientNotice("Could not download \(model.displayName).")
                    await self.dependencies.notifications.notify(
                        UserNotificationMessage(
                            identifier: "dictate.model.setup",
                            title: "\(model.displayName) Download Failed",
                            body: error.localizedDescription
                        )
                    )
                }
            }
        }
        downloadTasks[modelID] = TrackedDownload(token: downloadToken, task: task)
    }

    public func cancelModelDownload(_ model: SpeechModelDescriptor) {
        guard let tracked = downloadTasks[model.id] else {
            return
        }
        tracked.task.cancel()
        notifyWhenDownloadReady.remove(model.id)
        preloadWhenDownloadReady.remove(model.id)
    }

    public func deleteModel(_ model: SpeechModelDescriptor) {
        if pendingActivatedModelID == model.id {
            pendingActivatedModelID = nil
        }
        let pendingDownload = downloadTasks[model.id]?.task
        cancelModelDownload(model)
        let pendingPreload = preloadTask?.modelID == model.id ? preloadTask?.task : nil
        if preloadTask?.modelID == model.id {
            cancelPreloadTask()
        }
        Task { [weak self] in
            if let pendingDownload {
                await pendingDownload.value
            }
            if let pendingPreload {
                await pendingPreload.value
            }
            guard let self else {
                return
            }
            do {
                try await self.dependencies.speechEngine.deleteModel(model)
                await self.refreshModelStatuses()
            } catch {
                self.modelStatuses[model.id] = .failed(error.localizedDescription)
            }
        }
    }

    private func cancelPreloadTask() {
        guard let previous = preloadTask else {
            return
        }
        preloadTask = nil
        previous.task.cancel()
        let previousModelID = previous.modelID
        if modelStatuses[previousModelID] == .preparing,
            let model = SpeechModelCatalog.model(for: previousModelID)
        {
            Task { [weak self] in
                guard let self else {
                    return
                }
                let updated = await self.dependencies.speechEngine.status(for: model)
                guard self.preloadTask?.modelID != previousModelID,
                    self.downloadTasks[previousModelID] == nil
                else {
                    return
                }
                self.modelStatuses[previousModelID] = updated
            }
        }
    }

    private func refreshModelStatuses(
        activeDownloadToken: (String, UUID)?,
        activePreloadToken: (String, UUID)?
    ) async {
        for model in SpeechModelCatalog.all {
            if let tracked = downloadTasks[model.id] {
                if let activeDownloadToken, activeDownloadToken.0 == model.id, activeDownloadToken.1 == tracked.token {
                    modelStatuses[model.id] = await dependencies.speechEngine.status(for: model)
                }
                continue
            }
            if let preload = preloadTask, preload.modelID == model.id {
                if let activePreloadToken, activePreloadToken.0 == model.id, activePreloadToken.1 == preload.token {
                    modelStatuses[model.id] = await dependencies.speechEngine.status(for: model)
                }
                continue
            }
            modelStatuses[model.id] = await dependencies.speechEngine.status(for: model)
        }
    }

    private func runStartSequence(forRun run: UInt64, priorCaptureStart: Task<Void, Never>?) async {
        defer {
            if session.run == run {
                captureStartTask = nil
            }
        }

        // Wait for any cancelled prior start sequence and any in-flight audio drain before opening capture.
        if let priorCaptureStart {
            await priorCaptureStart.value
            guard !Task.isCancelled, session.run == run else {
                return
            }
        }
        if let inFlightDrain = activeStopDrain?.task {
            await inFlightDrain.value
            guard !Task.isCancelled, session.run == run else {
                return
            }
        }

        let model = activeModel
        let modelStatus = await dependencies.speechEngine.status(for: model)
        guard !Task.isCancelled, session.run == run else {
            return
        }
        if downloadTasks[model.id] == nil, preloadTask?.modelID != model.id {
            modelStatuses[model.id] = modelStatus
        }

        guard modelStatus.isReadyLocally else {
            await handleMissingModelOnStart(currentModel: model, forRun: run)
            return
        }

        let microphoneGranted = await ensurePermissionsForDictationStart(openSettingsIfMicrophoneDenied: true)
        guard !Task.isCancelled, session.run == run else {
            return
        }
        guard microphoneGranted else {
            failSession("Microphone permission is required to dictate.", forRun: run)
            return
        }

        // If the user already released the shortcut while permissions were resolving, finish cleanly without opening mic.
        if session.phase == .stopping {
            session.apply(.finish)
            if !activatePendingDownloadedModelIfNeeded() {
                scheduleIdleModelUnload()
            }
            return
        }

        await playCueIfEnabled(.start)
        guard !Task.isCancelled, session.run == run else {
            return
        }

        let pinnedTargetApp = await dependencies.textInserter.currentTargetApp()
        guard !Task.isCancelled, session.run == run else {
            return
        }

        // If an earlier session's deferred tail is waiting for this same app, flush it first so order stays intact.
        if let deferred = deferredTailPaste,
            deferred.targetApp.processIdentifier == pinnedTargetApp?.processIdentifier
        {
            await attemptDeferredTailPasteNow()
            guard !Task.isCancelled, session.run == run else {
                return
            }
        }

        continuousState = ActiveContinuousState(
            session: ContinuousTranscriptionSession(configuration: timing.continuousConfiguration),
            pinnedTargetApp: pinnedTargetApp
        )

        lastSpeechTimestamp = dependencies.clock.now()
        do {
            try await dependencies.audioCapture.startCapture(
                deviceUID: settings.selectedMicrophoneUID
            ) { [weak self] sample in
                Task { @MainActor [weak self] in
                    self?.handleAudioMeterSample(sample, forRun: run)
                }
            }
        } catch {
            if session.run == run {
                continuousState = nil
            }
            failSession("Could not start microphone capture: \(error.localizedDescription)", forRun: run)
            return
        }

        guard !Task.isCancelled, session.run == run else {
            if session.run == run {
                continuousState = nil
            }
            await dependencies.audioCapture.cancelCapture()
            return
        }

        if session.phase == .stopping {
            captureStartTask = nil
            let capturedContinuous = continuousState
            continuousState = nil
            pendingStopDrain = PendingStopDrain(
                run: run,
                continuous: capturedContinuous,
                model: activeModel,
                settings: settings
            )
            stopTask?.cancel()
            stopTask = Task { [weak self] in
                await self?.runStopSequence(forRun: run, waitStopTail: true)
            }
            return
        }

        session.apply(.captureReady)
        startSilenceWatchdog(forRun: run)
        startContinuousTranscriptionLoop(forRun: run)
    }

    private func runStopSequence(forRun run: UInt64, waitStopTail: Bool) async {
        defer {
            if session.run == run {
                stopTask = nil
            }
        }

        cancelContinuousTasks()

        if waitStopTail, timing.stopTailDuration > .zero {
            do {
                try await dependencies.clock.sleep(for: timing.stopTailDuration)
            } catch {
                return
            }
        }
        guard !Task.isCancelled, session.run == run else {
            return
        }

        let drain =
            pendingStopDrain
            ?? PendingStopDrain(
                run: run,
                continuous: continuousState,
                model: activeModel,
                settings: settings
            )
        if pendingStopDrain?.run == run {
            pendingStopDrain = nil
        }
        continuousState = nil

        let drainTask = startSerializedStopDrain(for: drain)
        await drainTask.value
    }

    @discardableResult
    private func startSerializedStopDrain(for drain: PendingStopDrain) -> Task<Void, Never> {
        let previous = activeStopDrain?.task
        let task = Task<Void, Never> { @MainActor [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled else {
                return
            }
            await self.drainAndEnqueueFinalization(for: drain)
        }
        activeStopDrain = (drain.run, task)
        Task { @MainActor [weak self] in
            await task.value
            if let self, self.activeStopDrain?.task == task {
                self.activeStopDrain = nil
            }
        }
        return task
    }

    private func drainAndEnqueueFinalization(for drain: PendingStopDrain) async {
        var samples = await dependencies.audioCapture.stopCapture()
        if session.run == drain.run {
            audioMeterNormalizer.reset()
            audioBands = .zero
        }
        guard !Task.isCancelled else {
            SecureMemory.zero(&samples)
            return
        }

        // Wait for any already-started mid-session paste so its clipboard restore completes first.
        if let inFlightInsert = activeIncrementalInsertTask {
            await inFlightInsert.value
        }
        guard !Task.isCancelled else {
            SecureMemory.zero(&samples)
            return
        }

        if session.run == drain.run {
            await playCueIfEnabled(.stop)
            guard !Task.isCancelled else {
                SecureMemory.zero(&samples)
                return
            }
        }

        enqueueFinalizationJobIfNeeded(samples: &samples, drain: drain)
    }

    private func enqueueFinalizationJobIfNeeded(samples: inout [Float], drain: PendingStopDrain) {
        let hasCommittedChunks = drain.continuous?.session.didCommitAnyChunk == true
        let hasSpeech =
            samples.count >= timing.minimumAudioSamples
            && SpeechAudioGate.containsSpeech(samples)

        guard hasCommittedChunks || hasSpeech else {
            SecureMemory.zero(&samples)
            if session.run == drain.run {
                session.apply(.finish)
                if !activatePendingDownloadedModelIfNeeded() {
                    scheduleIdleModelUnload()
                }
            }
            return
        }

        var ownedSamples: [Float] = []
        swap(&ownedSamples, &samples)
        enqueueFinalizationJob(
            FinalizationJob(
                run: drain.run,
                samples: ownedSamples,
                continuous: drain.continuous,
                pinnedTargetApp: drain.continuous?.pinnedTargetApp,
                model: drain.model,
                settings: drain.settings
            )
        )
    }

    private func enqueueFinalizationJob(_ job: FinalizationJob) {
        let previous = backgroundFinalizationTail
        let jobID = UUID()
        var createdTask: Task<Void, Never>?
        let task = Task<Void, Never> { @MainActor [weak self] in
            await previous?.value
            guard let self else {
                SecureMemory.zero(&job.samples)
                return
            }
            defer {
                self.allFinalizationTasks[jobID] = nil
                if self.foregroundFinalizationTask?.run == job.run {
                    self.foregroundFinalizationTask = nil
                }
                if let createdTask, self.backgroundFinalizationTail == createdTask {
                    self.backgroundFinalizationTail = nil
                }
                if self.allFinalizationTasks.isEmpty, self.session.phase == .idle {
                    if !self.activatePendingDownloadedModelIfNeeded() {
                        self.scheduleIdleModelUnload()
                    }
                }
            }
            guard !Task.isCancelled else {
                SecureMemory.zero(&job.samples)
                return
            }
            await self.executeFinalizationJob(job)
        }
        createdTask = task
        allFinalizationTasks[jobID] = task
        backgroundFinalizationTail = task
        if session.run == job.run {
            foregroundFinalizationTask = (job.run, task)
        }
    }

    private func startContinuousTranscriptionLoop(forRun run: UInt64) {
        continuousTask?.cancel()
        let pollInterval = timing.continuousPollInterval
        guard pollInterval > .zero else {
            return
        }
        continuousTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.session.run == run, self.session.phase == .listening else {
                    return
                }
                do {
                    try await self.dependencies.clock.sleep(for: pollInterval)
                } catch {
                    return
                }
                guard !Task.isCancelled, self.session.run == run, self.session.phase == .listening else {
                    return
                }
                await self.runContinuousTranscriptionStep(forRun: run)
            }
        }
    }

    private func runContinuousTranscriptionStep(forRun run: UInt64) async {
        guard !Task.isCancelled, session.run == run, session.phase == .listening else {
            return
        }

        if let state = continuousState, !state.pendingInsertionText.isEmpty {
            await flushPendingIncrementalInsertion(forRun: run)
            guard !Task.isCancelled, session.run == run, session.phase == .listening else {
                return
            }
        }

        let requiredBufferedSamples =
            (continuousState?.lastTranscribedEndOffset ?? 0) > 0
            ? timing.continuousConfiguration.ongoingMinimumSampleCount
            : timing.continuousConfiguration.activationSampleCount

        let bufferedCount = await dependencies.audioCapture.bufferedSampleCount()
        guard !Task.isCancelled, session.run == run, session.phase == .listening else {
            return
        }
        guard bufferedCount >= requiredBufferedSamples else {
            return
        }

        var snapshot = await dependencies.audioCapture.snapshotSamples()
        let snapshotBaseOffset = snapshot.baseSampleOffset
        let snapshotSampleCount = snapshot.samples.count
        let snapshotEndOffset = snapshotBaseOffset + snapshotSampleCount

        guard !Task.isCancelled, session.run == run, session.phase == .listening else {
            SecureMemory.zero(&snapshot.samples)
            return
        }

        guard let existingState = continuousState else {
            SecureMemory.zero(&snapshot.samples)
            return
        }

        let newSamples = snapshotEndOffset - existingState.lastTranscribedEndOffset
        guard snapshotSampleCount >= requiredBufferedSamples,
            existingState.lastTranscribedEndOffset == 0
                || newSamples >= timing.continuousConfiguration.minimumStepSampleCount
        else {
            SecureMemory.zero(&snapshot.samples)
            return
        }

        guard SpeechAudioGate.containsSpeech(snapshot.samples) else {
            continuousState?.lastTranscribedEndOffset = snapshotEndOffset
            SecureMemory.zero(&snapshot.samples)
            return
        }

        let model = activeModel
        let languageHint = DictationLanguage.engineHint(for: model, selectedCode: settings.languageCode)
        let contextPrompt = existingState.session.contextPrompt

        do {
            if await dependencies.speechEngine.status(for: model) != .loaded {
                try await dependencies.speechEngine.loadModel(model)
                guard !Task.isCancelled, session.run == run, session.phase == .listening else {
                    SecureMemory.zero(&snapshot.samples)
                    return
                }
                await refreshModelStatuses()
                guard !Task.isCancelled, session.run == run, session.phase == .listening else {
                    SecureMemory.zero(&snapshot.samples)
                    return
                }
            }

            let output = try await dependencies.speechEngine.transcribeDetailed(
                samples: snapshot.samples,
                model: model,
                languageCode: languageHint,
                vocabulary: settings.vocabulary,
                contextPrompt: contextPrompt
            )
            SecureMemory.zero(&snapshot.samples)

            guard !Task.isCancelled, session.run == run, session.phase == .listening else {
                return
            }

            continuousState?.lastTranscribedEndOffset = max(existingState.lastTranscribedEndOffset, snapshotEndOffset)

            guard
                let decision = continuousState?.session.processIncrementalPass(
                    output: output,
                    snapshotBaseOffset: snapshotBaseOffset,
                    snapshotSampleCount: snapshotSampleCount,
                    model: model,
                    settings: settings
                )
            else {
                return
            }

            // Enqueue the committed text synchronously before awaiting audio trim so stopping during the
            // trim suspension never loses text that has already been committed and trimmed from audio.
            if !decision.insertionText.isEmpty {
                continuousState?.pendingInsertionText += decision.insertionText
            }

            await dependencies.audioCapture.trimCapturedSamples(
                throughAbsoluteOffset: decision.trimThroughAbsoluteOffset
            )
            guard !Task.isCancelled, session.run == run, session.phase == .listening else {
                return
            }

            if let pending = continuousState?.pendingInsertionText, !pending.isEmpty {
                await flushPendingIncrementalInsertion(forRun: run)
                if let remaining = continuousState?.pendingInsertionText,
                    !remaining.isEmpty,
                    session.run == run,
                    session.phase == .listening
                {
                    startPendingFlushLoop(forRun: run)
                }
            }
        } catch is CancellationError {
            SecureMemory.zero(&snapshot.samples)
            return
        } catch {
            // Keep listening on a transient background pass error; the next pass or final stop retries cleanly.
            SecureMemory.zero(&snapshot.samples)
            return
        }
    }

    private func startPendingFlushLoop(forRun run: UInt64) {
        guard pendingFlushTask == nil else {
            return
        }
        let interval = timing.continuousFlushRetryInterval
        guard interval > .zero else {
            return
        }
        pendingFlushTask = Task { [weak self] in
            defer {
                if let self, self.session.run == run {
                    self.pendingFlushTask = nil
                }
            }
            while !Task.isCancelled {
                do {
                    try await self?.dependencies.clock.sleep(for: interval)
                } catch {
                    return
                }
                guard let self, !Task.isCancelled, self.session.run == run, self.session.phase == .listening else {
                    return
                }
                guard let pending = self.continuousState?.pendingInsertionText, !pending.isEmpty else {
                    return
                }
                await self.flushPendingIncrementalInsertion(forRun: run)
                if self.continuousState?.pendingInsertionText.isEmpty ?? true {
                    return
                }
            }
        }
    }

    private func flushPendingIncrementalInsertion(forRun run: UInt64) async {
        // Ensure any earlier finished dictation completes its paste before this session inserts text.
        if let priorFinalization = backgroundFinalizationTail {
            await priorFinalization.value
        }
        while let inFlight = activeIncrementalInsertTask {
            await inFlight.value
        }
        guard !Task.isCancelled, session.run == run, session.phase == .listening,
            let state = continuousState,
            !state.pendingInsertionText.isEmpty
        else {
            return
        }

        // If dictation started while Dictate itself was frontmost (e.g. menu bar), pin lazily to the first target app.
        let pinnedApp: InsertionTargetApp
        if let existingPinned = state.pinnedTargetApp {
            pinnedApp = existingPinned
        } else if let resolved = await dependencies.textInserter.currentTargetApp() {
            guard !Task.isCancelled, session.run == run, session.phase == .listening else {
                return
            }
            continuousState?.pinnedTargetApp = resolved
            pinnedApp = resolved
        } else {
            return
        }

        guard let latestPending = continuousState?.pendingInsertionText, !latestPending.isEmpty else {
            return
        }
        // Flush any earlier deferred paste targeting this same app first so chronological order stays intact.
        if deferredTailPaste?.targetApp.processIdentifier == pinnedApp.processIdentifier {
            await attemptDeferredTailPasteNow()
            guard !Task.isCancelled, session.run == run, session.phase == .listening else {
                return
            }
        }
        guard let refreshedPending = continuousState?.pendingInsertionText, !refreshedPending.isEmpty else {
            return
        }
        let textToFlush = refreshedPending
        let insertTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, self.session.run == run, self.session.phase == .listening else {
                return
            }
            let outcome = await self.dependencies.textInserter.insert(
                text: textToFlush,
                requiredTargetApp: pinnedApp,
                allowClipboardFallback: false
            )
            guard self.session.run == run else {
                return
            }
            if outcome == .pasted {
                if var updated = self.continuousState {
                    if updated.pendingInsertionText.hasPrefix(textToFlush) {
                        updated.pendingInsertionText.removeFirst(textToFlush.count)
                    } else {
                        updated.pendingInsertionText = ""
                    }
                    updated.didPasteAnyChunk = true
                    self.continuousState = updated
                }
                if self.continuousState?.pendingInsertionText.isEmpty ?? true {
                    self.pendingFlushTask?.cancel()
                    self.pendingFlushTask = nil
                }
            }
        }
        activeIncrementalInsertTask = insertTask
        await insertTask.value
        if activeIncrementalInsertTask == insertTask {
            activeIncrementalInsertTask = nil
        }
    }

    private func executeFinalizationJob(_ job: FinalizationJob) async {
        var workingSamples: [Float] = []
        swap(&workingSamples, &job.samples)
        var workingContinuous = job.continuous
        let model = job.model
        let jobSettings = job.settings
        let languageHint = DictationLanguage.engineHint(for: model, selectedCode: jobSettings.languageCode)

        defer {
            if session.run == job.run {
                isLoadingModelForTranscription = false
                isInsertingTranscript = false
            }
        }

        do {
            let fullHistoryText: String
            let textToInsert: String

            if var activeContinuous = workingContinuous, activeContinuous.session.didCommitAnyChunk {
                let finalOutput: TranscriptionOutput
                let remainingSampleCount: Int
                if workingSamples.count >= timing.minimumAudioSamples,
                    SpeechAudioGate.containsSpeech(workingSamples)
                {
                    try await ensureModelLoadedForFinalization(model, jobRun: job.run)
                    guard !Task.isCancelled else {
                        SecureMemory.zero(&workingSamples)
                        return
                    }
                    finalOutput = try await dependencies.speechEngine.transcribeDetailed(
                        samples: workingSamples,
                        model: model,
                        languageCode: languageHint,
                        vocabulary: jobSettings.vocabulary,
                        contextPrompt: activeContinuous.session.contextPrompt
                    )
                    remainingSampleCount = workingSamples.count
                    guard !Task.isCancelled else {
                        SecureMemory.zero(&workingSamples)
                        return
                    }
                } else {
                    finalOutput = TranscriptionOutput(text: "")
                    remainingSampleCount = 0
                }

                let finalResult = activeContinuous.session.finalize(
                    output: finalOutput,
                    remainingSampleCount: remainingSampleCount,
                    model: model,
                    settings: jobSettings
                )
                workingContinuous = activeContinuous
                fullHistoryText = finalResult.fullTranscript
                textToInsert = activeContinuous.pendingInsertionText + finalResult.insertionText
            } else {
                try await ensureModelLoadedForFinalization(model, jobRun: job.run)
                guard !Task.isCancelled else {
                    SecureMemory.zero(&workingSamples)
                    return
                }
                let rawTranscript = try await dependencies.speechEngine.transcribe(
                    samples: workingSamples,
                    model: model,
                    languageCode: languageHint,
                    vocabulary: jobSettings.vocabulary
                )
                guard !Task.isCancelled else {
                    SecureMemory.zero(&workingSamples)
                    return
                }
                let processed = DictationTextPipeline.process(rawTranscript, model: model, settings: jobSettings)
                fullHistoryText = processed.trimmingCharacters(in: .whitespacesAndNewlines)
                textToInsert = DictationTextPipeline.insertionText(processed, settings: jobSettings)
            }

            if session.run == job.run {
                clearRetainedRetrySamples()
            }
            SecureMemory.zero(&workingSamples)

            if !fullHistoryText.isEmpty {
                recordTranscript(fullHistoryText)
            }

            if !textToInsert.isEmpty {
                let isForeground = session.run == job.run
                if isForeground {
                    // Begin dismissing the floating pill before pasting so the fade-out hands off into inserted text.
                    isInsertingTranscript = true
                    await Task.yield()
                    guard !Task.isCancelled else {
                        return
                    }
                }

                let stillForeground = session.run == job.run
                let didPasteEarlier = workingContinuous?.didPasteAnyChunk == true
                // Require the original app when earlier chunks were pasted there or when a newer session already started.
                let requiredTarget = (didPasteEarlier || !stillForeground) ? job.pinnedTargetApp : nil
                if let targetApp = requiredTarget ?? job.pinnedTargetApp,
                    deferredTailPaste?.targetApp.processIdentifier == targetApp.processIdentifier
                {
                    await attemptDeferredTailPasteNow()
                    guard !Task.isCancelled else {
                        return
                    }
                }
                let outcome = await dependencies.textInserter.insert(
                    text: textToInsert,
                    requiredTargetApp: requiredTarget,
                    allowClipboardFallback: stillForeground
                )
                if session.run == job.run {
                    isInsertingTranscript = false
                }
                guard !Task.isCancelled else {
                    return
                }

                switch outcome {
                case .pasted, .skippedEmpty:
                    break
                case .copiedToClipboardFallback, .accessibilityUnavailable:
                    if session.run == job.run {
                        showTransientNotice("Copied to clipboard. Grant Accessibility to auto-paste.")
                    }
                case .blockedBySecureInput:
                    if session.run == job.run {
                        showTransientNotice("Secure input is active. Paste skipped.")
                    }
                case .targetAppNotFocused:
                    if !textToInsert.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        let pinnedApp = job.pinnedTargetApp
                    {
                        scheduleDeferredTailPaste(text: textToInsert, targetApp: pinnedApp)
                    }
                }
            }

            guard !Task.isCancelled, session.run == job.run else {
                return
            }
            session.apply(.finish)
            if !activatePendingDownloadedModelIfNeeded() {
                scheduleIdleModelUnload()
            }
        } catch is CancellationError {
            SecureMemory.zero(&workingSamples)
            return
        } catch {
            guard !Task.isCancelled else {
                SecureMemory.zero(&workingSamples)
                return
            }
            if session.run == job.run {
                retainSamplesForRetry(workingSamples, continuousState: workingContinuous)
                failSession(error.localizedDescription, forRun: job.run)
            } else {
                SecureMemory.zero(&workingSamples)
                showTransientNotice("Previous dictation failed to transcribe.")
            }
        }
    }

    private func ensureModelLoadedForFinalization(_ model: SpeechModelDescriptor, jobRun: UInt64) async throws {
        let needsLoad = await dependencies.speechEngine.status(for: model) != .loaded
        if needsLoad, !Task.isCancelled, session.run == jobRun {
            isLoadingModelForTranscription = true
        }
        try await dependencies.speechEngine.loadModel(model)
        if session.run == jobRun {
            isLoadingModelForTranscription = false
        }
        try Task.checkCancellation()
        await refreshModelStatuses()
        try Task.checkCancellation()
    }

    private func retainSamplesForRetry(
        _ samples: [Float],
        continuousState retainedContinuous: ActiveContinuousState? = nil
    ) {
        clearRetainedRetrySamples()
        retainedSamplesForRetry = samples
        retainedContinuousStateForRetry = retainedContinuous
        let retention = timing.retryRetentionDuration
        guard retention > .zero else {
            return
        }
        retryExpiryTask = Task { [weak self] in
            do {
                try await self?.dependencies.clock.sleep(for: retention)
            } catch {
                return
            }
            guard !Task.isCancelled else {
                return
            }
            self?.clearRetainedRetrySamples()
        }
    }

    private func clearRetainedRetrySamples() {
        retryExpiryTask?.cancel()
        retryExpiryTask = nil
        retainedContinuousStateForRetry = nil
        if var existing = retainedSamplesForRetry {
            retainedSamplesForRetry = nil
            SecureMemory.zero(&existing)
        }
    }

    private func recordTranscript(_ text: String) {
        let limit = settings.transcriptHistoryLimit.maxCount
        guard limit > 0 else {
            return
        }
        recentTranscripts.insert(RecentTranscript(text: text), at: 0)
        if recentTranscripts.count > limit {
            recentTranscripts.removeSubrange(limit...)
        }
        if settings.persistRecentTranscripts {
            savePersistedTranscriptsWithNotice()
        }
    }

    private func handleAudioMeterSample(_ sample: AudioMeterSample, forRun run: UInt64) {
        guard session.run == run, session.phase == .listening else {
            return
        }
        audioBands = audioMeterNormalizer.process(sample.bands)
        if sample.level >= timing.speechActivityThreshold {
            lastSpeechTimestamp = dependencies.clock.now()
        }
    }

    private func startSilenceWatchdog(forRun run: UInt64) {
        silenceTask?.cancel()
        guard let silenceLimit = settings.silenceAutoStop.duration else {
            return
        }
        silenceTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.session.run == run, self.session.phase == .listening else {
                    return
                }
                let elapsed = self.dependencies.clock.now() - self.lastSpeechTimestamp
                if elapsed >= silenceLimit {
                    self.gestureEngine.noteSessionEndedExternally()
                    self.stopDictation()
                    return
                }
                let remaining = silenceLimit - elapsed
                let sleepInterval =
                    remaining < self.timing.silencePollInterval
                    ? remaining
                    : self.timing.silencePollInterval
                do {
                    try await self.dependencies.clock.sleep(for: sleepInterval)
                } catch {
                    return
                }
            }
        }
    }

    @discardableResult
    private func activatePendingDownloadedModelIfNeeded() -> Bool {
        guard session.phase == .idle,
            let modelID = pendingActivatedModelID,
            let model = SpeechModelCatalog.model(for: modelID)
        else {
            return false
        }
        pendingActivatedModelID = nil
        selectModel(model)
        return true
    }

    private func scheduleIdleModelUnload() {
        unloadTask?.cancel()
        unloadTask = nil
        guard allFinalizationTasks.isEmpty, let delay = settings.modelUnloadDelay.duration else {
            return
        }
        unloadTask = Task { [weak self] in
            guard let self else {
                return
            }
            if delay > .zero {
                do {
                    try await self.dependencies.clock.sleep(for: delay)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled, self.session.phase == .idle, self.allFinalizationTasks.isEmpty else {
                return
            }
            await self.dependencies.speechEngine.unloadAllModels()
            await self.refreshModelStatuses()
        }
    }

    private func handleMissingModelOnStart(currentModel: SpeechModelDescriptor, forRun run: UInt64) async {
        var anyModelDownloaded = false
        for candidate in SpeechModelCatalog.all {
            let status = await dependencies.speechEngine.status(for: candidate)
            if downloadTasks[candidate.id] == nil {
                modelStatuses[candidate.id] = status
            }
            if status.isReadyLocally {
                anyModelDownloaded = true
            }
        }
        guard !Task.isCancelled, session.run == run else {
            return
        }

        // Automatically select and fetch the recommended model when no local model exists yet.
        let targetModel = anyModelDownloaded ? currentModel : SpeechModelCatalog.recommendedModel
        if settings.selectedModelID != targetModel.id {
            settings.selectedModelID = targetModel.id
            persistSettings()
        }

        audioMeterNormalizer.reset()
        audioBands = .zero
        captureStartTask = nil
        gestureEngine.noteSessionEndedExternally()
        session.apply(.cancel)

        if let currentStatus = modelStatuses[targetModel.id], case .downloading(let progress) = currentStatus,
            downloadTasks[targetModel.id] != nil
        {
            notifyWhenDownloadReady.insert(targetModel.id)
            preloadWhenDownloadReady.insert(targetModel.id)
            let percent = Int((progress * 100).rounded())
            showTransientNotice("Downloading \(targetModel.displayName) (\(percent)%)...")
            await dependencies.notifications.notify(
                UserNotificationMessage(
                    identifier: "dictate.model.setup",
                    title: "Downloading \(targetModel.displayName)",
                    body: "Download is in progress (\(percent)%). Dictation will work automatically once ready."
                )
            )
            return
        }

        let modelKindDescription = anyModelDownloaded ? "selected" : "recommended"
        showTransientNotice("Downloading \(targetModel.displayName)...")
        downloadModel(targetModel, notifyWhenReady: true, preloadWhenReady: true)
        await dependencies.notifications.notify(
            UserNotificationMessage(
                identifier: "dictate.model.setup",
                title: "Downloading \(targetModel.displayName)",
                body:
                    "Downloading the \(modelKindDescription) local speech model. You will be notified when it is ready."
            )
        )
        _ = await ensurePermissionsForDictationStart(openSettingsIfMicrophoneDenied: false)
    }

    private func ensurePermissionsForDictationStart(openSettingsIfMicrophoneDenied: Bool) async -> Bool {
        permissions = await dependencies.permissions.currentPermissions()
        var didPromptOrOpenSettings = false

        if !permissions.accessibilityGranted, !hasPromptedAccessibilityThisSession {
            hasPromptedAccessibilityThisSession = true
            didPromptOrOpenSettings = true
            _ = await dependencies.permissions.requestAccessibilityPermission()
        }

        if permissions.microphone == .notDetermined {
            didPromptOrOpenSettings = true
            _ = await dependencies.permissions.requestMicrophonePermission()
        } else if permissions.microphone == .denied, openSettingsIfMicrophoneDenied {
            didPromptOrOpenSettings = true
            await dependencies.permissions.openMicrophoneSettings()
        }

        if didPromptOrOpenSettings {
            permissions = await dependencies.permissions.currentPermissions()
        }
        if permissions.microphone != .granted || !permissions.accessibilityGranted {
            requestOpenSettings(tab: .permissions)
        }
        return permissions.microphone == .granted
    }

    private func failSession(_ message: String, forRun run: UInt64) {
        guard session.run == run else {
            return
        }
        audioMeterNormalizer.reset()
        audioBands = .zero
        cancelActiveSessionTasks()
        gestureEngine.noteSessionEndedExternally()
        session.apply(.fail(message))
        Task { [weak self] in
            await self?.playCueIfEnabled(.error)
        }
    }

    private func playCueIfEnabled(_ cue: SoundCue) async {
        guard settings.playSounds else {
            return
        }
        await dependencies.soundPlayer.play(cue)
    }

    private func showTransientNotice(_ message: String) {
        transientNotice = message
        noticeTask?.cancel()
        let duration = timing.noticeDuration
        guard duration > .zero else {
            return
        }
        noticeTask = Task { [weak self] in
            do {
                try await self?.dependencies.clock.sleep(for: duration)
            } catch {
                return
            }
            guard !Task.isCancelled else {
                return
            }
            self?.transientNotice = nil
        }
    }

    private func scheduleDeferredTailPaste(text: String, targetApp: InsertionTargetApp) {
        let timeout = timing.deferredInsertionTimeout
        let pollInterval = timing.deferredInsertionPollInterval
        guard timeout > .zero, pollInterval > .zero else {
            return
        }

        // Preserve earlier deferred text when another deferred paste arrives for the same app.
        let combinedText: String
        if let existing = deferredTailPaste, existing.targetApp.processIdentifier == targetApp.processIdentifier {
            combinedText = existing.text + text
        } else {
            combinedText = text
        }
        deferredPasteTask?.cancel()
        deferredPasteTask = nil
        focusActivationFlushTask?.cancel()
        focusActivationFlushTask = nil

        let deferredID = UUID()
        deferredTailPaste = DeferredTailPaste(id: deferredID, text: combinedText, targetApp: targetApp)
        let deadline = dependencies.clock.now() + timeout
        deferredPasteTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.deferredTailPaste?.id == deferredID else {
                    return
                }
                let remaining = deadline - self.dependencies.clock.now()
                guard remaining > .zero else {
                    if self.deferredTailPaste?.id == deferredID {
                        self.clearDeferredTailPaste()
                    }
                    return
                }
                let sleepDuration = remaining < pollInterval ? remaining : pollInterval
                do {
                    try await self.dependencies.clock.sleep(for: sleepDuration)
                } catch {
                    return
                }
                guard !Task.isCancelled, self.deferredTailPaste?.id == deferredID else {
                    return
                }
                await self.attemptDeferredTailPasteNow()
                if self.deferredTailPaste?.id != deferredID {
                    return
                }
            }
        }
    }

    private func attemptDeferredTailPasteNow() async {
        guard !isAttemptingDeferredPaste, let deferred = deferredTailPaste else {
            return
        }
        isAttemptingDeferredPaste = true
        defer {
            isAttemptingDeferredPaste = false
        }
        let outcome = await dependencies.textInserter.insert(
            text: deferred.text,
            requiredTargetApp: deferred.targetApp,
            allowClipboardFallback: false
        )
        // Always consume already-pasted text even if the caller's task was cancelled during clipboard restore.
        switch outcome {
        case .pasted, .skippedEmpty, .accessibilityUnavailable, .copiedToClipboardFallback:
            if var current = deferredTailPaste, current.id == deferred.id {
                if current.text == deferred.text {
                    clearDeferredTailPaste()
                } else if current.text.hasPrefix(deferred.text) {
                    current.text.removeFirst(deferred.text.count)
                    deferredTailPaste = current
                }
            } else if var current = deferredTailPaste,
                current.targetApp.processIdentifier == deferred.targetApp.processIdentifier,
                current.text.hasPrefix(deferred.text)
            {
                current.text.removeFirst(deferred.text.count)
                if current.text.isEmpty {
                    clearDeferredTailPaste()
                } else {
                    deferredTailPaste = current
                }
            }
        case .targetAppNotFocused, .blockedBySecureInput:
            break
        }
    }

    private func clearDeferredTailPaste() {
        deferredPasteTask?.cancel()
        deferredPasteTask = nil
        focusActivationFlushTask?.cancel()
        focusActivationFlushTask = nil
        deferredTailPaste = nil
    }

    private func cancelAllFinalizationTasks() {
        foregroundFinalizationTask = nil
        backgroundFinalizationTail = nil
        let tasks = Array(allFinalizationTasks.values)
        allFinalizationTasks.removeAll()
        for task in tasks {
            task.cancel()
        }
    }

    private func cancelContinuousTasks() {
        continuousTask?.cancel()
        continuousTask = nil
        pendingFlushTask?.cancel()
        pendingFlushTask = nil
    }

    private func cancelActiveSessionTasks() {
        captureStartTask?.cancel()
        captureStartTask = nil
        stopTask?.cancel()
        stopTask = nil
        silenceTask?.cancel()
        silenceTask = nil
        cancelContinuousTasks()
        activeIncrementalInsertTask?.cancel()
        activeIncrementalInsertTask = nil
    }

    private func cancelTimersAndTasks() {
        cancelActiveSessionTasks()
        cancelTask?.cancel()
        cancelTask = nil
        unloadTask?.cancel()
        unloadTask = nil
        noticeTask?.cancel()
        noticeTask = nil
        retryExpiryTask?.cancel()
        retryExpiryTask = nil
        menuPasteTask?.cancel()
        menuPasteTask = nil
        clearDeferredTailPaste()
    }

    private func persistSettings() {
        do {
            try dependencies.settingsStore.save(settings)
        } catch {
            showTransientNotice("Could not save settings.")
        }
    }

    private func savePersistedTranscriptsWithNotice() {
        do {
            try dependencies.transcriptStore.save(recentTranscripts)
        } catch {
            showTransientNotice("Could not save recent transcripts.")
        }
    }

    private func clearPersistedTranscriptsWithNotice() {
        do {
            try dependencies.transcriptStore.clear()
        } catch {
            showTransientNotice("Could not delete saved transcripts.")
        }
    }
}
