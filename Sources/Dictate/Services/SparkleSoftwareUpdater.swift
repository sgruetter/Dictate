import AppKit
import DictateCore
import Foundation
import Sparkle

@MainActor
public final class SparkleSoftwareUpdater: NSObject, SoftwareUpdating, SPUUpdaterDelegate,
    SPUStandardUserDriverDelegate
{
    private var controller: SPUStandardUpdaterController?
    private var availableUpdateVersion: String?
    private var onStateChange: (@Sendable (SoftwareUpdateCapabilities) -> Void)?

    public init(bundle: Bundle = .main) {
        super.init()
        guard Self.isBundleConfiguredForSparkle(bundle) else {
            return
        }
        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: self
        )
        if controller.updater.automaticallyDownloadsUpdates != controller.updater.automaticallyChecksForUpdates {
            controller.updater.automaticallyDownloadsUpdates = controller.updater.automaticallyChecksForUpdates
        }
        self.controller = controller
    }

    public func start(onStateChange: @escaping @Sendable (SoftwareUpdateCapabilities) -> Void) async {
        self.onStateChange = onStateChange
        notifyStateChange()
    }

    public func capabilities() async -> SoftwareUpdateCapabilities {
        currentCapabilities()
    }

    public func checkForUpdates() async {
        guard let controller else {
            return
        }
        NSApplication.shared.unhide(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
        notifyStateChange()
    }

    public func probeForUpdatesInBackground() async {
        guard let updater = controller?.updater, updater.canCheckForUpdates, !updater.sessionInProgress else {
            return
        }
        updater.checkForUpdateInformation()
    }

    public func setAutomaticallyUpdates(_ enabled: Bool) async {
        guard let updater = controller?.updater else {
            return
        }
        updater.automaticallyChecksForUpdates = enabled
        updater.automaticallyDownloadsUpdates = enabled
        if !enabled {
            availableUpdateVersion = nil
        }
        notifyStateChange()
    }

    public func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        _ = updater
        availableUpdateVersion = item.displayVersionString
        notifyStateChange()
    }

    public func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        _ = updater
        _ = error
        availableUpdateVersion = nil
        notifyStateChange()
    }

    public func updater(
        _ updater: SPUUpdater,
        didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
        error: (any Error)?
    ) {
        _ = updater
        _ = updateCheck
        _ = error
        notifyStateChange()
    }

    nonisolated public var supportsGentleScheduledUpdateReminders: Bool {
        true
    }

    nonisolated public func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        _ = update
        _ = immediateFocus
        return false
    }

    nonisolated public func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        _ = handleShowingUpdate
        _ = state
        let version = update.displayVersionString
        Task { @MainActor [weak self] in
            self?.availableUpdateVersion = version
            self?.notifyStateChange()
        }
    }

    private func currentCapabilities() -> SoftwareUpdateCapabilities {
        guard let updater = controller?.updater else {
            return SoftwareUpdateCapabilities()
        }
        return SoftwareUpdateCapabilities(
            isConfigured: true,
            canCheckForUpdates: updater.canCheckForUpdates,
            automaticallyUpdates: updater.automaticallyChecksForUpdates,
            availableUpdateVersion: availableUpdateVersion,
            lastCheckDate: updater.lastUpdateCheckDate
        )
    }

    private func notifyStateChange() {
        onStateChange?(currentCapabilities())
    }

    /// Prevents Sparkle from starting or showing configuration alerts when running outside an `.app` bundle
    /// or before a valid 32-byte Ed25519 `SUPublicEDKey` is set in `Info.plist`.
    private static func isBundleConfiguredForSparkle(_ bundle: Bundle) -> Bool {
        guard bundle.bundleURL.pathExtension == "app" else {
            return false
        }
        guard
            let feedString = bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String,
            let feedURL = URL(string: feedString.trimmingCharacters(in: .whitespacesAndNewlines)),
            feedURL.scheme?.lowercased() == "https",
            feedURL.host != nil
        else {
            return false
        }
        guard
            let rawPublicKey = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
            let keyData = Data(base64Encoded: rawPublicKey.trimmingCharacters(in: .whitespacesAndNewlines)),
            keyData.count == 32
        else {
            return false
        }
        return true
    }
}
