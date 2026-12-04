import XCTest
import CSQLite
@testable import BeanieKitCore

private actor OfflineLiveService: LiveExecuting {
    var calls = 0
    let wait: Bool
    init(wait: Bool = false) { self.wait = wait }
    func count() -> Int { calls }
    func progress(plan: LivePlan) async -> LiveRunResult? { nil }
    func execute(plan: LivePlan) async -> LiveRunResult {
        calls += 1
        var result = LiveRunResult(plan: plan)
        if wait {
            do { try await Task.sleep(for: .seconds(20)) }
            catch {
                result.state = "cancelled"; result.callsStarted = 1; result.usageUnknown = true
                result.turns = [LiveTurn(provider: "claude", role: "Independent", state: "cancelled", response: "", tokens: nil,
                                         model: nil, warnings: [], error: "Cancelled")]
                return result
            }
        }
        result.state = "complete"; result.callsStarted = 4; result.reportedTokens = 4
        result.turns = (0..<4).map { LiveTurn(provider: $0 == 0 || $0 == 3 ? "claude" : "codex", role: "Role \($0)",
             state: "succeeded", response: "Offline fixture \($0)", tokens: 1, model: nil, warnings: [], error: nil) }
        return result
    }
}

final class LiveRoundtableTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("BeanieKit Live \(UUID())")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        return root
    }
    @MainActor private func prepare(_ library: RoundtableLibrary) async throws -> LivePlan {
        await library.prepareLive(claude: "/usr/bin/true", codex: "/usr/bin/true", limits: LiveLimits())
        return try XCTUnwrap(library.pendingLivePlan, library.error)
    }
    @MainActor func testReviewMakesNoCallAndApprovalIsSingleUse() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let service = OfflineLiveService(); let library = RoundtableLibrary(root: root, liveService: service)
        library.editNotes("Private notes never in a plan")
        let plan = try await prepare(library)
        let countBefore = await service.count(); XCTAssertEqual(countBefore, 0)
        XCTAssertFalse(plan.question.contains("Private notes"))
        library.approveLive(plan); library.approveLive(plan)
        XCTAssertNil(library.pendingLivePlan)
        await library.waitForLive()
        let count = await service.count(); XCTAssertEqual(count, 1)
        XCTAssertEqual(library.draft.liveRuns?.count, 1); XCTAssertFalse(library.hasUnsavedChanges)
        library.approveLive(plan); await library.waitForLive()
        let after = await service.count(); XCTAssertEqual(after, 1)
    }
    @MainActor func testEditsDismissApprovalAndOldPlanCannotRun() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let service = OfflineLiveService(); let library = RoundtableLibrary(root: root, liveService: service)
        let old = try await prepare(library)
        library.editInputs(prompt: "Changed question", mode: "deep", objective: "review")
        library.approveLive(old); await library.waitForLive()
        let count = await service.count(); XCTAssertEqual(count, 0); XCTAssertNil(library.pendingLivePlan)
        let fresh = try await prepare(library); XCTAssertNotEqual(old.id, fresh.id)
        library.dismissLiveApproval(); library.approveLive(fresh)
        let count2 = await service.count(); XCTAssertEqual(count2, 0)
    }
    @MainActor func testReopenRestoresResultsButNeverApproval() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let service = OfflineLiveService(); let library = RoundtableLibrary(root: root, liveService: service)
        let plan = try await prepare(library); library.approveLive(plan); await library.waitForLive()
        let saved = library.draft
        let fresh = RoundtableLibrary(root: root, liveService: service)
        await fresh.open(saved.id)
        XCTAssertEqual(fresh.draft, saved); XCTAssertNil(fresh.pendingLivePlan); XCTAssertFalse(fresh.liveRunning)
        fresh.approveLive(plan); await fresh.waitForLive()
        let count = await service.count(); XCTAssertEqual(count, 1)
        let encoded = String(decoding: try JSONEncoder().encode(fresh.draft), as: UTF8.self)
        XCTAssertFalse(encoded.contains("pendingLivePlan")); XCTAssertFalse(encoded.contains("approved-sha256"))
    }
    @MainActor func testCancellationConsumesApprovalAndSavesPartialUsage() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let service = OfflineLiveService(wait: true); let library = RoundtableLibrary(root: root, liveService: service)
        let plan = try await prepare(library); library.approveLive(plan)
        for _ in 0..<100 { if await service.count() > 0 { break }; await Task.yield() }
        library.cancelLive(); await library.waitForLive()
        XCTAssertFalse(library.liveRunning); XCTAssertNil(library.pendingLivePlan)
        XCTAssertEqual(library.draft.liveRuns?.last?.state, "cancelled")
        XCTAssertEqual(library.draft.liveRuns?.last?.usageUnknown, true)
        XCTAssertFalse(library.hasUnsavedChanges)
        library.approveLive(plan); let count = await service.count(); XCTAssertEqual(count, 1)
    }
    @MainActor func testInputsAndNavigationCannotReplaceRunningSession() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let service = OfflineLiveService(wait: true); let library = RoundtableLibrary(root: root, liveService: service)
        let plan = try await prepare(library); let before = library.draft
        library.approveLive(plan)
        library.editTitle("Changed"); library.editInputs(prompt: "Changed", mode: "deep", objective: "review")
        library.newSession(); await library.open(UUID())
        XCTAssertEqual(library.draft, before)
        library.cancelLive(); await library.waitForLive()
    }
    @MainActor func testOversizedExistingSessionCannotApproveBeforeReservingResultSpace() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let service = OfflineLiveService(); let library = RoundtableLibrary(root: root, liveService: service)
        library.editNotes(String(repeating: "\u{0001}", count: 160_000))
        await library.save(); XCTAssertTrue(library.error.isEmpty)
        await library.prepareLive(claude: "/usr/bin/true", codex: "/usr/bin/true", limits: LiveLimits())
        XCTAssertNil(library.pendingLivePlan); XCTAssertTrue(library.error.contains("insufficient room"))
        let count = await service.count(); XCTAssertEqual(count, 0)
    }
    func testLimitsInvalidPathsAndOversizedQuestionsAreRejected() throws {
        var limits = LiveLimits(); limits.maxCalls = 5
        XCTAssertThrowsError(try limits.validate())
        var draft = RoundtableSession(); draft.prompt = String(repeating: "x", count: 8193)
        XCTAssertThrowsError(try LivePlan(session: draft, claude: "/usr/bin/true", codex: "/usr/bin/true", limits: LiveLimits()))
        draft.prompt = "BeanieKit planning"
        XCTAssertThrowsError(try LivePlan(session: draft, claude: "/missing", codex: "/usr/bin/true", limits: LiveLimits()))
    }
    func testMigrationKeepsABackupOfTheOldVersionAndBacksUpOnlyOnce() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("local-data/roundtable")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var draft = RoundtableSession(); draft.payloadVersion = 1; draft.revision = 1
        let payload = try JSONEncoder().encode(draft).map { String(format: "%02x", $0) }.joined()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appendingPathComponent("sessions.sqlite").path, &db), SQLITE_OK)
        let sql = "CREATE TABLE sessions (id TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL, payload BLOB NOT NULL); INSERT INTO sessions VALUES ('\(draft.id.uuidString)',1,x'\(payload)'); PRAGMA user_version=1"
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK); sqlite3_close(db)
        let store = RoundtableStore(root: root)
        _ = try await store.load(draft.id)
        _ = try await store.load(draft.id)
        let backups = folder.appendingPathComponent("backups")
        let names = try FileManager.default.contentsOfDirectory(atPath: backups.path)
        XCTAssertEqual(names.count, 1)
        let name = try XCTUnwrap(names.first)
        XCTAssertTrue(name.hasPrefix("sessions-v1-") && name.hasSuffix(".sqlite"), name)
        let attributes = try FileManager.default.attributesOfItem(atPath: backups.appendingPathComponent(name).path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(sqlite3_open(backups.appendingPathComponent(name).path, &db), SQLITE_OK)
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(db, "SELECT (SELECT user_version FROM pragma_user_version), count(*), max(id) FROM sessions", -1, &stmt, nil)
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW)
        XCTAssertEqual(sqlite3_column_int(stmt, 0), 1)
        XCTAssertEqual(sqlite3_column_int(stmt, 1), 1)
        XCTAssertEqual(String(cString: sqlite3_column_text(stmt, 2)), draft.id.uuidString)
        sqlite3_finalize(stmt); sqlite3_close(db)
    }
    func testVersionOneStoreMigratesAndPreservesLegacyDocument() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("local-data/roundtable")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var draft = RoundtableSession(); draft.payloadVersion = 1; draft.revision = 1
        let payload = try JSONEncoder().encode(draft).map { String(format: "%02x", $0) }.joined()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appendingPathComponent("sessions.sqlite").path, &db), SQLITE_OK)
        let sql = "CREATE TABLE sessions (id TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL, payload BLOB NOT NULL); INSERT INTO sessions VALUES ('\(draft.id.uuidString)',1,x'\(payload)'); PRAGMA user_version=1"
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK); sqlite3_close(db)
        let store = RoundtableStore(root: root)
        let loaded = try await store.load(draft.id); XCTAssertEqual(loaded, draft)
        let saved = try await store.save(loaded); XCTAssertEqual(saved.payloadVersion, 7)
        XCTAssertEqual(saved.id, draft.id); XCTAssertNil(saved.liveRuns)
        XCTAssertEqual(sqlite3_open(folder.appendingPathComponent("sessions.sqlite").path, &db), SQLITE_OK)
        var stmt: OpaquePointer?; sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &stmt, nil); sqlite3_step(stmt)
        XCTAssertEqual(sqlite3_column_int(stmt, 0), 7); sqlite3_finalize(stmt); sqlite3_close(db)
    }
}
