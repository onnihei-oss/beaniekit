import XCTest
import CSQLite
@testable import BeanieKitCore

private struct BriefFixtureLive: LiveExecuting {
    func execute(plan: LivePlan) async -> LiveRunResult {
        var result = LiveRunResult(plan: plan); result.state = "failed"; result.error = "LOCAL FIXTURE; no provider call"
        return result
    }
    func progress(plan: LivePlan) async -> LiveRunResult? { nil }
}

final class LocalPlanningBriefTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("Local brief fixture \(UUID().uuidString)")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        return root
    }
    @MainActor func testExplicitSaveReopenCopyAndRemoveBriefPreserveDraftWithoutGrantingApproval() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root)
        library.editTitle("Project brief 🧶"); library.editNotes("PRIVATE NOTES")
        library.editInputs(prompt: "Which missing feature next?", mode: "deep", objective: "plan")
        let brief = "Already works: approvals.\nMissing: saved local replies. ää ``` $(touch never)"
        let result = await library.saveLocalBrief(brief, for: library.draft)
        let saved = try XCTUnwrap(result)
        XCTAssertEqual(saved.localPlanningBrief, brief); XCTAssertEqual(saved.notes, "PRIVATE NOTES")
        XCTAssertFalse(library.hasUnsavedChanges); XCTAssertNil(library.pendingLivePlan)
        let reopened = RoundtableLibrary(root: root); await reopened.open(saved.id)
        XCTAssertEqual(reopened.draft, saved); XCTAssertNil(reopened.pendingLivePlan)
        await reopened.save(asNew: true)
        XCTAssertNotEqual(reopened.draft.id, saved.id); XCTAssertEqual(reopened.draft.localPlanningBrief, brief)
        let cleared = await reopened.saveLocalBrief("", for: reopened.draft)
        let removed = try XCTUnwrap(cleared)
        XCTAssertNil(removed.localPlanningBrief)
        let original = try await RoundtableStore(root: root).load(saved.id)
        XCTAssertEqual(original.localPlanningBrief, brief)
        let json = String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
        XCTAssertFalse(json.contains("includeBrief")); XCTAssertFalse(json.contains("pending"))
    }
    @MainActor func testStaleReviewAndStoreConflictNeverOverwriteNewerBriefOrNotes() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root)
        let old = library.draft; library.editTitle("Changed draft")
        let rejected = await library.saveLocalBrief("Stale", for: old); XCTAssertNil(rejected)
        let result = await library.saveLocalBrief("Original", for: library.draft)
        let saved = try XCTUnwrap(result)
        var foreign = saved; foreign.notes = "NEWER NOTES"; foreign.localPlanningBrief = "NEWER BRIEF"
        let newer = try await RoundtableStore(root: root).save(foreign)
        let conflict = await library.saveLocalBrief("Overwrite attempt", for: library.draft); XCTAssertNil(conflict)
        let persisted = try await RoundtableStore(root: root).load(saved.id)
        XCTAssertEqual(persisted, newer); XCTAssertEqual(library.draft, saved)
        XCTAssertFalse(library.error.isEmpty)
    }
    @MainActor func testBriefSurvivesDecisionsAndTerminalCloudFixtureAndSaveRevokesCloudTicket() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root, liveService: BriefFixtureLive())
        let first = await library.saveLocalBrief("SAVED LOCAL CONTEXT", for: library.draft)
        XCTAssertNotNil(first)
        await library.prepareLive(claude: "/usr/bin/false", codex: "/usr/bin/false", limits: LiveLimits())
        let old = try XCTUnwrap(library.pendingLivePlan)
        let second = await library.saveLocalBrief("UPDATED LOCAL CONTEXT", for: library.draft)
        XCTAssertNotNil(second)
        XCTAssertNil(library.pendingLivePlan); library.approveLive(old); XCTAssertFalse(library.liveRunning)
        let reviewed = library.draft
        let decision = try RoundtableDecision(session: reviewed, sourceRunID: nil, choice: "Keep local context explicit.", rationale: "Privacy.", dissent: "Unverified.", nextSteps: "Review context.")
        let confirmed = await library.confirmDecision(decision, for: reviewed)
        XCTAssertTrue(confirmed)
        await library.prepareLive(claude: "/usr/bin/false", codex: "/usr/bin/false", limits: LiveLimits())
        let plan = try XCTUnwrap(library.pendingLivePlan)
        XCTAssertEqual(plan.question, library.draft.prompt) // LivePlan has no brief field or implicit inclusion.
        library.approveLive(plan); await library.waitForLive()
        let reopened = try await RoundtableStore(root: root).load(library.draft.id)
        XCTAssertEqual(reopened.payloadVersion, 7); XCTAssertEqual(reopened.localPlanningBrief, "UPDATED LOCAL CONTEXT")
        XCTAssertEqual(reopened.decisions?.count, 1); XCTAssertEqual(reopened.liveRuns?.count, 1)
    }
    func testBriefValidationAndDefaultExportPrivacy() throws {
        var session = RoundtableSession(); session.localPlanningBrief = "PRIVATE BRIEF SENTINEL"
        for notes in [false, true] {
            var options = RoundtableExportOptions(); options.includeNotes = notes
            XCTAssertFalse(try RoundtableMarkdown.render(session, options: options).contains("PRIVATE BRIEF SENTINEL"))
        }
        session.localPlanningBrief = String(repeating: "🧶", count: 513)
        XCTAssertThrowsError(try session.validate())
        session.localPlanningBrief = "Brief"; session.payloadVersion = 3
        XCTAssertThrowsError(try session.validate())
        XCTAssertLessThanOrEqual(LocalPlanningBrief.beanieKitStarter.utf8.count, 2048)
    }
    func testVersionThreeMigrationPreservesPayloadAndBlocksOlderAppVersion() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("local-data/roundtable")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var legacy = RoundtableSession(); legacy.payloadVersion = 3; legacy.revision = 1
        legacy.notes = "Keep original notes"; legacy.decisions = []; legacy.liveRuns = []
        let payload = try JSONEncoder().encode(legacy).map { String(format: "%02x", $0) }.joined()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appendingPathComponent("sessions.sqlite").path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE sessions (id TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL, payload BLOB NOT NULL); INSERT INTO sessions VALUES ('\(legacy.id.uuidString)',1,x'\(payload)'); PRAGMA user_version=3", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let store = RoundtableStore(root: root), loaded = try await store.load(legacy.id)
        XCTAssertEqual(loaded, legacy); XCTAssertNil(loaded.localPlanningBrief)
        XCTAssertEqual(sqlite3_open(folder.appendingPathComponent("sessions.sqlite").path, &db), SQLITE_OK)
        var stmt: OpaquePointer?; sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &stmt, nil); sqlite3_step(stmt)
        XCTAssertEqual(sqlite3_column_int(stmt, 0), 7, "Older v1.6.1 apps must reject before dropping brief fields")
        sqlite3_finalize(stmt); sqlite3_close(db)
    }
}
