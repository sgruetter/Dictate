import Foundation

public protocol ShortcutListening: Sendable {
    func start(
        bindings: [ShortcutBinding],
        onEvent: @escaping @Sendable (ShortcutInputEvent) -> Void
    ) async
    func updateBindings(_ bindings: [ShortcutBinding]) async
    func availableKeyboards() async -> [KeyboardDevice]
    func setSuspended(_ suspended: Bool) async
    func stop() async
}
