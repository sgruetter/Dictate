import Foundation

public protocol ShortcutListening: Sendable {
    func start(
        shortcut: ShortcutDescriptor,
        onEvent: @escaping @Sendable (ShortcutInputEvent) -> Void
    ) async
    func updateShortcut(_ shortcut: ShortcutDescriptor) async
    func setSuspended(_ suspended: Bool) async
    func stop() async
}
