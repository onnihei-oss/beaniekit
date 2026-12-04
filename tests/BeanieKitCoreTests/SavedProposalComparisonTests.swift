import XCTest
@testable import BeanieKitCore

private actor ComparisonCallSpy: LiveExecuting {
    var calls = 0
    func count() -> Int { calls }
    func progress(plan: LivePlan) async -> LiveRunResult? { nil }
    func execute(plan: LivePlan) async -> LiveRunResult { calls += 1; return LiveRunResult(plan: plan) }
}

private actor UnsavedComparisonFixture: LiveExecuting {
    private var pending: CheckedContinuation<LiveRunResult, Never>?
    private var started: CheckedContinuation<Void, Never>?
    private var plan: LivePlan?
    func progress(plan: LivePlan) async -> LiveRunResult? { nil }
    func execute(plan: LivePlan) async -> LiveRunResult {
        self.plan = plan
        return await withCheckedContinuation {
            pending = $0; started?.resume(); started = nil
        }
    }
    func waitUntilStarted() async {
        if pending == nil { await withCheckedContinuation { started = $0 } }
    }
    func finish() {
        guard let plan, let pending else { return }
        var result = LiveRunResult(plan: plan); result.state = "failed"
        result.error = "Local fake result; no provider called."
        self.pending = nil; pending.resume(returning: result)
    }
}

