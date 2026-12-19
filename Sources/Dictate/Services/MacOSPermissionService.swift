import AVFoundation
import AppKit
import ApplicationServices
import DictateCore
import Foundation
import IOKit.hidsystem

@MainActor
public final class MacOSPermissionService: PermissionChecking {
    public init() {}

    public func currentPermissions() async -> PermissionSnapshot {
        let micState: PermissionState
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            micState = .granted
        case .denied, .restricted:
            micState = .denied
        case .notDetermined:
            micState = .notDetermined
        @unknown default:
            micState = .notDetermined
        }
        return PermissionSnapshot(
            microphone: micState,
            accessibilityGranted: AXIsProcessTrusted(),
            inputMonitoringGranted: IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
        )
    }

    public func requestMicrophonePermission() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    public func requestAccessibilityPermission() async -> Bool {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: kCFBooleanTrue] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    public func requestInputMonitoringPermission() async -> Bool {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    public func openMicrophoneSettings() async {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    public func openAccessibilitySettings() async {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    public func openInputMonitoringSettings() async {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
        else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
