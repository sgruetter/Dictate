import DictateCore
import ServiceManagement

@MainActor
public final class LaunchAtLoginService: LaunchAtLoginManaging {
    public init() {}

    public func isEnabled() async -> Bool {
        SMAppService.mainApp.status == .enabled
    }

    public func setEnabled(_ enabled: Bool) async throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try await SMAppService.mainApp.unregister()
        }
    }
}