final class SavedProposalComparisonTests: XCTestCase {
    private func savedRun(_ question: String = "Original BeanieKit planning question") throws -> LiveRunResult {
        var draft = RoundtableSession(); draft.prompt = question
        var result = LiveRunResult(plan: try LivePlan(session: draft, claude: "/usr/bin/false", codex: "/usr/bin/false", limits: LiveLimits()))
        result.state = "failed"; result.callsStarted = 2
        result.turns = [
            LiveTurn(provider: "claude", role: "Independent product proposal", state: "succeeded", response: "Product proposal 🧶\n```\n# literal", tokens: 12, model: "saved-product-model", warnings: ["Unverified"], error: nil),
            LiveTurn(provider: "codex", role: "Independent engineering proposal", state: "succeeded", response: "Engineering alternative", tokens: nil, model: nil, warnings: [], error: nil)]
        return result
    }
    private func fixture() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Proposal comparison \(UUID())")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        return root
    }
    func testPairPreservesExactTextProvenanceAndPartialRunStateWithoutMutation() throws {
        var saved = try savedRun(); saved.turns[0].response = String(repeating: "Long literal <b>reply</b> 🧶\n", count: 500)
        let before = saved, comparison = SavedProposalComparison(run: saved)
        XCTAssertEqual(comparison.product, saved.turns[0]); XCTAssertEqual(comparison.engineering, saved.turns[1])
        XCTAssertEqual(comparison.run.question, saved.question); XCTAssertEqual(comparison.run.state, "failed")
        XCTAssertNil(comparison.engineering?.model); XCTAssertNil(comparison.engineering?.tokens)
        XCTAssertEqual(saved, before)
    }
    func testMissingFailedAndUnrecognizedTurnsNeverBorrowCritiqueOrAnotherRun() throws {
        var saved = try savedRun(); saved.turns.removeLast(); saved.callsStarted = 1
        let single = SavedProposalComparison(run: saved)
        XCTAssertNotNil(single.product); XCTAssertNil(single.engineering)
        saved.turns.append(LiveTurn(provider: "codex", role: "Critical review", state: "succeeded", response: "Not a proposal", tokens: 1, model: nil, warnings: [], error: nil))
        XCTAssertNil(SavedProposalComparison(run: saved).engineering)
        saved.turns[1].role = "Independent engineering proposal"; saved.turns[1].state = "failed"
        saved.turns[1].response = "Partial response"; saved.turns[1].error = "Interrupted"
        let failed = SavedProposalComparison(run: saved)
        XCTAssertEqual(failed.engineering?.state, "failed"); XCTAssertEqual(failed.engineering?.error, "Interrupted")
        saved.turns[0].provider = "codex"
        XCTAssertNil(SavedProposalComparison(run: saved).product)
        saved.turns = []; XCTAssertNil(SavedProposalComparison(run: saved).engineering)
    }
    func testPreferredRunIsNewestSuccessfulPairThenPartialThenLatestEmpty() throws {
        var session = RoundtableSession()
        XCTAssertNil(SavedProposalComparison.preferredRunID(in: session))
        let first = try savedRun("First question"), newer = try savedRun("Second question")
        var empty = try savedRun("Failed before proposals"); empty.turns = []; empty.callsStarted = 0
        session.liveRuns = [first, newer, empty]
        XCTAssertEqual(SavedProposalComparison.preferredRunID(in: session), newer.id)
        var partial = newer; partial.turns[1].state = "failed"
        session.liveRuns = [partial, empty]
        XCTAssertEqual(SavedProposalComparison.preferredRunID(in: session), partial.id)
        session.liveRuns = [empty]
        XCTAssertEqual(SavedProposalComparison.preferredRunID(in: session), empty.id)
    }
    @MainActor func testSnapshotReadsPersistedRepliesKeepsDraftEditsAndRevokesLiveTicketWithoutCallingModels() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        var session = RoundtableSession(); session.liveRuns = [try savedRun()]
        let saved = try await RoundtableStore(root: root).save(session)
        let spy = ComparisonCallSpy(), library = RoundtableLibrary(root: root, liveService: ComparisonCallSpy())
        let observed = RoundtableLibrary(root: root, liveService: spy); await observed.open(saved.id)
        await observed.prepareLive(claude: "/usr/bin/false", codex: "/usr/bin/false", limits: LiveLimits())
        let ticket = try XCTUnwrap(observed.pendingLivePlan), before = observed.draft
        let snapshot = await observed.comparisonSnapshot()
        XCTAssertEqual(snapshot, before); XCTAssertNil(observed.pendingLivePlan)
        observed.approveLive(ticket); await observed.waitForLive()
        let count = await spy.count(); XCTAssertEqual(count, 0)
        observed.editInputs(prompt: "Unsaved different question", mode: "deep", objective: "review")
        observed.editNotes("Unsaved notes"); let edited = observed.draft
        let original = await observed.comparisonSnapshot()
        XCTAssertEqual(original, before); XCTAssertEqual(observed.draft, edited); XCTAssertTrue(observed.hasUnsavedChanges)
        await library.open(saved.id); XCTAssertEqual(library.draft, before)
        XCTAssertNil(library.pendingLivePlan); XCTAssertNil(library.draft.decisions)
    }
    @MainActor func testNewDraftComparisonCreatesNoStorageAndCorruptSavedReadPreservesDraft() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root)
        let empty = await library.comparisonSnapshot()
        XCTAssertNil(empty?.liveRuns)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("local-data").path))
        await library.save(); library.editNotes("Retain these unsaved edits")
        let before = library.draft
        try Data("corrupt fixture".utf8).write(to: root.appendingPathComponent("local-data/roundtable/sessions.sqlite"))
        let failed = await library.comparisonSnapshot()
        XCTAssertNil(failed); XCTAssertEqual(library.draft, before); XCTAssertFalse(library.error.isEmpty)
    }
    @MainActor func testFailedAutomaticRunSaveCannotAppearAsSavedComparisonHistory() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let service = UnsavedComparisonFixture(), store = RoundtableStore(root: root)
        let library = RoundtableLibrary(root: root, liveService: service)
        await library.prepareLive(claude: "/usr/bin/false", codex: "/usr/bin/false", limits: LiveLimits())
        let ticket = try XCTUnwrap(library.pendingLivePlan)
        library.approveLive(ticket); await service.waitUntilStarted()
        var otherWriter = try await store.load(library.draft.id)
        otherWriter.notes = "Other saved revision forces automatic-save conflict."
        let stored = try await store.save(otherWriter)
        await service.finish(); await library.waitForLive()
        XCTAssertEqual(library.draft.liveRuns?.count, 1)
        XCTAssertFalse(library.error.isEmpty); XCTAssertTrue(library.hasUnsavedChanges)
        let unsaved = library.draft, saveError = library.error
        let snapshot = await library.comparisonSnapshot()
        XCTAssertEqual(snapshot, stored); XCTAssertNil(snapshot?.liveRuns)
        XCTAssertEqual(library.draft, unsaved); XCTAssertEqual(library.error, saveError)
        XCTAssertNil(library.pendingLivePlan)
    }
    func testProjectionNeverMixesQuestionsAndReopenPreservesOriginalReplies() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        var session = RoundtableSession(); session.liveRuns = [try savedRun("A"), try savedRun("B")]
        let saved = try await RoundtableStore(root: root).save(session)
        let loaded = try await RoundtableStore(root: root).load(saved.id)
        for run in try XCTUnwrap(loaded.liveRuns) {
            let pair = SavedProposalComparison(run: run)
            XCTAssertEqual(pair.run.id, run.id); XCTAssertEqual(pair.run.question, run.question)
            XCTAssertEqual(pair.product, run.turns[0]); XCTAssertEqual(pair.engineering, run.turns[1])
        }
        XCTAssertEqual(loaded, saved)
    }
}
