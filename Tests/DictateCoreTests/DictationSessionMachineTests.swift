import DictateCore
import Testing

@Suite("DictationSessionMachine")
struct DictationSessionMachineTests {
    @Test("Starts from idle and increments run token")
    func startsFromIdle() {
        var state = DictationSessionState.initial
        #expect(state.apply(.start) == true)
        #expect(state.phase == .starting)
        #expect(state.run == 1)
        #expect(state.activeSessionID == 1)
    }

    @Test("Stop while starting preserves active session for clean finish")
    func stopWhileStartingPreservesSession() {
        var state = DictationSessionState.initial
        state.apply(.start)
        let originalRun = state.run

        #expect(state.apply(.stop) == true)
        #expect(state.phase == .stopping)
        #expect(state.run == originalRun)
        #expect(state.activeSessionID == originalRun)
        #expect(state.apply(.captureReady) == false)
    }

    @Test("Cancel bumps run token and drops active session")
    func cancelDropsSessionAndBumpsRun() {
        var state = DictationSessionState.initial
        state.apply(.start)
        state.apply(.captureReady)
        let listeningRun = state.run

        #expect(state.apply(.cancel) == true)
        #expect(state.phase == .idle)
        #expect(state.activeSessionID == nil)
        #expect(state.run > listeningRun)
    }

    @Test("Error phase allows retry into stopping or fresh start")
    func errorPhaseSupportsRetryAndNewStart() {
        var state = DictationSessionState.initial
        state.apply(.start)
        state.apply(.fail("Model crashed"))
        #expect(state.phase == .error("Model crashed"))
        #expect(state.activeSessionID == nil)

        var retried = state
        #expect(retried.apply(.retry) == true)
        #expect(retried.phase == .stopping)
        #expect(retried.activeSessionID == retried.run)

        var restarted = state
        #expect(restarted.apply(.start) == true)
        #expect(restarted.phase == .starting)
        #expect(restarted.activeSessionID == restarted.run)
    }

    @Test("Rejects duplicate start while starting or listening, and allows starting a new run while stopping")
    func startDuringActiveAndStoppingPhases() {
        var state = DictationSessionState.initial
        state.apply(.start)
        #expect(state.apply(.start) == false)

        state.apply(.captureReady)
        #expect(state.apply(.start) == false)

        state.apply(.stop)
        let stoppingRun = state.run
        #expect(state.phase == .stopping)
        #expect(state.phase.canStart == true)
        #expect(state.apply(.start) == true)
        #expect(state.phase == .starting)
        #expect(state.run > stoppingRun)
        #expect(state.activeSessionID == state.run)
    }
}
