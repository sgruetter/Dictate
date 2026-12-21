import Foundation

public struct InsertionTargetApp: Equatable, Hashable, Sendable {
    public let processIdentifier: Int32
    public let localizedName: String?

    public init(processIdentifier: Int32, localizedName: String? = nil) {
        self.processIdentifier = processIdentifier
        self.localizedName = localizedName
    }
}

public enum TextInsertionOutcome: Equatable, Sendable {
    case pasted
    case copiedToClipboardFallback
    case blockedBySecureInput
    case targetAppNotFocused
    case accessibilityUnavailable
    case skippedEmpty
}

public protocol TextInserting: Sendable {
    func currentTargetApp() async -> InsertionTargetApp?
    func insert(text: String) async -> TextInsertionOutcome
    func insert(
        text: String,
        requiredTargetApp: InsertionTargetApp?,
        allowClipboardFallback: Bool
    ) async -> TextInsertionOutcome
    func copyToClipboard(text: String) async
}

extension TextInserting {
    public func currentTargetApp() async -> InsertionTargetApp? {
        nil
    }

    public func insert(
        text: String,
        requiredTargetApp: InsertionTargetApp?,
        allowClipboardFallback: Bool
    ) async -> TextInsertionOutcome {
        _ = requiredTargetApp
        _ = allowClipboardFallback
        return await insert(text: text)
    }
}
