import XCTest
@testable import BeanieKitCore

private actor DelayedRunProgress: LiveExecuting {
    let started: XCTestExpectation
    private var executeContinuation: CheckedContinuation<LiveRunResult, Never>?
    private var progressContinuation: CheckedContinuation<LiveRunResult?, Never>?
    private var plan: LivePlan?
    init(started: XCTestExpectation) { self.started = started }
    func execute(plan: LivePlan) async -> LiveRunResult {
        self.plan = plan
        return await withCheckedContinuation { executeContinuation = $0 }
    }
    func progress(plan: LivePlan) async -> LiveRunResult? {
        await withCheckedContinuation { progressContinuation = $0; started.fulfill() }
    }
    func finishExecution() {
        var terminal = LiveRunResult(plan: plan!); terminal.state = "failed"; terminal.error = "Offline terminal result"
        executeContinuation?.resume(returning: terminal); executeContinuation = nil
    }
    func releaseOldProgress() {
        progressContinuation?.resume(returning: LiveRunResult(plan: plan!)); progressContinuation = nil
    }
}

final class TeamRunPresentationTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        return root
    }
    private func result() throws -> LiveRunResult {
        let models = (0..<3).map { TeamModel(provider: .codex, model: "gpt-fixture-\($0)", source: "Offline fixture") }
        let team = try TeamConfiguration.auto(providers: [.codex], catalog: models, size: 3, peerDiscussion: true)
        var session = RoundtableSession(); session.prompt = "Offline presentation test"
        var limits = LiveLimits(); limits.maxCalls = team.callCount
        return LiveRunResult(plan: try LivePlan(session: session, claude: "/usr/bin/false", codex: "/usr/bin/false", limits: limits, team: team))
    }
    private func turn(_ run: LiveRunResult, _ index: Int, state: String = "succeeded", tokens: Int? = 12) -> LiveTurn {
        let team = run.team!, member = team.member(at: index)
        return LiveTurn(provider: member.model.provider.rawValue, role: team.role(at: index), state: state,
            response: state == "succeeded" ? "Fixture reply" : "", tokens: tokens, model: nil, warnings: [], error: nil, requestedModel: member.model.model)
    }
    func testFailedFirstRequestDistinguishesAttemptFromReplyAndUnknownUsage() throws {
        var run = try result(); run.state = "failed"; run.callsStarted = 1; run.usageUnknown = true
        run.turns = [turn(run, 0, state: "failed", tokens: nil)]
        let p = TeamRunPresentation(run)
        XCTAssertEqual(p.title, "Discussion stopped"); XCTAssertFalse(p.isComplete)
        XCTAssertEqual(p.counts, "0 replies received · 1/8 model turns started")
        XCTAssertTrue(p.usage.contains("unknown usage")); XCTAssertTrue(p.usage.contains("charge not reported"))
        XCTAssertEqual(p.steps.map(\.state), [.stopped] + Array(repeating: .notReached, count: 7))
        XCTAssertEqual(p.currentTurn, "Independent proposal 1 · Codex · gpt-fixture-0")
    }
    func testValidLateReplyIsEvidenceAndCannotMakeWholeRunSuccessful() throws {
        var run = try result(); run.state = "failed"; run.callsStarted = 1; run.reportedTokens = 12
        run.turns = [turn(run, 0)]; run.error = "Deadline reached"
        let p = TeamRunPresentation(run)
        XCTAssertFalse(p.isComplete); XCTAssertEqual(p.title, "Discussion stopped")
        XCTAssertEqual(p.counts, "1 reply received · 1/8 model turns started")
        XCTAssertFalse(p.usage.contains("unknown usage")); XCTAssertEqual(p.steps[0].state, .reply)
        XCTAssertTrue(p.steps[0].label.contains("run outcome shown separately"))
        XCTAssertEqual(p.steps[1].state, .notReached)
    }
    func testInFlightUnknownAndCappedStopsNeverReceiveCompleteTitle() throws {
        for state in ["running", "usageLimit", "usageUnknown", "cancelled"] {
            var run = try result(); run.state = state; run.callsStarted = 1
            run.turns = [turn(run, 0, state: "running", tokens: nil)]
            let p = TeamRunPresentation(run)
            XCTAssertFalse(p.isComplete)
            XCTAssertEqual(p.steps[0].state, state == "running" ? .working : .stopped)
            XCTAssertEqual(p.steps[1].state, state == "running" ? .pending : .notReached)
            XCTAssertFalse(p.title.contains("complete"))
        }
    }
    func testCompleteKeepsPhaseRolesAndCountsAllReplies() throws {
        var run = try result(); run.state = "complete"; run.callsStarted = 8; run.reportedTokens = 96
        run.turns = (0..<8).map { turn(run, $0) }; try run.validate()
        let p = TeamRunPresentation(run)
        XCTAssertTrue(p.isComplete); XCTAssertEqual(p.counts, "8 replies received · 8/8 model turns started")
        XCTAssertTrue(p.steps.allSatisfy { $0.state == .reply })
        XCTAssertTrue(p.steps[3].label.hasPrefix("Peer response 1"))
        XCTAssertTrue(p.steps[6].label.hasPrefix("Critical review")); XCTAssertTrue(p.steps[7].label.hasPrefix("Decision brief"))
    }
    @MainActor func testSavedEvidenceRemainsSavedAcrossDraftEditsButNotChangedResults() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var run = try result(); run.state = "failed"; run.error = "Offline fixture"
        var session = RoundtableSession(); session.id = run.sessionID; session.liveRuns = [run]
        let store = RoundtableStore(root: root); let saved = try await store.save(session)
        let library = RoundtableLibrary(root: root); await library.open(saved.id)
        XCTAssertTrue(library.error.isEmpty); XCTAssertTrue(library.isLiveRunSaved(run))
        library.editNotes("An unsaved private note")
        XCTAssertTrue(library.hasUnsavedChanges); XCTAssertTrue(library.isLiveRunSaved(run))
        var different = run; different.error = "Changed evidence"
        XCTAssertFalse(library.isLiveRunSaved(different))
        library.newSession(); XCTAssertFalse(library.isLiveRunSaved(run))
    }
    @MainActor func testDelayedProgressCannotReplaceTerminalEvidenceOrLeakIntoAnotherSession() async throws {
        for navigate in [false, true] {
            let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
            let started = expectation(description: "Progress suspended before terminal result")
            let service = DelayedRunProgress(started: started)
            let library = RoundtableLibrary(root: root, liveService: service), prototype = try result()
            let team = prototype.team!, models = team.members.map(\.model)
            await library.prepareTeam(team, catalog: models, claude: "", codex: "/usr/bin/false", limits: {
                var limits = LiveLimits(); limits.maxCalls = team.callCount; return limits
            }())
            let approved = try XCTUnwrap(library.pendingLivePlan); library.approveLive(approved)
            await fulfillment(of: [started], timeout: 4)
            await service.finishExecution(); await library.waitForLive()
            let terminal = try XCTUnwrap(library.liveProgress)
            XCTAssertEqual(terminal.state, "failed"); XCTAssertTrue(library.isLiveRunSaved(terminal))
            if navigate { library.newSession(); XCTAssertNotEqual(library.draft.id, approved.sessionID) }
            await service.releaseOldProgress()
            // Give the resumed, already-cancelled poll its MainActor turn.
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertEqual(library.liveProgress, navigate ? nil : terminal)
            XCTAssertNil(library.pendingLivePlan); XCTAssertFalse(library.liveRunning)
        }
    }
}
