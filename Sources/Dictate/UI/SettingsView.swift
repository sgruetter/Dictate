import AppKit
import DictateCore
import SwiftUI

struct SettingsView: View {
    let coordinator: DictationCoordinator

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(
                selection: Binding<SettingsTab?>(
                    get: { coordinator.selectedSettingsTab },
                    set: { selection in
                        if let selection {
                            coordinator.selectedSettingsTab = selection
                        }
                    }
                )
            ) {
                ForEach(SettingsTab.allCases) { tab in
                    SidebarRowView(
                        tab: tab,
                        showAttentionBadge: tab == .permissions && coordinator.hasMissingPermissions
                    )
                    .tag(tab)
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                SidebarStatusFooter(coordinator: coordinator)
            }
            .background {
                SidebarCollapseLockView()
            }
            .toolbar(removing: .sidebarToggle)
            // Keep column width outermost so `.safeAreaInset` and `.toolbar(removing:)` do not reset it.
            .navigationSplitViewColumnWidth(225)
        } detail: {
            detailContent
                .navigationTitle(coordinator.selectedSettingsTab.displayName)
                .modifier(SettingsToolbarChromeModifier())
        }
        .frame(minWidth: 730, minHeight: 520)
        .task {
            await coordinator.refreshEnvironment()
            coordinator.probeForUpdatesIfNeeded()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else {
                    break
                }
                if !coordinator.isRecordingShortcut {
                    await coordinator.refreshEnvironment()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                await coordinator.refreshEnvironment()
                coordinator.probeForUpdatesIfNeeded()
            }
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch coordinator.selectedSettingsTab {
        case .general:
            GeneralSettingsTab(coordinator: coordinator)
        case .shortcuts:
            ShortcutsSettingsTab(coordinator: coordinator)
        case .models:
            ModelsSettingsView(coordinator: coordinator)
        case .vocabulary:
            VocabularySettingsView(coordinator: coordinator)
        case .permissions:
            PermissionsSettingsTab(coordinator: coordinator)
        case .about:
            AboutSettingsView(coordinator: coordinator)
        }
    }
}

private struct SidebarCollapseLockView: NSViewRepresentable {
    @MainActor
    final class Coordinator {
        private var observations: [NSKeyValueObservation] = []
        private weak var observedItem: NSSplitViewItem?

        func attachIfNeeded(from view: NSView) {
            guard let item = Self.findSidebarItem(from: view) else {
                return
            }
            Self.enforceNonCollapsible(item)
            guard observedItem !== item else {
                return
            }
            observedItem = item
            // SwiftUI re-enables `canCollapse` on split-view updates; observe and lock it back immediately.
            observations = [
                item.observe(\.canCollapse, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated {
                        self?.enforceCurrentItem()
                    }
                },
                item.observe(\.canCollapseFromWindowResize, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated {
                        self?.enforceCurrentItem()
                    }
                },
                item.observe(\.isCollapsed, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated {
                        self?.enforceCurrentItem()
                    }
                },
            ]
        }

        func invalidate() {
            observations.removeAll()
            observedItem = nil
        }

        private func enforceCurrentItem() {
            guard let item = observedItem else {
                return
            }
            Self.enforceNonCollapsible(item)
        }

        private static func enforceNonCollapsible(_ item: NSSplitViewItem) {
            if item.canCollapse {
                item.canCollapse = false
            }
            if item.canCollapseFromWindowResize {
                item.canCollapseFromWindowResize = false
            }
            if item.isCollapsed {
                item.isCollapsed = false
            }
        }

        private static func findSidebarItem(from view: NSView) -> NSSplitViewItem? {
            var cursor: NSView? = view
            while let current = cursor {
                if let splitView = current as? NSSplitView,
                    let controller = splitView.delegate as? NSSplitViewController,
                    let sidebar = controller.splitViewItems.first(where: { $0.behavior == .sidebar })
                        ?? controller.splitViewItems.first
                {
                    return sidebar
                }
                cursor = current.superview
            }
            return nil
        }
    }

