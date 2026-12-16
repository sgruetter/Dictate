import Foundation

public enum DictationPhase: Equatable, Sendable {
    case idle
    case starting
    case listening
    case stopping
    case error(String)

    public var canStart: Bool {
        switch self {
        case .idle, .error:
            return true
        case .starting, .listening, .stopping:
            return false
        }
    }

    public var isUnderway: Bool {
        switch self {
        case .starting, .listening:
            return true
        case .idle, .stopping, .error:
            return false
        }
    }

    public var isPillVisible: Bool {
        self != .idle
    }
}

public enum DictationSessionEvent: Equatable, Sendable {
    case start
    case captureReady
    case stop
    case finish
    case cancel
    case fail(String)
    case retry
    case dismissError
}

public struct DictationSessionState: Equatable, Sendable {
    public private(set) var phase: DictationPhase
    /// Incremented on every new run or drop so stale async completions can ignore themselves.
    public private(set) var run: UInt64
    public private(set) var activeSessionID: UInt64?

    public init(phase: DictationPhase = .idle, run: UInt64 = 0, activeSessionID: UInt64? = nil) {
        self.phase = phase
        self.run = run
        self.activeSessionID = activeSessionID
    }

    public static let initial = DictationSessionState()

    /// Applies an event and returns `true` when the state changed.
    @discardableResult
    public mutating func apply(_ event: DictationSessionEvent) -> Bool {
        let next = transitioned(by: event)
        guard next != self else {
            return false
        }
        self = next
        return true
    }

    public func transitioned(by event: DictationSessionEvent) -> DictationSessionState {
        switch event {
        case .start:
            guard phase.canStart else {
                return self
            }
            return startingNewRun(in: .starting)

        case .captureReady:
            guard phase == .starting else {
                return self
            }
            return DictationSessionState(phase: .listening, run: run, activeSessionID: activeSessionID)

        case .stop:
            guard phase.isUnderway else {
                return self
            }
            return DictationSessionState(phase: .stopping, run: run, activeSessionID: activeSessionID)

        case .finish:
            guard phase == .stopping else {
                return self
            }
            return droppingSession(into: .idle)

        case .cancel:
            guard activeSessionID != nil || phase != .idle else {
                return self
            }
            return droppingSession(into: .idle)

        case .fail(let message):
            return droppingSession(into: .error(message))

        case .retry:
            guard case .error = phase else {
                return self
            }
            return startingNewRun(in: .stopping)

        case .dismissError:
            guard case .error = phase else {
                return self
            }
            return droppingSession(into: .idle)
        }
    }

    private func startingNewRun(in nextPhase: DictationPhase) -> DictationSessionState {
        let nextRun = run &+ 1
        return DictationSessionState(phase: nextPhase, run: nextRun, activeSessionID: nextRun)
    }

    private func droppingSession(into nextPhase: DictationPhase) -> DictationSessionState {
        let nextRun = run &+ 1
        return DictationSessionState(phase: nextPhase, run: nextRun, activeSessionID: nil)
    }
}
