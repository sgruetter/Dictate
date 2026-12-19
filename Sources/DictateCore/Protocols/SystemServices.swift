import Foundation

public enum SoundCue: Equatable, Sendable {
    case start
    case stop
    case cancel
    case error
}

public protocol SoundFeedbackPlaying: Sendable {
    func play(_ cue: SoundCue) async
}

public enum PermissionState: Equatable, Sendable {
    case notDetermined
    case granted
    case denied
}

public struct PermissionSnapshot: Equatable, Sendable {
    public let microphone: PermissionState
    public let accessibilityGranted: Bool
    public let inputMonitoringGranted: Bool

    public init(
        microphone: PermissionState,
        accessibilityGranted: Bool,
        inputMonitoringGranted: Bool = false
    ) {
        self.microphone = microphone
        self.accessibilityGranted = accessibilityGranted
        self.inputMonitoringGranted = inputMonitoringGranted
    }

    public static let unknown = PermissionSnapshot(
        microphone: .notDetermined,
        accessibilityGranted: false,
        inputMonitoringGranted: false
    )
}

public protocol PermissionChecking: Sendable {
    func currentPermissions() async -> PermissionSnapshot
    func requestMicrophonePermission() async -> Bool
    func requestAccessibilityPermission() async -> Bool
    func requestInputMonitoringPermission() async -> Bool
    func openMicrophoneSettings() async
    func openAccessibilitySettings() async
    func openInputMonitoringSettings() async
}

public protocol LaunchAtLoginManaging: Sendable {
    func isEnabled() async -> Bool
    func setEnabled(_ enabled: Bool) async throws
}

public struct UserNotificationMessage: Equatable, Sendable {
    public let identifier: String
    public let title: String
    public let body: String

    public init(identifier: String, title: String, body: String) {
        self.identifier = identifier
        self.title = title
        self.body = body
    }
}

public protocol UserNotifying: Sendable {
    func notify(_ message: UserNotificationMessage) async
}

public struct NoOpUserNotifier: UserNotifying, Sendable {
    public init() {}
    public func notify(_ message: UserNotificationMessage) async {
        _ = message
    }
}