    final class ObserverView: NSView {
        var onAttach: ((NSView) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onAttach?(self)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView(frame: .zero)
        let coordinator = context.coordinator
        view.onAttach = { attachedView in
            coordinator.attachIfNeeded(from: attachedView)
        }
        return view
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        context.coordinator.attachIfNeeded(from: nsView)
    }

    static func dismantleNSView(_ nsView: ObserverView, coordinator: Coordinator) {
        nsView.onAttach = nil
        coordinator.invalidate()
    }
}

private struct SettingsToolbarChromeModifier: ViewModifier {
    func body(content: Content) -> some View {
        let base = content.toolbar {
            // Keeps the unified toolbar active after removing .sidebarToggle so the titlebar does not collapse.
            ToolbarItem(placement: .automatic) {
                Spacer()
            }
        }
        if #available(macOS 26.0, *) {
            base
        } else {
            base.toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        }
    }
}

private struct SidebarRowView: View {
    let tab: SettingsTab
    let showAttentionBadge: Bool

    var body: some View {
        HStack(spacing: 9) {
            SettingsIconBadge(systemImage: iconName, color: badgeColor)

            Text(tab.displayName)
                .font(.body)
                .lineLimit(1)

            Spacer(minLength: 4)

            if showAttentionBadge {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                    .accessibilityLabel("Action needed")
            }
        }
        .padding(.vertical, 2)
    }

    private var iconName: String {
        switch tab {
        case .general:
            return "gearshape.fill"
        case .shortcuts:
            return "command"
        case .models:
            return "waveform"
        case .vocabulary:
            return "text.book.closed.fill"
        case .permissions:
            return "lock.shield.fill"
        case .about:
            return "info.circle.fill"
        }
    }

    private var badgeColor: Color {
        switch tab {
        case .general:
            return .gray
        case .shortcuts:
            return .indigo
        case .models:
            return .blue
        case .vocabulary:
            return .purple
        case .permissions:
            return showAttentionBadge ? .orange : .green
        case .about:
            return .teal
        }
    }
}

private struct SidebarStatusFooter: View {
    let coordinator: DictationCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
                .padding(.bottom, 4)

            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 7, height: 7)
                Text(statusLabel)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(coordinator.activeModel.displayName)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 16)
    }

    private var statusColor: Color {
        if coordinator.hasMissingPermissions {
            return .orange
        }
        let status = coordinator.modelStatuses[coordinator.activeModel.id] ?? .notDownloaded
        if status.isDownloading || status.isPreparing {
            return .blue
        }
        return status.isReadyLocally ? .green : .secondary
    }

    private var statusLabel: String {
        if coordinator.hasMissingPermissions {
            return "Permissions needed"
        }
        let status = coordinator.modelStatuses[coordinator.activeModel.id] ?? .notDownloaded
        if case .downloading(let progress) = status {
            return "Downloading (\(Int((progress * 100).rounded()))%)"
        }
        if status.isPreparing {
            return "Preparing model…"
        }
        return status.isReadyLocally ? "Ready locally" : "Model not downloaded"
    }
}

struct SettingsSectionFooter: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsIconBadge: View {
    let systemImage: String
    let color: Color
    var size: CGFloat = 22

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.52, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
    }
}

private struct PermissionCalloutView: View {
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16))
                .symbolRenderingMode(.multicolor)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button(actionTitle, action: action)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(10)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.24), lineWidth: 1)
        )
    }
}

private struct GeneralSettingsTab: View {
    let coordinator: DictationCoordinator

