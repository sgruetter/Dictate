import Carbon.HIToolbox
import Darwin
import DictateCore
import Foundation
import IOKit
import IOKit.hid
import IOKit.hidsystem
import os

enum KeyboardDiscoveryService {
    /// Enumerates connected HID keyboard interfaces via IORegistry without prompting for Input Monitoring.
    static func connectedKeyboards() -> [KeyboardDevice] {
        guard let matching = IOServiceMatching("IOHIDDevice") else {
            return []
        }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var byID: [String: KeyboardDevice] = [:]
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else {
                break
            }
            defer { IOObjectRelease(service) }

            let usagePage = intProperty(kIOHIDPrimaryUsagePageKey, on: service)
            let usage = intProperty(kIOHIDPrimaryUsageKey, on: service)
            guard usagePage == kHIDPage_GenericDesktop, usage == kHIDUsage_GD_Keyboard else {
                continue
            }

            let isBuiltIn = boolProperty(kIOHIDBuiltInKey, on: service) ?? false
            let name = stringProperty(kIOHIDProductKey, on: service) ?? ""
            let vendorID = intProperty(kIOHIDVendorIDKey, on: service)
            let productID = intProperty(kIOHIDProductIDKey, on: service)
            let serialNumber = stringProperty(kIOHIDSerialNumberKey, on: service)
            let transport = stringProperty(kIOHIDTransportKey, on: service)

            let device = KeyboardDevice(
                name: name,
                isBuiltIn: isBuiltIn,
                vendorID: vendorID,
                productID: productID,
                serialNumber: serialNumber,
                transport: transport
            )
            if byID[device.id] == nil {
                byID[device.id] = device
            }
        }

