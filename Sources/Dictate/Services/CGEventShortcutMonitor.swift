import Carbon.HIToolbox
import CoreGraphics
import DictateCore
import Foundation
import os

private struct ShortcutTapState: Sendable {
    var shortcut: ShortcutDescriptor = .defaultShortcut
    var isSuspended = false
    var isSingleModifierPressed = false
    var isComboPressed = false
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
    let clock: SystemDictationClock
    let onTapLost: @Sendable () -> Void

    init(
        state: OSAllocatedUnfairLock<ShortcutTapState>,
        handle: EventTapHandle,
        clock: SystemDictationClock,
        onTapLost: @escaping @Sendable () -> Void
    ) {
        self.state = state
        self.handle = handle
        self.clock = clock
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

        if IsSecureEventInputEnabled() {
            resetPressedState()
            return Unmanaged.passUnretained(event)
        }

        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let isAutorepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let timestamp = clock.now()
        let rawModifiers = CGEventShortcutMonitor.keyModifiers(from: event.flags)
        let modifiers = ShortcutDescriptor.normalizedModifiers(rawModifiers, forKeyCode: keyCode)

        let decision:
            (emittedEvent: ShortcutInputEvent?, shouldSwallow: Bool, handler: (@Sendable (ShortcutInputEvent) -> Void)?) =
                state.withLock { current in
                    guard !current.isSuspended, let onEvent = current.onEvent else {
                        return (nil, false, nil)
                    }

                    if type == .keyDown, keyCode == UInt16(kVK_Escape),
                        modifiers.isEmpty || current.isComboPressed || current.isSingleModifierPressed
                    {
                        current.isSingleModifierPressed = false
                        current.isComboPressed = false
                        return (.escapePressed, false, onEvent)
                    }

                    switch current.shortcut {
                    case .singleModifier(let modifierKind):
                        if type == .flagsChanged {
                            if keyCode == modifierKind.keyCode {
                                let isFlagDown = rawModifiers.contains(modifierKind.modifierFlag)
                                if isFlagDown, !current.isSingleModifierPressed {
                                    if rawModifiers == modifierKind.modifierFlag {
                                        current.isSingleModifierPressed = true
                                        return (.shortcutDown(at: timestamp), false, onEvent)
                                    }
                                } else if !isFlagDown, current.isSingleModifierPressed {
                                    current.isSingleModifierPressed = false
                                    return (.shortcutUp(at: timestamp), false, onEvent)
                                }
                            } else if current.isSingleModifierPressed {
                                current.isSingleModifierPressed = false
                                return (.otherKeyPressed, false, onEvent)
                            }
                        } else if type == .keyDown, current.isSingleModifierPressed {
                            current.isSingleModifierPressed = false
                            return (.otherKeyPressed, false, onEvent)
                        }
                        return (nil, false, onEvent)

                    case .keyCombo(let targetKeyCode, let targetModifiers, _):
                        if type == .keyDown, keyCode == targetKeyCode, modifiers == targetModifiers {
                            if !isAutorepeat, !current.isComboPressed {
                                current.isComboPressed = true
                                return (.shortcutDown(at: timestamp), true, onEvent)
                            }
                            return (nil, true, onEvent)
                        } else if type == .keyUp, current.isComboPressed, keyCode == targetKeyCode {
                            current.isComboPressed = false
                            return (.shortcutUp(at: timestamp), true, onEvent)
                        } else if type == .flagsChanged, current.isComboPressed,
                            !modifiers.isSuperset(of: targetModifiers)
                        {
                            current.isComboPressed = false
                            return (.shortcutUp(at: timestamp), false, onEvent)
                        }
                        return (nil, false, onEvent)
                    }
                }

        if let emittedEvent = decision.emittedEvent, let handler = decision.handler {
            handler(emittedEvent)
        }

        return decision.shouldSwallow ? nil : Unmanaged.passUnretained(event)
    }

    private func resetPressedState() {
        state.withLock { current in
            current.isSingleModifierPressed = false
            current.isComboPressed = false
        }
    }
}

/// Manages a `CGEventTap` on the main run loop; re-attempts attachment automatically if Accessibility
/// permission is granted or restored after launch.
public final class CGEventShortcutMonitor: ShortcutListening, Sendable {
    private let state = OSAllocatedUnfairLock<ShortcutTapState>(initialState: ShortcutTapState())
    private let handle = EventTapHandle()
    private let clock = SystemDictationClock()
    private let retryTaskLock = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)

    public init() {}

    deinit {
        retryTaskLock.withLock { task in
            task?.cancel()
            task = nil
        }
        handle.invalidate()
    }

    public func start(
        shortcut: ShortcutDescriptor,
        onEvent: @escaping @Sendable (ShortcutInputEvent) -> Void
    ) async {
        state.withLock { current in
            current.shortcut = shortcut
            current.onEvent = onEvent
            current.isSingleModifierPressed = false
            current.isComboPressed = false
        }
        await MainActor.run {
            self.installTapOrRetry()
        }
    }

    public func updateShortcut(_ shortcut: ShortcutDescriptor) async {
        state.withLock { current in
            current.shortcut = shortcut
            current.isSingleModifierPressed = false
            current.isComboPressed = false
        }
        await MainActor.run {
            if !self.handle.isInstalled {
                self.installTapOrRetry()
            }
        }
    }

    public func setSuspended(_ suspended: Bool) async {
        state.withLock { current in
            current.isSuspended = suspended
            if suspended {
                current.isSingleModifierPressed = false
                current.isComboPressed = false
            }
        }
    }

    public func stop() async {
        cancelRetryTask()
        await MainActor.run {
            self.handle.invalidate()
        }
        state.withLock { current in
            current.onEvent = nil
            current.isSingleModifierPressed = false
            current.isComboPressed = false
        }
    }

    @MainActor
    private func installTapOrRetry() {
        if installTap() {
            cancelRetryTask()
            return
        }

        // Poll lightly until the user grants Accessibility permission in System Settings.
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
                if self.installTap() {
                    self.cancelRetryTask()
                    return
                }
            }
        }
        retryTaskLock.withLock { $0 = task }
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
            clock: clock,
            onTapLost: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handle.invalidate()
                    self?.installTapOrRetry()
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
}
