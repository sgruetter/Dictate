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

    public init(
        stopTailDuration: Duration = .milliseconds(250),
        silencePollInterval: Duration = .seconds(1),
        speechActivityThreshold: Float = 0.03,
        minimumAudioSamples: Int = 1_600,
        noticeDuration: Duration = .seconds(4),
        retryRetentionDuration: Duration = .seconds(300)
    ) {
        self.stopTailDuration = stopTailDuration
        self.silencePollInterval = silencePollInterval
        self.speechActivityThreshold = speechActivityThreshold
        self.minimumAudioSamples = minimumAudioSamples
        self.noticeDuration = noticeDuration
        self.retryRetentionDuration = retryRetentionDuration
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
    private var lastSpeechTimestamp: Duration = .zero
    private var captureStartTask: Task<Void, Never>?
    private var stopTask: Task<Void, Never>?
    private var cancelTask: Task<Void, Never>?
    private var silenceTask: Task<Void, Never>?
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
        guard session.apply(.start) else {
            return
        }
        let run = session.run
        clearRetainedRetrySamples()
        transientNotice = nil
        noticeTask?.cancel()
        noticeTask = nil
        unloadTask?.cancel()
        unloadTask = nil
        cancelTask?.cancel()
        cancelTask = nil
        stopTask?.cancel()
        stopTask = nil
        captureStartTask?.cancel()

        captureStartTask = Task { [weak self] in
            await self?.runStartSequence(forRun: run)
        }
    }

    public func stopDictation() {
        guard session.apply(.stop) else {
            return
        }
        let run = session.run
        silenceTask?.cancel()
        silenceTask = nil

        // If audio capture has not finished starting yet, runStartSequence handles `.stopping`.
        guard captureStartTask == nil else {
            return
        }

        stopTask?.cancel()
        stopTask = Task { [weak self] in
            await self?.runStopSequence(forRun: run, waitStopTail: true)
        }
    }

    public func cancelDictation() {
        guard session.apply(.cancel) else {
            return
        }
        let cancelRun = session.run
        audioMeterNormalizer.reset()
        audioBands = .zero
        isLoadingModelForTranscription = false
        isInsertingTranscript = false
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
        guard let samples = retainedSamplesForRetry else {
            return
        }
        guard session.apply(.retry) else {
            return
        }
        let run = session.run
        retryExpiryTask?.cancel()
        retryExpiryTask = nil
        unloadTask?.cancel()
        unloadTask = nil
        stopTask?.cancel()
        stopTask = Task { [weak self] in
            defer {
                if let self, self.session.run == run {
                    self.stopTask = nil
                }
            }
            await self?.transcribeAndInsert(samples: samples, forRun: run)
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

    private func runStartSequence(forRun run: UInt64) async {
        defer {
            if session.run == run {
                captureStartTask = nil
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
            failSession("Could not start microphone capture: \(error.localizedDescription)", forRun: run)
            return
        }

        guard !Task.isCancelled, session.run == run else {
            await dependencies.audioCapture.cancelCapture()
            return
        }

        if session.phase == .stopping {
            captureStartTask = nil
            stopTask?.cancel()
            stopTask = Task { [weak self] in
                await self?.runStopSequence(forRun: run, waitStopTail: true)
            }
            return
        }

        session.apply(.captureReady)
        startSilenceWatchdog(forRun: run)
    }

    private func runStopSequence(forRun run: UInt64, waitStopTail: Bool) async {
        defer {
            if session.run == run {
                stopTask = nil
            }
        }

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

        var samples = await dependencies.audioCapture.stopCapture()
        audioMeterNormalizer.reset()
        audioBands = .zero
        guard !Task.isCancelled, session.run == run else {
            SecureMemory.zero(&samples)
            return
        }

        await playCueIfEnabled(.stop)
        guard !Task.isCancelled, session.run == run else {
            SecureMemory.zero(&samples)
            return
        }

        guard samples.count >= timing.minimumAudioSamples, SpeechAudioGate.containsSpeech(samples) else {
            SecureMemory.zero(&samples)
            session.apply(.finish)
            if !activatePendingDownloadedModelIfNeeded() {
                scheduleIdleModelUnload()
            }
            return
        }

        await transcribeAndInsert(samples: samples, forRun: run)
    }

    private func transcribeAndInsert(samples: [Float], forRun run: UInt64) async {
        var workingSamples = samples
        let model = activeModel
        let languageHint = DictationLanguage.engineHint(for: model, selectedCode: settings.languageCode)

        defer {
            if session.run == run {
                isLoadingModelForTranscription = false
                isInsertingTranscript = false
            }
        }

        do {
            let needsLoad = await dependencies.speechEngine.status(for: model) != .loaded
            if needsLoad, !Task.isCancelled, session.run == run {
                isLoadingModelForTranscription = true
            }
            try await dependencies.speechEngine.loadModel(model)
            guard !Task.isCancelled, session.run == run else {
                SecureMemory.zero(&workingSamples)
                return
            }
            isLoadingModelForTranscription = false
            await refreshModelStatuses()
            guard !Task.isCancelled, session.run == run else {
                SecureMemory.zero(&workingSamples)
                return
            }

            let rawTranscript = try await dependencies.speechEngine.transcribe(
                samples: workingSamples,
                model: model,
                languageCode: languageHint,
                vocabulary: settings.vocabulary
            )
            guard !Task.isCancelled, session.run == run else {
                SecureMemory.zero(&workingSamples)
                return
            }

            let processed = DictationTextPipeline.process(rawTranscript, model: model, settings: settings)
            clearRetainedRetrySamples()
            SecureMemory.zero(&workingSamples)

            if !processed.isEmpty {
                let historyText = processed.trimmingCharacters(in: .whitespacesAndNewlines)
                if !historyText.isEmpty {
                    recordTranscript(historyText)
                }
                let textToInsert = DictationTextPipeline.insertionText(processed, settings: settings)
                // Begin dismissing the floating pill before pasting so the fade-out hands off into the inserted text.
                isInsertingTranscript = true
                await Task.yield()
                guard !Task.isCancelled, session.run == run else {
                    return
                }
                let outcome = await dependencies.textInserter.insert(text: textToInsert)
                guard !Task.isCancelled, session.run == run else {
                    return
                }
                isInsertingTranscript = false
                switch outcome {
                case .pasted, .skippedEmpty:
                    break
                case .copiedToClipboardFallback:
                    showTransientNotice("Copied to clipboard. Grant Accessibility to auto-paste.")
                case .blockedBySecureInput:
                    showTransientNotice("Secure input is active. Paste skipped.")
                }
            }

            guard !Task.isCancelled, session.run == run else {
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
            guard !Task.isCancelled, session.run == run else {
                SecureMemory.zero(&workingSamples)
                return
            }
            retainSamplesForRetry(workingSamples)
            failSession(error.localizedDescription, forRun: run)
        }
    }

    private func retainSamplesForRetry(_ samples: [Float]) {
        clearRetainedRetrySamples()
        retainedSamplesForRetry = samples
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
        if var existing = retainedSamplesForRetry {
            SecureMemory.zero(&existing)
            retainedSamplesForRetry = nil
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
        guard let delay = settings.modelUnloadDelay.duration else {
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
            guard !Task.isCancelled, self.session.phase == .idle else {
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

    private func cancelActiveSessionTasks() {
        captureStartTask?.cancel()
        captureStartTask = nil
        stopTask?.cancel()
        stopTask = nil
        silenceTask?.cancel()
        silenceTask = nil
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