        return byID.values.sorted { lhs, rhs in
            if lhs.isBuiltIn != rhs.isBuiltIn {
                return lhs.isBuiltIn
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    static func keyboardDevice(from hidDevice: IOHIDDevice) -> KeyboardDevice {
        let isBuiltIn =
            (IOHIDDeviceGetProperty(hidDevice, kIOHIDBuiltInKey as CFString) as? NSNumber)?.boolValue ?? false
        let name = IOHIDDeviceGetProperty(hidDevice, kIOHIDProductKey as CFString) as? String ?? ""
        let vendorID = (IOHIDDeviceGetProperty(hidDevice, kIOHIDVendorIDKey as CFString) as? NSNumber)?.intValue
        let productID = (IOHIDDeviceGetProperty(hidDevice, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue
        let serialNumber = IOHIDDeviceGetProperty(hidDevice, kIOHIDSerialNumberKey as CFString) as? String
        let transport = IOHIDDeviceGetProperty(hidDevice, kIOHIDTransportKey as CFString) as? String
        return KeyboardDevice(
            name: name,
            isBuiltIn: isBuiltIn,
            vendorID: vendorID,
            productID: productID,
            serialNumber: serialNumber,
            transport: transport
        )
    }

    private static func property(_ key: String, on service: io_registry_entry_t) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func stringProperty(_ key: String, on service: io_registry_entry_t) -> String? {
        property(key, on: service) as? String
    }

    private static func intProperty(_ key: String, on service: io_registry_entry_t) -> Int? {
        (property(key, on: service) as? NSNumber)?.intValue
    }

    private static func boolProperty(_ key: String, on service: io_registry_entry_t) -> Bool? {
        (property(key, on: service) as? NSNumber)?.boolValue
    }
}

enum HIDUsageMapper {
    enum Match {
        case ignored
        case key(carbonKeyCode: UInt16?)
    }

    private static let appleVendorTopCasePage: UInt32 = 0x00FF
    private static let appleVendorKeyboardPage: UInt32 = 0xFF00
    private static let appleVendorSecondaryPage: UInt32 = 0xFF01
    private static let appleVendorFnUsage: UInt32 = 0x0003
    private static let consumerGlobeUsage: UInt32 = 0x029D

    /// Classifies USB HID usage page/usage pairs and maps known keys to Carbon virtual key codes.
    static func classify(usagePage: UInt32, usage: UInt32) -> Match {
        if usagePage == UInt32(kHIDPage_KeyboardOrKeypad) {
            // Skip reserved and rollover sentinel usages (0x00-0x03) and out-of-range values.
            guard usage >= 0x04, usage <= 0xE7 else {
                return .ignored
            }
            return .key(carbonKeyCode: keyboardPageKeyCodes[usage])
        }
        if usagePage == UInt32(kHIDPage_Consumer), usage == consumerGlobeUsage {
            return .key(carbonKeyCode: UInt16(kVK_Function))
        }
        if usagePage == appleVendorTopCasePage || usagePage == appleVendorKeyboardPage
            || usagePage == appleVendorSecondaryPage,
            usage == appleVendorFnUsage
        {
            return .key(carbonKeyCode: UInt16(kVK_Function))
        }
        return .ignored
    }

    private static let keyboardPageKeyCodes: [UInt32: UInt16] = [
        0x04: UInt16(kVK_ANSI_A),
        0x05: UInt16(kVK_ANSI_B),
        0x06: UInt16(kVK_ANSI_C),
        0x07: UInt16(kVK_ANSI_D),
        0x08: UInt16(kVK_ANSI_E),
        0x09: UInt16(kVK_ANSI_F),
        0x0A: UInt16(kVK_ANSI_G),
        0x0B: UInt16(kVK_ANSI_H),
        0x0C: UInt16(kVK_ANSI_I),
        0x0D: UInt16(kVK_ANSI_J),
        0x0E: UInt16(kVK_ANSI_K),
        0x0F: UInt16(kVK_ANSI_L),
        0x10: UInt16(kVK_ANSI_M),
        0x11: UInt16(kVK_ANSI_N),
        0x12: UInt16(kVK_ANSI_O),
        0x13: UInt16(kVK_ANSI_P),
        0x14: UInt16(kVK_ANSI_Q),
        0x15: UInt16(kVK_ANSI_R),
        0x16: UInt16(kVK_ANSI_S),
        0x17: UInt16(kVK_ANSI_T),
        0x18: UInt16(kVK_ANSI_U),
        0x19: UInt16(kVK_ANSI_V),
        0x1A: UInt16(kVK_ANSI_W),
        0x1B: UInt16(kVK_ANSI_X),
        0x1C: UInt16(kVK_ANSI_Y),
        0x1D: UInt16(kVK_ANSI_Z),
        0x1E: UInt16(kVK_ANSI_1),
        0x1F: UInt16(kVK_ANSI_2),
        0x20: UInt16(kVK_ANSI_3),
        0x21: UInt16(kVK_ANSI_4),
        0x22: UInt16(kVK_ANSI_5),
        0x23: UInt16(kVK_ANSI_6),
        0x24: UInt16(kVK_ANSI_7),
        0x25: UInt16(kVK_ANSI_8),
        0x26: UInt16(kVK_ANSI_9),
        0x27: UInt16(kVK_ANSI_0),
        0x28: UInt16(kVK_Return),
        0x29: UInt16(kVK_Escape),
        0x2A: UInt16(kVK_Delete),
        0x2B: UInt16(kVK_Tab),
        0x2C: UInt16(kVK_Space),
        0x2D: UInt16(kVK_ANSI_Minus),
        0x2E: UInt16(kVK_ANSI_Equal),
        0x2F: UInt16(kVK_ANSI_LeftBracket),
        0x30: UInt16(kVK_ANSI_RightBracket),
        0x31: UInt16(kVK_ANSI_Backslash),
        0x33: UInt16(kVK_ANSI_Semicolon),
        0x34: UInt16(kVK_ANSI_Quote),
        0x35: UInt16(kVK_ANSI_Grave),
        0x36: UInt16(kVK_ANSI_Comma),
        0x37: UInt16(kVK_ANSI_Period),
        0x38: UInt16(kVK_ANSI_Slash),
        0x39: UInt16(kVK_CapsLock),
        0x3A: UInt16(kVK_F1),
        0x3B: UInt16(kVK_F2),
        0x3C: UInt16(kVK_F3),
        0x3D: UInt16(kVK_F4),
        0x3E: UInt16(kVK_F5),
        0x3F: UInt16(kVK_F6),
        0x40: UInt16(kVK_F7),
        0x41: UInt16(kVK_F8),
        0x42: UInt16(kVK_F9),
        0x43: UInt16(kVK_F10),
        0x44: UInt16(kVK_F11),
        0x45: UInt16(kVK_F12),
        0x49: UInt16(kVK_Help),
        0x4A: UInt16(kVK_Home),
        0x4B: UInt16(kVK_PageUp),
        0x4C: UInt16(kVK_ForwardDelete),
        0x4D: UInt16(kVK_End),
        0x4E: UInt16(kVK_PageDown),
        0x4F: UInt16(kVK_RightArrow),
        0x50: UInt16(kVK_LeftArrow),
        0x51: UInt16(kVK_DownArrow),
        0x52: UInt16(kVK_UpArrow),
        0x53: UInt16(kVK_ANSI_KeypadClear),
        0x54: UInt16(kVK_ANSI_KeypadDivide),
        0x55: UInt16(kVK_ANSI_KeypadMultiply),
        0x56: UInt16(kVK_ANSI_KeypadMinus),
        0x57: UInt16(kVK_ANSI_KeypadPlus),
        0x58: UInt16(kVK_ANSI_KeypadEnter),
        0x59: UInt16(kVK_ANSI_Keypad1),
        0x5A: UInt16(kVK_ANSI_Keypad2),
        0x5B: UInt16(kVK_ANSI_Keypad3),
        0x5C: UInt16(kVK_ANSI_Keypad4),
        0x5D: UInt16(kVK_ANSI_Keypad5),
        0x5E: UInt16(kVK_ANSI_Keypad6),
        0x5F: UInt16(kVK_ANSI_Keypad7),
        0x60: UInt16(kVK_ANSI_Keypad8),
        0x61: UInt16(kVK_ANSI_Keypad9),
        0x62: UInt16(kVK_ANSI_Keypad0),
        0x63: UInt16(kVK_ANSI_KeypadDecimal),
        0x64: UInt16(kVK_ISO_Section),
        0x67: UInt16(kVK_ANSI_KeypadEquals),
        0x68: UInt16(kVK_F13),
        0x69: UInt16(kVK_F14),
        0x6A: UInt16(kVK_F15),
        0x6B: UInt16(kVK_F16),
        0x6C: UInt16(kVK_F17),
        0x6D: UInt16(kVK_F18),
        0x6E: UInt16(kVK_F19),
        0x6F: UInt16(kVK_F20),
        0xE0: UInt16(kVK_Control),
        0xE1: UInt16(kVK_Shift),
        0xE2: UInt16(kVK_Option),
        0xE3: UInt16(kVK_Command),
        0xE4: UInt16(kVK_RightControl),
        0xE5: UInt16(kVK_RightShift),
        0xE6: UInt16(kVK_RightOption),
        0xE7: UInt16(kVK_RightCommand),
    ]
}

/// Synchronizes `HIDKeyCorrelator` between the dedicated HID run-loop thread and the `CGEventTap` callback.
private final class CorrelatorBox: @unchecked Sendable {
    private let condition = NSCondition()
    private var correlator = HIDKeyCorrelator()

    func record(_ transition: HIDKeyTransition) {
        condition.lock()
        correlator.record(transition)
        condition.broadcast()
        condition.unlock()
    }

    func resolve(
        forKeyCode keyCode: UInt16,
        isDown: Bool,
        isAutorepeat: Bool,
        timestampNs: UInt64,
        allowShortWait: Bool
    ) -> String? {
        condition.lock()
        defer { condition.unlock() }

        if let matched = correlator.resolveKeyboardID(
            forKeyCode: keyCode,
            isDown: isDown,
            isAutorepeat: isAutorepeat,
            timestampNs: timestampNs
        ) {
            return matched
        }

        guard allowShortWait, !isAutorepeat else {
            return nil
        }

        // Wait briefly if CGEventTap woke ahead of the dedicated HID run loop on a physical keypress.
        let deadline = Date().addingTimeInterval(0.015)
        while condition.wait(until: deadline) {
            if let matched = correlator.resolveKeyboardID(
                forKeyCode: keyCode,
                isDown: isDown,
                isAutorepeat: false,
                timestampNs: timestampNs
            ) {
                return matched
            }
        }

        return correlator.resolveKeyboardID(
            forKeyCode: keyCode,
            isDown: isDown,
            isAutorepeat: false,
            timestampNs: timestampNs
        )
    }

    func reset() {
        condition.lock()
        correlator.reset()
        condition.unlock()
    }
}

/// Owns the per-device `KeyboardDevice` cache and feeds HID transitions into `CorrelatorBox`.
/// All callback methods execute exclusively on the dedicated HID run-loop thread.
private final class HIDCallbackBox: @unchecked Sendable {
    private let correlator: CorrelatorBox
    private var deviceIDCache: [ObjectIdentifier: String] = [:]

    init(correlator: CorrelatorBox) {
        self.correlator = correlator
    }

    func registerDevice(_ device: IOHIDDevice) {
        let key = ObjectIdentifier(device)
        deviceIDCache[key] = KeyboardDiscoveryService.keyboardDevice(from: device).id
    }

    func unregisterDevice(_ device: IOHIDDevice) {
        deviceIDCache.removeValue(forKey: ObjectIdentifier(device))
    }

    func handleInputValue(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let usagePage = IOHIDElementGetUsagePage(element)
        let usage = IOHIDElementGetUsage(element)
        guard case .key(let keyCode) = HIDUsageMapper.classify(usagePage: usagePage, usage: usage) else {
            return
        }

        let device = IOHIDElementGetDevice(element)
        let cacheKey = ObjectIdentifier(device)
        let keyboardID: String
        if let cached = deviceIDCache[cacheKey] {
            keyboardID = cached
        } else {
            let resolved = KeyboardDiscoveryService.keyboardDevice(from: device).id
            deviceIDCache[cacheKey] = resolved
            keyboardID = resolved
        }

        let isDown = IOHIDValueGetIntegerValue(value) != 0
        // Stamp with CLOCK_UPTIME_RAW so HID and CGEventTap share an identical nanosecond clock domain.
        let timestampNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        correlator.record(
            HIDKeyTransition(
                keyboardID: keyboardID,
                keyCode: keyCode,
                isDown: isDown,
                timestampNs: timestampNs
            )
        )
    }
}

/// Transfers owned CoreFoundation HID pointers into the dedicated run-loop thread once at startup.
private struct HIDThreadTransfer: @unchecked Sendable {
    let manager: Unmanaged<IOHIDManager>
    let callbackBox: Unmanaged<HIDCallbackBox>
}

/// Lock-protected runner for `IOHIDManager` on a dedicated `.userInteractive` run-loop thread.
/// Teardown stops the run loop so callbacks unregister and release context on the HID thread itself.
final class KeyboardHIDMonitor: @unchecked Sendable {
    private static let logger = Logger(subsystem: "dev.rene.dictate", category: "shortcuts")

    private let lock = OSAllocatedUnfairLock()
    private let correlator = CorrelatorBox()
    private var runLoop: CFRunLoop?
    private var isStarting = false

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return runLoop != nil
    }

    deinit {
        stop()
    }

    /// Starts HID observation only when macOS Input Monitoring permission is already granted.
    @discardableResult
    func startIfAuthorized() -> Bool {
        guard IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted else {
            stop()
            return false
        }

        lock.lock()
        if runLoop != nil {
            lock.unlock()
            return true
        }
        if isStarting {
            lock.unlock()
            return false
        }
        isStarting = true
        lock.unlock()

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        // Match standard keyboards (which also expose Consumer Globe on Apple Silicon) plus Apple Top Case Fn.
        // Avoid matching 0xFF00/0x0003 (built-in accelerometer) or standalone Consumer devices (headsets).
        let matchingCriteria: [[String: Int]] = [
            [
                kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
                kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
            ],
            [
                kIOHIDDeviceUsagePageKey: 0x00FF,
                kIOHIDDeviceUsageKey: 0x0003,
            ],
        ]
        IOHIDManagerSetDeviceMatchingMultiple(manager, matchingCriteria as CFArray)
        IOHIDManagerSetInputValueMatching(manager, nil)

        let callbackBox = HIDCallbackBox(correlator: correlator)
        let retainedBox = Unmanaged.passRetained(callbackBox)
        let contextPointer = retainedBox.toOpaque()

        IOHIDManagerRegisterDeviceMatchingCallback(
            manager,
            { context, _, _, device in
                guard let context else {
                    return
                }
                Unmanaged<HIDCallbackBox>.fromOpaque(context).takeUnretainedValue().registerDevice(device)
            },
            contextPointer
        )
        IOHIDManagerRegisterDeviceRemovalCallback(
            manager,
            { context, _, _, device in
                guard let context else {
                    return
                }
                Unmanaged<HIDCallbackBox>.fromOpaque(context).takeUnretainedValue().unregisterDevice(device)
            },
            contextPointer
        )
        IOHIDManagerRegisterInputValueCallback(
            manager,
            { context, _, _, value in
                guard let context else {
                    return
                }
                Unmanaged<HIDCallbackBox>.fromOpaque(context).takeUnretainedValue().handleInputValue(value)
            },
            contextPointer
        )

        let readySemaphore = DispatchSemaphore(value: 0)
        let transfer = HIDThreadTransfer(
            manager: Unmanaged.passRetained(manager),
            callbackBox: retainedBox
        )

        let thread = Thread { [weak self] in
            let managerRef = transfer.manager.takeRetainedValue()
            guard let currentRunLoop = CFRunLoopGetCurrent() else {
                if let self {
                    self.lock.lock()
                    self.isStarting = false
                    self.lock.unlock()
                }
                IOHIDManagerRegisterInputValueCallback(managerRef, nil, nil)
                IOHIDManagerRegisterDeviceMatchingCallback(managerRef, nil, nil)
                IOHIDManagerRegisterDeviceRemovalCallback(managerRef, nil, nil)
                transfer.callbackBox.release()
                readySemaphore.signal()
                return
            }

            // Schedule on the HID run loop before opening so initial device matching and input values attach cleanly.
            IOHIDManagerScheduleWithRunLoop(managerRef, currentRunLoop, CFRunLoopMode.defaultMode.rawValue)
            let openResult = IOHIDManagerOpen(managerRef, IOOptionBits(kIOHIDOptionsTypeNone))
            guard openResult == kIOReturnSuccess else {
                Self.logger.error("IOHIDManagerOpen failed with IOReturn \(openResult, privacy: .public)")
                if let self {
                    self.lock.lock()
                    self.isStarting = false
                    self.lock.unlock()
                }
                IOHIDManagerRegisterInputValueCallback(managerRef, nil, nil)
                IOHIDManagerRegisterDeviceMatchingCallback(managerRef, nil, nil)
                IOHIDManagerRegisterDeviceRemovalCallback(managerRef, nil, nil)
                IOHIDManagerUnscheduleFromRunLoop(managerRef, currentRunLoop, CFRunLoopMode.defaultMode.rawValue)
                transfer.callbackBox.release()
                readySemaphore.signal()
                return
            }

            if let attachedDevices = IOHIDManagerCopyDevices(managerRef) as? Set<IOHIDDevice> {
                let box = transfer.callbackBox.takeUnretainedValue()
                for device in attachedDevices {
                    box.registerDevice(device)
                }
                Self.logger.info(
                    "KeyboardHIDMonitor attached to \(attachedDevices.count, privacy: .public) HID devices")
            }

            var shouldRun = false
            if let self {
                self.lock.lock()
                self.isStarting = false
                if self.runLoop == nil {
                    self.runLoop = currentRunLoop
                    shouldRun = true
                }
                self.lock.unlock()
            }
            readySemaphore.signal()

            if shouldRun {
                CFRunLoopRun()
            }

            IOHIDManagerRegisterInputValueCallback(managerRef, nil, nil)
            IOHIDManagerRegisterDeviceMatchingCallback(managerRef, nil, nil)
            IOHIDManagerRegisterDeviceRemovalCallback(managerRef, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(managerRef, currentRunLoop, CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerClose(managerRef, IOOptionBits(kIOHIDOptionsTypeNone))
            transfer.callbackBox.release()
        }
        thread.name = "dev.rene.dictate.hid-monitor"
        thread.qualityOfService = QualityOfService.userInteractive
        thread.start()
        readySemaphore.wait()
        return isRunning
    }

    func stop() {
        lock.lock()
        let takenRunLoop = runLoop
        runLoop = nil
        lock.unlock()

        if let takenRunLoop {
            CFRunLoopStop(takenRunLoop)
            CFRunLoopWakeUp(takenRunLoop)
        }
        correlator.reset()
    }

    func resetState() {
        correlator.reset()
    }

    func resolveKeyboardID(
        forKeyCode keyCode: UInt16,
        isDown: Bool,
        isAutorepeat: Bool,
        eventTimestampNs: UInt64,
        allowShortWait: Bool
    ) -> String? {
        guard isRunning else {
            return nil
        }
        return correlator.resolve(
            forKeyCode: keyCode,
            isDown: isDown,
            isAutorepeat: isAutorepeat,
            timestampNs: eventTimestampNs,
            allowShortWait: allowShortWait
        )
    }
}