    var body: some View {
        Form {
            Section("Audio") {
                Picker(
                    "Microphone",
                    selection: Binding(
                        get: { coordinator.settings.selectedMicrophoneUID ?? "" },
                        set: { uid in
                            coordinator.updateSettings { $0.selectedMicrophoneUID = uid.isEmpty ? nil : uid }
                        }
                    )
                ) {
                    Text("System Default").tag("")
                    ForEach(coordinator.availableMicrophones) { mic in
                        Text(mic.isDefault ? "\(mic.name) (Default)" : mic.name).tag(mic.uid)
                    }
                    if let savedUID = coordinator.settings.selectedMicrophoneUID,
                        !savedUID.isEmpty,
                        !coordinator.availableMicrophones.contains(where: { $0.uid == savedUID })
                    {
                        Text("Unavailable Microphone").tag(savedUID)
                    }
                }

                Picker(
                    "Stop after silence",
                    selection: Binding(
                        get: { coordinator.settings.silenceAutoStop },
                        set: { option in
                            coordinator.updateSettings { $0.silenceAutoStop = option }
                        }
                    )
                ) {
                    ForEach(SilenceAutoStopOption.allCases, id: \.self) { option in
                        Text(option.displayName).tag(option)
                    }
                }

                Toggle(
                    "Play start and stop sounds",
                    isOn: Binding(
                        get: { coordinator.settings.playSounds },
                        set: { enabled in
                            coordinator.updateSettings { $0.playSounds = enabled }
                        }
                    )
                )
            }

            Section("Text") {
                Toggle(
                    isOn: Binding(
                        get: { coordinator.settings.appendTrailingSpace },
                        set: { enabled in
                            coordinator.updateSettings { $0.appendTrailingSpace = enabled }
                        }
                    )
                ) {
                    Text("Add space after dictation")
                    Text("Appends a space when pasting so consecutive dictations separate cleanly.")
                }

                Toggle(
                    isOn: Binding(
                        get: { coordinator.settings.autoPunctuateSentences },
                        set: { enabled in
                            coordinator.updateSettings { $0.autoPunctuateSentences = enabled }
                        }
                    )
                ) {
                    Text("Auto-punctuate sentences")
                    Text("Adds missing sentence endings and fixes English and German question marks.")
                }

                Toggle(
                    isOn: Binding(
                        get: { coordinator.settings.spokenFormattingCommands },
                        set: { enabled in
                            coordinator.updateSettings { $0.spokenFormattingCommands = enabled }
                        }
                    )
                ) {
                    Text("Spoken formatting commands")
                    Text(
                        "Converts cues for breaks, lists, punctuation, symbols, and \"scratch that\" into formatting."
                    )
                }

                if coordinator.settings.spokenFormattingCommands {
                    DisclosureGroup("Supported spoken commands") {
                        VStack(alignment: .leading, spacing: 8) {
                            commandReferenceRow("Breaks", "new line, new paragraph (neue Zeile, neuer Absatz)")
                            commandReferenceRow(
                                "Lists",
                                "bullet point, numbered point, number one/two…, First, … Second, … (Aufzählungspunkt, Punkt eins, Erstens… Zweitens…)"
                            )
                            commandReferenceRow(
                                "Punctuation",
                                "question mark, exclamation mark, full stop, comma, colon, semicolon, ellipsis, em/en dash (Fragezeichen, Ausrufezeichen, Doppelpunkt…)"
                            )
                            commandReferenceRow(
                                "Brackets & quotes",
                                "open/close parenthesis, bracket, brace, quote (Klammer auf/zu, Anführungszeichen auf/zu)"
                            )
                            commandReferenceRow(
                                "Symbols & edits",
                                "at sign, hashtag, forward slash, underscore, hyphen, all caps <word>, scratch that (streich das)"
                            )
                        }
                        .padding(.top, 4)
                    }
                }
            }

            Section("System & Privacy") {
                Toggle(
                    "Launch Dictate at login",
                    isOn: Binding(
                        get: { coordinator.settings.launchAtLogin },
                        set: { enabled in
                            coordinator.updateSettings { $0.launchAtLogin = enabled }
                        }
                    )
                )

                Picker(
                    "Unload idle model",
                    selection: Binding(
                        get: { coordinator.settings.modelUnloadDelay },
                        set: { option in
                            coordinator.updateSettings { $0.modelUnloadDelay = option }
                        }
                    )
                ) {
                    ForEach(ModelUnloadOption.allCases, id: \.self) { option in
                        Text(option.displayName).tag(option)
                    }
                }

                Picker(
                    selection: Binding(
                        get: { coordinator.settings.transcriptHistoryLimit },
                        set: { option in
                            coordinator.updateSettings { $0.transcriptHistoryLimit = option }
                        }
                    )
                ) {
                    ForEach(TranscriptHistoryLimitOption.allCases, id: \.self) { option in
                        Text(option.displayName).tag(option)
                    }
                } label: {
                    Text("Transcript history")
                    Text(
                        coordinator.settings.transcriptHistoryLimit.isEnabled
                            ? "Keeps recent transcripts in memory so you can copy them from the menu bar."
                            : "Off. Transcripts are discarded immediately after pasting."
                    )
                }

                if coordinator.settings.transcriptHistoryLimit.isEnabled {
                    Toggle(
                        isOn: Binding(
                            get: { coordinator.settings.persistRecentTranscripts },
                            set: { enabled in
                                coordinator.updateSettings { $0.persistRecentTranscripts = enabled }
                            }
                        )
                    ) {
                        Text("Save transcript history across restarts")
                        Text(
                            "Stores up to \(coordinator.settings.transcriptHistoryLimit.displayName) locally on disk. Turning this off deletes saved history."
                        )
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func commandReferenceRow(_ category: String, _ examples: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(category)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(examples)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ShortcutsSettingsTab: View {
    let coordinator: DictationCoordinator
    @State private var recordingBindingID: UUID?
    @State private var captureParser = ShortcutCaptureParser()
    @State private var eventMonitor: Any?
    @State private var suspendSyncTask: Task<Void, Never>?
    @State private var shortcutFeedback: String?

    var body: some View {
        Form {
            if !coordinator.permissions.accessibilityGranted {
                Section {
                    PermissionCalloutView(
                        title: "Accessibility permission required",
                        message: "Global shortcuts cannot trigger until Accessibility is granted in System Settings.",
                        actionTitle: "Grant"
                    ) {
                        Task {
                            await coordinator.requestAccessibilityPermission()
                            await coordinator.openAccessibilitySettings()
                        }
                    }
                }
            }

            Section("Trigger Mode") {
                Picker(
                    selection: Binding(
                        get: { coordinator.settings.shortcutMode },
                        set: { mode in
                            coordinator.updateSettings { $0.shortcutMode = mode }
                        }
                    )
                ) {
                    ForEach(ShortcutTriggerMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                } label: {
                    Text("Mode")
                    Text("\(coordinator.settings.shortcutMode.summary) Press Escape anytime to cancel.")
                }
                .pickerStyle(.segmented)
            }

            Section {
                if coordinator.settings.anyKeyboardBindings.isEmpty {
                    Text("No default shortcut. Keyboards without specific rules below will not start dictation.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(coordinator.settings.anyKeyboardBindings) { binding in
                        HStack {
                            Label("Any Keyboard", systemImage: "keyboard")
                                .foregroundStyle(.secondary)
                            Spacer()
                            ShortcutBindingRowView(
                                shortcut: binding.shortcut,
                                isCapturing: recordingBindingID == binding.id,
                                onToggleCapture: { toggleRecording(for: binding.id) },
                                onSelectPreset: { applyShortcut($0, to: binding.id) },
                                onRemove: { removeBinding(id: binding.id) }
                            )
                        }
                    }
                }
            } header: {
                HStack {
                    Text("Any Keyboard")
                    Spacer()
                    Button {
                        addBinding(for: .anyKeyboard)
                    } label: {
                        Label("Add", systemImage: "plus")
                    }
                    .controlSize(.small)
                    .disabled(coordinator.settings.shortcutBindings.count >= DictationSettings.maxShortcutBindings)
                }
            } footer: {
                if !coordinator.settings.anyKeyboardBindings.isEmpty {
                    SettingsSectionFooter(
                        "Click a shortcut to record a new key. Used on keyboards without specific rules below."
                    )
                }
            }

            Section {
                if coordinator.needsInputMonitoringPermission {
                    PermissionCalloutView(
                        title: "Input Monitoring permission required",
                        message:
                            "Per-keyboard shortcuts are paused until Input Monitoring is granted. Any Keyboard shortcuts still work.",
                        actionTitle: "Grant"
                    ) {
                        Task {
                            await coordinator.requestInputMonitoringPermission()
                            await coordinator.openInputMonitoringSettings()
                        }
                    }
                }

                if coordinator.settings.keyboardSpecificBindings.isEmpty {
                    Text("Assign dedicated shortcuts to specific internal or external keyboards.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(coordinator.settings.keyboardSpecificBindings) { binding in
                        HStack(spacing: 12) {
                            keyboardPicker(for: binding)
                                .frame(maxWidth: 230, alignment: .leading)

                            Spacer(minLength: 8)

                            ShortcutBindingRowView(
                                shortcut: binding.shortcut,
                                isCapturing: recordingBindingID == binding.id,
                                onToggleCapture: { toggleRecording(for: binding.id) },
                                onSelectPreset: { applyShortcut($0, to: binding.id) },
                                onRemove: { removeBinding(id: binding.id) }
                            )
                        }
                    }
                }

                if let feedback = shortcutFeedback {
                    Text(feedback)
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                }
            } header: {
                HStack {
                    Text("Per-Keyboard")
                    Spacer()
                    Menu {
                        if coordinator.availableKeyboards.isEmpty {
                            Text("No keyboards detected")
                        } else {
                            ForEach(coordinator.availableKeyboards) { keyboard in
                                Button(keyboardMenuTitle(keyboard)) {
                                    addBinding(for: .specific(keyboard))
                                }
                            }
                        }
                    } label: {
                        Label("Add for Keyboard", systemImage: "plus")
                    }
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(
                        coordinator.availableKeyboards.isEmpty
                            || coordinator.settings.shortcutBindings.count >= DictationSettings.maxShortcutBindings
                    )
                }
            } footer: {
                if !coordinator.settings.keyboardSpecificBindings.isEmpty {
                    SettingsSectionFooter("Keyboards listed here ignore Any Keyboard shortcuts.")
                }
            }
        }
        .formStyle(.grouped)
        .onDisappear {
            stopRecording()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            stopRecording()
        }
    }

    private func keyboardMenuTitle(_ keyboard: KeyboardDevice) -> String {
        keyboard.isBuiltIn ? "\(keyboard.name) (Built-in)" : keyboard.name
    }

    @ViewBuilder
    private func keyboardPicker(for binding: ShortcutBinding) -> some View {
        let currentID = binding.scope.keyboardID ?? ""
        let connected = coordinator.availableKeyboards
        let isConnected = connected.contains { $0.id == currentID }

        Picker(
            "Keyboard",
            selection: Binding(
                get: { currentID },
                set: { selectedID in
                    updateKeyboardScope(bindingID: binding.id, keyboardID: selectedID)
                }
            )
        ) {
            ForEach(connected) { keyboard in
                Text(keyboardMenuTitle(keyboard)).tag(keyboard.id)
            }
            if !isConnected, case .specific(let savedDevice) = binding.scope {
                Text("\(savedDevice.name) (Disconnected)").tag(savedDevice.id)
            }
        }
        .labelsHidden()
        .fixedSize(horizontal: true, vertical: false)
    }

    private func addBinding(for scope: KeyboardScope) {
        shortcutFeedback = nil
        guard
            let initialShortcut = ShortcutPreset.nextAvailable(
                forScopeKey: scope.matchKey,
                existing: coordinator.settings.shortcutBindings
            )
        else {
            shortcutFeedback = "Edit or remove an existing shortcut before adding another."
            return
        }

        let newBinding = ShortcutBinding(scope: scope, shortcut: initialShortcut)
        coordinator.updateSettings { settings in
            settings.shortcutBindings.append(newBinding)
        }
        startRecording(for: newBinding.id)
    }

    private func removeBinding(id: UUID) {
        shortcutFeedback = nil
        if recordingBindingID == id {
            stopRecording()
        }
        coordinator.updateSettings { settings in
            settings.shortcutBindings.removeAll { $0.id == id }
        }
    }

    private func updateKeyboardScope(bindingID: UUID, keyboardID: String) {
        shortcutFeedback = nil
        guard let targetDevice = coordinator.availableKeyboards.first(where: { $0.id == keyboardID }) else {
            return
        }
        guard let existing = coordinator.settings.shortcutBindings.first(where: { $0.id == bindingID }) else {
            return
        }
        let targetScope = KeyboardScope.specific(targetDevice)
        let isDuplicate = coordinator.settings.shortcutBindings.contains { other in
            other.id != bindingID
                && other.scope.matchKey == targetScope.matchKey
                && other.shortcut == existing.shortcut
        }
        if isDuplicate {
            shortcutFeedback = "\(existing.shortcut.displayString) is already assigned to \(targetDevice.name)."
            return
        }
        coordinator.updateSettings { settings in
            guard let index = settings.shortcutBindings.firstIndex(where: { $0.id == bindingID }) else {
                return
            }
            settings.shortcutBindings[index].scope = targetScope
        }
    }

    private func applyShortcut(_ shortcut: ShortcutDescriptor, to bindingID: UUID) {
        shortcutFeedback = nil
        guard let target = coordinator.settings.shortcutBindings.first(where: { $0.id == bindingID }) else {
            stopRecording()
            return
        }
        let isDuplicate = coordinator.settings.shortcutBindings.contains { other in
            other.id != bindingID
                && other.scope.matchKey == target.scope.matchKey
                && other.shortcut == shortcut
        }
        if isDuplicate {
            shortcutFeedback = "\(shortcut.displayString) is already assigned to \(target.scope.displayName)."
            stopRecording()
            return
        }
        coordinator.updateSettings { settings in
            guard let index = settings.shortcutBindings.firstIndex(where: { $0.id == bindingID }) else {
                return
            }
            settings.shortcutBindings[index].shortcut = shortcut
        }
        stopRecording()
    }

    private func toggleRecording(for bindingID: UUID) {
        if recordingBindingID == bindingID {
            stopRecording()
        } else {
            startRecording(for: bindingID)
        }
    }

    private func startRecording(for bindingID: UUID) {
        shortcutFeedback = nil
        let wasRecording = recordingBindingID != nil
        recordingBindingID = bindingID
        captureParser.reset()

        if !wasRecording {
            syncRecordingState(true)
        }

        if eventMonitor == nil {
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
                handleCapturedEvent(event)
                return nil
            }
        }
    }

    private func stopRecording() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        captureParser.reset()
        if recordingBindingID != nil {
            recordingBindingID = nil
            syncRecordingState(false)
        }
    }

    private func syncRecordingState(_ recording: Bool) {
        let previous = suspendSyncTask
        suspendSyncTask = Task { @MainActor in
            await previous?.value
            await coordinator.setShortcutRecording(recording)
        }
    }

    private func handleCapturedEvent(_ event: NSEvent) {
        guard let bindingID = recordingBindingID else {
            stopRecording()
            return
        }
        switch captureParser.handle(event) {
        case .ignored:
            break
        case .cancelled:
            stopRecording()
        case .captured(let shortcut):
            applyShortcut(shortcut, to: bindingID)
        }
    }
}

private struct PermissionsSettingsTab: View {
    let coordinator: DictationCoordinator

    var body: some View {
        Form {
            Section("Required") {
                PermissionRowView(
                    icon: "mic.fill",
                    iconColor: .pink,
                    title: "Microphone",
                    description: "Captures your voice locally for on-device transcription.",
                    badgeText: coordinator.permissions.microphone == .granted ? "Granted" : "Not Granted",
                    badgeIcon: coordinator.permissions.microphone == .granted
                        ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
                    badgeColor: coordinator.permissions.microphone == .granted ? .green : .orange,
                    actionTitle: coordinator.permissions.microphone == .granted ? nil : "Allow"
                ) {
                    Task {
                        if coordinator.permissions.microphone == .notDetermined {
                            await coordinator.requestMicrophonePermission()
                        } else {
                            await coordinator.openMicrophoneSettings()
                        }
                    }
                }

                PermissionRowView(
                    icon: "accessibility",
                    iconColor: .blue,
                    title: "Accessibility",
                    description: "Enables global shortcuts and pastes text at your cursor.",
                    badgeText: coordinator.permissions.accessibilityGranted ? "Granted" : "Not Granted",
                    badgeIcon: coordinator.permissions.accessibilityGranted
                        ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
                    badgeColor: coordinator.permissions.accessibilityGranted ? .green : .orange,
                    actionTitle: coordinator.permissions.accessibilityGranted ? nil : "Grant"
                ) {
                    Task {
                        await coordinator.requestAccessibilityPermission()
                        await coordinator.openAccessibilitySettings()
                    }
                }
            }

            Section {
                PermissionRowView(
                    icon: "keyboard.fill",
                    iconColor: .indigo,
                    title: "Input Monitoring",
                    description: "Identifies which keyboard pressed a shortcut. Only needed for per-keyboard rules.",
                    badgeText: inputMonitoringBadgeText,
                    badgeIcon: inputMonitoringBadgeIcon,
                    badgeColor: inputMonitoringBadgeColor,
                    actionTitle: coordinator.permissions.inputMonitoringGranted ? nil : "Grant"
                ) {
                    Task {
                        await coordinator.requestInputMonitoringPermission()
                        await coordinator.openInputMonitoringSettings()
                    }
                }
            } header: {
                Text("Optional")
            } footer: {
                SettingsSectionFooter("Status updates automatically when you return from System Settings.")
            }
        }
        .formStyle(.grouped)
    }

    private var inputMonitoringBadgeText: String {
        if coordinator.permissions.inputMonitoringGranted {
            return "Granted"
        }
        return coordinator.settings.hasKeyboardSpecificShortcuts ? "Not Granted" : "Optional"
    }

    private var inputMonitoringBadgeIcon: String {
        if coordinator.permissions.inputMonitoringGranted {
            return "checkmark.circle.fill"
        }
        return coordinator.settings.hasKeyboardSpecificShortcuts ? "exclamationmark.circle.fill" : "minus.circle"
    }

    private var inputMonitoringBadgeColor: Color {
        if coordinator.permissions.inputMonitoringGranted {
            return .green
        }
        return coordinator.settings.hasKeyboardSpecificShortcuts ? .orange : .secondary
    }
}

private struct PermissionRowView: View {
    let icon: String
    let iconColor: Color
    let title: String
    let description: String
    let badgeText: String
    let badgeIcon: String
    let badgeColor: Color
    let actionTitle: String?
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            SettingsIconBadge(systemImage: icon, color: iconColor, size: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Label(badgeText, systemImage: badgeIcon)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(badgeColor.opacity(0.12), in: Capsule())
                .foregroundStyle(badgeColor)

            if let actionTitle {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 3)
    }
}
