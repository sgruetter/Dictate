import DictateCore
import Foundation
import UserNotifications

private final class NotificationPresentationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        _ = center
        _ = notification
        return [.banner, .list]
    }
}

/// Posts native macOS banners through `UNUserNotificationCenter` when launched as a `.app` bundle.
@MainActor
public final class MacOSUserNotificationService: UserNotifying {
    private let delegate = NotificationPresentationDelegate()
    private var isConfigured = false

    public init() {}

    public func notify(_ message: UserNotificationMessage) async {
        // UNUserNotificationCenter raises an Objective-C exception when run as an unbundled CLI binary.
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            return
        }

        let center = UNUserNotificationCenter.current()
        if !isConfigured {
            center.delegate = delegate
            isConfigured = true
        }

        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else {
                return
            }
        } else if settings.authorizationStatus == .denied {
            return
        }

        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body

        let request = UNNotificationRequest(
            identifier: message.identifier,
            content: content,
            trigger: nil
        )
        try? await center.add(request)
    }
}
