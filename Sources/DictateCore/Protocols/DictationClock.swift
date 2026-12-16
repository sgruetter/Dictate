import Foundation

public protocol DictationClock: Sendable {
    func now() -> Duration
    func sleep(for duration: Duration) async throws
}

public struct SystemDictationClock: DictationClock, Sendable {
    private let origin: ContinuousClock.Instant

    public init() {
        self.origin = ContinuousClock.now
    }

    public func now() -> Duration {
        origin.duration(to: ContinuousClock.now)
    }

    public func sleep(for duration: Duration) async throws {
        try await Task.sleep(for: duration)
    }
}
