import Foundation

public enum TextInsertionOutcome: Equatable, Sendable {
    case pasted
    case copiedToClipboardFallback
    case blockedBySecureInput
    case skippedEmpty
}

public protocol TextInserting: Sendable {
    func insert(text: String) async -> TextInsertionOutcome
    func copyToClipboard(text: String) async
}
