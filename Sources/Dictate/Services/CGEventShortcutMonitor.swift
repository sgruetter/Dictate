import Carbon.HIToolbox
import CoreGraphics
import Darwin
import DictateCore
import Foundation
import IOKit.hidsystem
import os

private struct ShortcutTapState: Sendable {
    var matcher = ShortcutInputMatcher()
    var hasStarted = false
    var isSuspended = false
    var onEvent: (@Sendable (ShortcutInputEvent) -> Void)?
}

/// Lock-protected wrapper for C `CFMachPort` / `CFRunLoopSource` handles so teardown and `deinit`
/// invalidate the run loop source before releasing the retained callback context.
private final class EventTapHandle: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var retainedContext: Unmanaged<TapCallbackBox>?

    var isInstalled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return tap != nil
    }

    func store(tap: CFMachPort, source: CFRunLoopSource, retainedContext: Unmanaged<TapCallbackBox>) {
        lock.lock()
        defer { lock.unlock() }
        self.tap = tap
        self.source = source
        self.retainedContext = retainedContext
    }

    func currentTap() -> CFMachPort? {
        lock.lock()
        defer { lock.unlock() }
        return tap
    }

    func invalidate() {
        lock.lock()
        let takenTap = tap
        let takenSource = source
        let takenContext = retainedContext
        tap = nil
        source = nil
        retainedContext = nil
        lock.unlock()

        if let takenTap {
            CGEvent.tapEnable(tap: takenTap, enable: false)
            CFMachPortInvalidate(takenTap)
        }
        if let takenSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), takenSource, .commonModes)
            CFRunLoopSourceInvalidate(takenSource)
        }
        takenContext?.release()
    }
}

private final class TapCallbackBox: Sendable {
    let state: OSAllocatedUnfairLock<ShortcutTapState>
    let handle: EventTapHandle
    let hidMonitor: KeyboardHIDMonitor
    let clock: SystemDictationClock
    let selfProcessID: Int64
    let onTapLost: @Sendable () -> Void

    init(
        state: OSAllocatedUnfairLock<ShortcutTapState>,
        handle: EventTapHandle,
        hidMonitor: KeyboardHIDMonitor,
        clock: SystemDictationClock,
        selfProcessID: Int64 = Int64(ProcessInfo.processInfo.processIdentifier),
        onTapLost: @escaping @Sendable () -> Void
    ) {
        self.state = state
        self.handle = handle
        self.hidMonitor = hidMonitor
        self.clock = clock
        self.selfProcessID = selfProcessID
        self.onTapLost = onTapLost
    }

    func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout {
            resetPressedState()
            if let tap = handle.currentTap() {
                CGEvent.tapEnable(tap: tap, enable: true)
                if !CGEvent.tapIsEnabled(tap: tap) {
                    onTapLost()
                }
            }
            return Unmanaged.passUnretained(event)
        }

        if type == .tapDisabledByUserInput {
            resetPressedState()
            return Unmanaged.passUnretained(event)
        }

        // Ignore Dictate's own synthetic paste events so mid-session pastes never cancel a held shortcut.
        if event.getIntegerValueField(.eventSourceUserData) == PasteboardTextInserter.syntheticEventUserData
            || event.getIntegerValueField(.eventSourceUnixProcessID) == selfProcessID
        {
            return Unmanaged.passUnretained(event)
        }

        if IsSecureEventInputEnabled() {
            resetPressedState()
            return Unmanaged.passUnretained(event)
        }

        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let isAutorepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let timestamp = clock.now()
        let rawModifiers = CGEventShortcutMonitor.keyModifiers(from: event.flags)

        let eventKind: RawKeyboardEventKind
        switch type {
        case .keyDown:
            eventKind = .keyDown(isAutorepeat: isAutorepeat)
        case .keyUp:
            eventKind = .keyUp
        case .flagsChanged:
            eventKind = .flagsChanged
        default:
            return Unmanaged.passUnretained(event)
        }

        let needsKeyboardID = state.withLock { current -> Bool in
            guard !current.isSuspended, current.onEvent != nil else {
                return false
            }
            return current.matcher.needsKeyboardID(
                forKind: eventKind,
                keyCode: keyCode,
                rawModifiers: rawModifiers
            )
        }

        let keyboardID: String?
        if needsKeyboardID {
            let isDown: Bool
            switch type {
            case .keyDown:
                isDown = true
            case .keyUp:
                isDown = false
            case .flagsChanged:
                isDown = CGEventShortcutMonitor.isModifierKeyDown(keyCode: keyCode, flags: event.flags)
            default:
                isDown = false
            }
            let isHardwareEvent = event.getIntegerValueField(.eventSourceUnixProcessID) == 0
            // Match KeyboardHIDMonitor's CLOCK_UPTIME_RAW nanosecond domain rather than raw CGEventTimestamp ticks.
            let nowNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            keyboardID = hidMonitor.resolveKeyboardID(
                forKeyCode: keyCode,
                isDown: isDown,
                isAutorepeat: isAutorepeat,
                eventTimestampNs: nowNs,
                allowShortWait: isHardwareEvent && !isAutorepeat
            )
        } else {
            keyboardID = nil
        }

