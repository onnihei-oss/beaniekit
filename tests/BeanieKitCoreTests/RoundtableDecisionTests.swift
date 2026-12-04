import XCTest
import CSQLite
@testable import BeanieKitCore

private actor NoDecisionModelCalls: LiveExecuting {
    var calls = 0
    let wait: Bool
    init(wait: Bool = false) { self.wait = wait }
    func count() -> Int { calls }
    func progress(plan: LivePlan) async -> LiveRunResult? { nil }
    func execute(plan: LivePlan) async -> LiveRunResult {
        calls += 1
        if wait { try? await Task.sleep(for: .seconds(20)) }
        var result = LiveRunResult(plan: plan); result.state = Task.isCancelled ? "cancelled" : "failed"
        return result
    }
}

final class RoundtableDecisionTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Decision export 🧶 \(UUID())")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        return root
    }
    private func decision(_ session: RoundtableSession, source: UUID? = nil, choice: String = "Local decisions first 🧶") throws -> RoundtableDecision {
        try RoundtableDecision(session: session, sourceRunID: source, choice: choice,
            rationale: "Durable and useful.\nKeep it small.", dissent: "Streaming is still open.", nextSteps: "Write tests; no execution permission.")
    }
    @MainActor func testConfirmationSavesDraftAndDecisionAcrossFreshLibraryWithoutApprovalOrModels() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let spy = NoDecisionModelCalls()
        let library = RoundtableLibrary(root: root, liveService: spy)
        library.editTitle("BeanieKit choice"); library.editNotes("Private notes")
        let candidate = try decision(library.draft), snapshot = library.draft
        XCTAssertNil(library.draft.decisions) // editing/constructing a candidate confirms nothing
        let confirmed = await library.confirmDecision(candidate, for: snapshot)
        XCTAssertTrue(confirmed, library.error); XCTAssertFalse(library.hasUnsavedChanges)
        let fresh = RoundtableLibrary(root: root, liveService: spy); await fresh.open(library.draft.id)
        XCTAssertEqual(fresh.draft.decisions, [candidate]); XCTAssertEqual(fresh.draft.notes, "Private notes")
        XCTAssertNil(fresh.pendingLivePlan); XCTAssertFalse(fresh.liveRunning)
        let calls = await spy.count(); XCTAssertEqual(calls, 0)
        let encoded = String(decoding: try JSONEncoder().encode(fresh.draft), as: UTF8.self)
        XCTAssertFalse(encoded.contains("pendingLivePlan")); XCTAssertFalse(encoded.contains("approved-sha256"))
    }
    @MainActor func testDecisionInvalidatesExistingApprovalAndOldTicketCannotRun() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let spy = NoDecisionModelCalls()
        let library = RoundtableLibrary(root: root, liveService: spy)
        let observed = RoundtableLibrary(root: root, liveService: spy)
        await observed.prepareLive(claude: "/usr/bin/false", codex: "/usr/bin/false", limits: LiveLimits())
        let plan = try XCTUnwrap(observed.pendingLivePlan)
        let candidate = try decision(observed.draft)
        let confirmed = await observed.confirmDecision(candidate, for: observed.draft)
        XCTAssertTrue(confirmed); XCTAssertNil(observed.pendingLivePlan)
        observed.approveLive(plan); await observed.waitForLive()
        let calls = await spy.count(); XCTAssertEqual(calls, 0)
        await library.open(observed.draft.id); XCTAssertNil(library.pendingLivePlan)
    }
    @MainActor func testStaleSnapshotAndForeignQuestionRejectWithoutChangingDraft() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root), old = library.draft
        let candidate = try decision(old)
        library.editNotes("New unsaved edit"); let edited = library.draft
        let stale = await library.confirmDecision(candidate, for: old)
        XCTAssertFalse(stale); XCTAssertEqual(library.draft, edited)
        var foreign = old; foreign.prompt = "Different question"
        let wrong = await library.confirmDecision(try decision(foreign), for: edited)
        XCTAssertFalse(wrong); XCTAssertEqual(library.draft, edited)
    }
    @MainActor func testConflictingSaveKeepsDecisionFormUnconfirmedAndDatabaseIntact() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let first = RoundtableLibrary(root: root), second = RoundtableLibrary(root: root)
        await first.save(); await second.open(first.draft.id)
        first.editNotes("Other writer"); await first.save()
        let snapshot = second.draft
        let confirmed = await second.confirmDecision(try decision(snapshot), for: snapshot)
        XCTAssertFalse(confirmed); XCTAssertEqual(second.draft, snapshot); XCTAssertFalse(second.error.isEmpty)
        let loaded = try await RoundtableStore(root: root).load(snapshot.id)
        XCTAssertEqual(loaded.notes, "Other writer"); XCTAssertNil(loaded.decisions)
    }
    @MainActor func testRepeatedConfirmationRejectsDuplicateAndCopyPreservesRecords() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root)
        let candidate = try decision(library.draft)
        let first = await library.confirmDecision(candidate, for: library.draft)
        XCTAssertTrue(first)
        let original = library.draft
        let duplicate = await library.confirmDecision(candidate, for: library.draft)
        XCTAssertFalse(duplicate); XCTAssertEqual(library.draft, original)
        await library.save(asNew: true)
        XCTAssertNotEqual(library.draft.id, original.id); XCTAssertEqual(library.draft.decisions, original.decisions)
        let saved = try await RoundtableStore(root: root).load(original.id)
        XCTAssertEqual(saved.decisions, [candidate])
    }
    @MainActor func testRunningFixtureBlocksConfirmationAndTerminalSavePreservesExistingDecision() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let spy = NoDecisionModelCalls(wait: true), library = RoundtableLibrary(root: root, liveService: NoDecisionModelCalls())
        let observed = RoundtableLibrary(root: root, liveService: spy)
        let original = try decision(observed.draft)
        let confirmed = await observed.confirmDecision(original, for: observed.draft)
        XCTAssertTrue(confirmed)
        await observed.prepareLive(claude: "/usr/bin/false", codex: "/usr/bin/false", limits: LiveLimits())
        let plan = try XCTUnwrap(observed.pendingLivePlan)
        observed.approveLive(plan)
        let blocked = await observed.confirmDecision(try decision(observed.draft), for: observed.draft)
        XCTAssertFalse(blocked)
        observed.cancelLive(); await observed.waitForLive()
        XCTAssertEqual(observed.draft.decisions, [original])
        await library.open(observed.draft.id); XCTAssertEqual(library.draft.decisions, [original])
        XCTAssertNil(library.pendingLivePlan)
    }
    func testValidationRejectsBlankOversizedDuplicateAndMissingSourceDecisions() throws {
        var session = RoundtableSession()
        XCTAssertThrowsError(try decision(session, choice: " \n"))
        XCTAssertThrowsError(try decision(session, choice: String(repeating: "🧶", count: 2049)))
        XCTAssertThrowsError(try decision(session, source: UUID()))
        let d = try decision(session)
        session.decisions = [d, d]; XCTAssertThrowsError(try session.validate())
        session.decisions = try (0..<21).map { try decision(session, choice: "Choice \($0)") }
        XCTAssertThrowsError(try session.validate())
        session.decisions = [d]; session.payloadVersion = 2; XCTAssertThrowsError(try session.validate())
    }
    func testRunLinkedDecisionPreservesOriginalQuestionAndDissentWhenDraftChanges() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        var session = RoundtableSession()
        var run = LiveRunResult(plan: try LivePlan(session: session, claude: "/usr/bin/false", codex: "/usr/bin/false", limits: LiveLimits()))
        run.state = "failed"; session.liveRuns = [run]
        let d = try decision(session, source: run.id)
        session.decisions = [d]; session.prompt = "A new question later"
        let saved = try await RoundtableStore(root: root).save(session)
        let reopened = try await RoundtableStore(root: root).load(saved.id)
        XCTAssertEqual(reopened.decisions, [d]); XCTAssertEqual(d.question, run.question)
        XCTAssertEqual(d.dissent, "Streaming is still open.")
        session.liveRuns = []; XCTAssertThrowsError(try session.validate())
    }
    func testVersionTwoMigrationPreservesPayloadAndRejectsOldAppDowngrade() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("local-data/roundtable")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var legacy = RoundtableSession(); legacy.payloadVersion = 2; legacy.revision = 1
        legacy.notes = "Preserve legacy notes"; legacy.liveRuns = []
        let payload = try JSONEncoder().encode(legacy).map { String(format: "%02x", $0) }.joined()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appendingPathComponent("sessions.sqlite").path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE sessions (id TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL, payload BLOB NOT NULL); INSERT INTO sessions VALUES ('\(legacy.id.uuidString)',1,x'\(payload)'); PRAGMA user_version=2", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let store = RoundtableStore(root: root), loaded = try await store.load(legacy.id)
        XCTAssertEqual(loaded, legacy); XCTAssertNil(loaded.decisions)
        XCTAssertEqual(sqlite3_open(folder.appendingPathComponent("sessions.sqlite").path, &db), SQLITE_OK)
        var stmt: OpaquePointer?; sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &stmt, nil); sqlite3_step(stmt)
        let version = sqlite3_column_int(stmt, 0)
        XCTAssertEqual(version, 7); XCTAssertGreaterThan(version, 2, "Older v1.3 apps reject newer schema rather than erase decisions")
        sqlite3_finalize(stmt); sqlite3_close(db)
    }
    func testExportChoicesPreserveLiteralContentOmitDiagnosticsAndHaveNoSideEffects() throws {
        var session = RoundtableSession(); session.title = "Title 🧶"; session.notes = "PRIVATE NOTES SENTINEL"
        session.prompt = "<script>alert('x')</script>\n```\n# not a heading\n````\n$(touch never)"
        var run = LiveRunResult(plan: try LivePlan(session: session, claude: "/usr/bin/false", codex: "/usr/bin/false", limits: LiveLimits()))
        run.state = "failed"; run.callsStarted = 1; run.usageUnknown = true
        run.error = "DIAGNOSTIC SECRET /some/private/path"
        run.turns = [LiveTurn(provider: "claude", role: "Opinion", state: "failed", response: "REPLY SENTINEL\n`````\n# literal", tokens: nil, model: "fixture", warnings: ["Not verified"], error: "TURN DIAGNOSTIC")]
        session.liveRuns = [run]; session.decisions = [try decision(session, source: run.id)]
        let before = session
        var options = RoundtableExportOptions()
        let text = try RoundtableMarkdown.render(session, options: options, unsavedChanges: true)
        XCTAssertTrue(text.contains("Snapshot includes unsaved")); XCTAssertTrue(text.contains("REPLY SENTINEL"))
        XCTAssertFalse(text.contains("PRIVATE NOTES SENTINEL")); XCTAssertFalse(text.contains("DIAGNOSTIC"))
        XCTAssertTrue(text.contains("`````text\n" + session.prompt + "\n`````"))
        XCTAssertTrue(text.contains("``````text\n" + run.turns[0].response + "\n``````"))
        XCTAssertTrue(text.contains("Streaming is still open.")); XCTAssertTrue(text.contains("+ unknown usage"))
        XCTAssertFalse(text.contains("/usr/bin/false")); XCTAssertFalse(text.contains("approved-sha256"))
        XCTAssertEqual(text, try RoundtableMarkdown.render(session, options: options, unsavedChanges: true))
        options.includeNotes = true; options.includeReplies = false
        let privateText = try RoundtableMarkdown.render(session, options: options)
        XCTAssertTrue(privateText.contains("PRIVATE NOTES SENTINEL")); XCTAssertFalse(privateText.contains("REPLY SENTINEL"))
        XCTAssertTrue(privateText.contains("Replies omitted")); XCTAssertEqual(session, before)
    }
    func testDraftExportCannotInventConfirmationOrResearchAndInvalidSessionFails() throws {
        var session = RoundtableSession()
        let text = try RoundtableMarkdown.render(session, options: RoundtableExportOptions())
        XCTAssertTrue(text.contains("No owner-confirmed decisions")); XCTAssertTrue(text.contains("No saved runs"))
        XCTAssertTrue(text.contains("No source has been independently verified"))
        XCTAssertTrue(text.contains("No model run, task execution or file-change approval"))
        session.title = ""; XCTAssertThrowsError(try RoundtableMarkdown.render(session, options: RoundtableExportOptions()))
    }
}