        let rawEvent = RawKeyboardEvent(
            kind: eventKind,
            keyCode: keyCode,
            rawModifiers: rawModifiers,
            timestamp: timestamp,
            keyboardID: keyboardID
        )

        let decision: (result: ShortcutMatchResult, handler: (@Sendable (ShortcutInputEvent) -> Void)?) =
            state.withLock { current in
                guard !current.isSuspended, let onEvent = current.onEvent else {
                    return (.none, nil)
                }
                return (current.matcher.process(rawEvent), onEvent)
            }

        if let emittedEvent = decision.result.emittedEvent, let handler = decision.handler {
            handler(emittedEvent)
        }

        return decision.result.shouldSwallow ? nil : Unmanaged.passUnretained(event)
    }

    private func resetPressedState() {
        state.withLock { current in
            current.matcher.resetPressedState()
        }
        hidMonitor.resetState()
    }
}

/// Manages a `CGEventTap` on the main run loop and an on-demand `IOHIDManager` for per-keyboard bindings.
/// Re-attempts attachment automatically if Accessibility or Input Monitoring permission is granted after launch.
public final class CGEventShortcutMonitor: ShortcutListening, Sendable {
    private let state = OSAllocatedUnfairLock<ShortcutTapState>(initialState: ShortcutTapState())
    private let handle = EventTapHandle()
    private let hidMonitor = KeyboardHIDMonitor()
    private let clock = SystemDictationClock()
    private let retryTaskLock = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)

    public init() {}

    deinit {
        retryTaskLock.withLock { task in
            task?.cancel()
            task = nil
        }
        hidMonitor.stop()
        handle.invalidate()
    }

    public func start(
        bindings: [ShortcutBinding],
        onEvent: @escaping @Sendable (ShortcutInputEvent) -> Void
    ) async {
        let hidActive = configureHIDMonitor(for: bindings)
        state.withLock { current in
            current.hasStarted = true
            current.onEvent = onEvent
            current.matcher.update(bindings: bindings, keyboardIdentificationEnabled: hidActive)
        }
        await MainActor.run {
            self.installOrScheduleRetry()
        }
    }

    public func updateBindings(_ bindings: [ShortcutBinding]) async {
        let isStarted = state.withLock { $0.hasStarted }
        let hidActive = isStarted ? configureHIDMonitor(for: bindings) : false
        state.withLock { current in
            current.matcher.update(bindings: bindings, keyboardIdentificationEnabled: hidActive)
        }
        guard isStarted else {
            return
        }
        await MainActor.run {
            self.installOrScheduleRetry()
        }
    }

    public func availableKeyboards() async -> [KeyboardDevice] {
        KeyboardDiscoveryService.connectedKeyboards()
    }

    public func setSuspended(_ suspended: Bool) async {
        state.withLock { current in
            current.isSuspended = suspended
            if suspended {
                current.matcher.resetPressedState()
            }
        }
        if suspended {
            hidMonitor.resetState()
        }
    }

    public func stop() async {
        cancelRetryTask()
        hidMonitor.stop()
        await MainActor.run {
            self.handle.invalidate()
        }
        state.withLock { current in
            current.hasStarted = false
            current.onEvent = nil
            current.matcher.update(bindings: current.matcher.bindings, keyboardIdentificationEnabled: false)
        }
    }

    private func configureHIDMonitor(for bindings: [ShortcutBinding]) -> Bool {
        let hasSpecificBindings = bindings.contains { $0.scope.isSpecific }
        guard hasSpecificBindings else {
            hidMonitor.stop()
            return false
        }
        return hidMonitor.startIfAuthorized()
    }

    @MainActor
    private func installOrScheduleRetry() {
        let tapReady = installTap()
        let hidReady = refreshHIDAttachment()
        if tapReady, hidReady {
            cancelRetryTask()
            return
        }

        // Poll lightly until the user grants Accessibility or Input Monitoring in System Settings.
        let alreadyRunning = retryTaskLock.withLock { $0 != nil }
        guard !alreadyRunning else {
            return
        }
        let task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled else {
                    return
                }
                let currentTapReady = self.installTap()
                let currentHIDReady = self.refreshHIDAttachment()
                if currentTapReady, currentHIDReady {
                    self.cancelRetryTask()
                    return
                }
            }
        }
        retryTaskLock.withLock { $0 = task }
    }

    private func refreshHIDAttachment() -> Bool {
        let bindings = state.withLock { $0.matcher.bindings }
        let needsHID = bindings.contains { $0.scope.isSpecific }
        guard needsHID else {
            hidMonitor.stop()
            state.withLock { $0.matcher.setKeyboardIdentificationEnabled(false) }
            return true
        }
        let started = hidMonitor.startIfAuthorized()
        state.withLock { $0.matcher.setKeyboardIdentificationEnabled(started) }
        return started
    }

    @MainActor
    private func installTap() -> Bool {
        guard !handle.isInstalled else {
            return true
        }

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)

        let box = TapCallbackBox(
            state: state,
            handle: handle,
            hidMonitor: hidMonitor,
            clock: clock,
            onTapLost: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handle.invalidate()
                    self?.installOrScheduleRetry()
                }
            }
        )
        let retained = Unmanaged.passRetained(box)

        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: { _, type, event, userInfo in
                    guard let userInfo else {
                        return Unmanaged.passUnretained(event)
                    }
                    let context = Unmanaged<TapCallbackBox>.fromOpaque(userInfo).takeUnretainedValue()
                    return context.handleEvent(type: type, event: event)
                },
                userInfo: retained.toOpaque()
            )
        else {
            retained.release()
            return false
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            retained.release()
            return false
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        handle.store(tap: tap, source: source, retainedContext: retained)
        return true
    }

    private func cancelRetryTask() {
        retryTaskLock.withLock { task in
            task?.cancel()
            task = nil
        }
    }

    public static func keyModifiers(from flags: CGEventFlags) -> KeyModifiers {
        var result: KeyModifiers = []
        if flags.contains(.maskControl) {
            result.insert(.control)
        }
        if flags.contains(.maskAlternate) {
            result.insert(.option)
        }
        if flags.contains(.maskShift) {
            result.insert(.shift)
        }
        if flags.contains(.maskCommand) {
            result.insert(.command)
        }
        if flags.contains(.maskSecondaryFn) {
            result.insert(.function)
        }
        return result
    }

    /// Checks device-dependent modifier bits from `IOLLEvent.h`, falling back to the generic flag when
    /// an external keyboard driver omits side-specific modifier masks.
    static func isModifierKeyDown(keyCode: UInt16, flags: CGEventFlags) -> Bool {
        switch Int(keyCode) {
        case kVK_Control:
            return isSidedModifierDown(
                flags: flags,
                sideMask: UInt64(NX_DEVICELCTLKEYMASK),
                oppositeMask: UInt64(NX_DEVICERCTLKEYMASK),
                genericFlag: .maskControl
            )
        case kVK_RightControl:
            return isSidedModifierDown(
                flags: flags,
                sideMask: UInt64(NX_DEVICERCTLKEYMASK),
                oppositeMask: UInt64(NX_DEVICELCTLKEYMASK),
                genericFlag: .maskControl
            )
        case kVK_Shift:
            return isSidedModifierDown(
                flags: flags,
                sideMask: UInt64(NX_DEVICELSHIFTKEYMASK),
                oppositeMask: UInt64(NX_DEVICERSHIFTKEYMASK),
                genericFlag: .maskShift
            )
        case kVK_RightShift:
            return isSidedModifierDown(
                flags: flags,
                sideMask: UInt64(NX_DEVICERSHIFTKEYMASK),
                oppositeMask: UInt64(NX_DEVICELSHIFTKEYMASK),
                genericFlag: .maskShift
            )
        case kVK_Command:
            return isSidedModifierDown(
                flags: flags,
                sideMask: UInt64(NX_DEVICELCMDKEYMASK),
                oppositeMask: UInt64(NX_DEVICERCMDKEYMASK),
                genericFlag: .maskCommand
            )
        case kVK_RightCommand:
            return isSidedModifierDown(
                flags: flags,
                sideMask: UInt64(NX_DEVICERCMDKEYMASK),
                oppositeMask: UInt64(NX_DEVICELCMDKEYMASK),
                genericFlag: .maskCommand
            )
        case kVK_Option:
            return isSidedModifierDown(
                flags: flags,
                sideMask: UInt64(NX_DEVICELALTKEYMASK),
                oppositeMask: UInt64(NX_DEVICERALTKEYMASK),
                genericFlag: .maskAlternate
            )
        case kVK_RightOption:
            return isSidedModifierDown(
                flags: flags,
                sideMask: UInt64(NX_DEVICERALTKEYMASK),
                oppositeMask: UInt64(NX_DEVICELALTKEYMASK),
                genericFlag: .maskAlternate
            )
        case kVK_Function:
            return flags.contains(.maskSecondaryFn)
        case kVK_CapsLock:
            return flags.contains(.maskAlphaShift)
        default:
            if let kind = ModifierKeyKind.from(keyCode: keyCode) {
                return keyModifiers(from: flags).contains(kind.modifierFlag)
            }
            return false
        }
    }

    private static func isSidedModifierDown(
        flags: CGEventFlags,
        sideMask: UInt64,
        oppositeMask: UInt64,
        genericFlag: CGEventFlags
    ) -> Bool {
        let raw = flags.rawValue
        if (raw & sideMask) != 0 {
            return true
        }
        if (raw & oppositeMask) != 0 {
            return false
        }
        return flags.contains(genericFlag)
    }
}
