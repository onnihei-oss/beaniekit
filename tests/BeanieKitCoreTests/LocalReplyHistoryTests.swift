import XCTest
import CSQLite
@testable import BeanieKitCore

private struct HistoryFixtureLive: LiveExecuting {
    func execute(plan: LivePlan) async -> LiveRunResult {
        var result = LiveRunResult(plan: plan); result.state = "failed"; result.error = "LOCAL FIXTURE; no provider"
        return result
    }
    func progress(plan: LivePlan) async -> LiveRunResult? { nil }
}

final class LocalReplyHistoryTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Local history \(UUID())")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        return root
    }
    private func record(_ session: RoundtableSession, text: String = "LOCAL FIXTURE: saved reply. ää 🧶 ``` $(touch never)", capped: Bool = false) throws -> SavedLocalReply {
        let model = LocalModel(name: "fixture:small", digest: String(repeating: "a", count: 64), bytes: 20_000_000, localWeights: true)
        let plan = try LocalTrialPlan(session: session, model: model, brief: "Original included brief. ää")
        return try SavedLocalReply(plan: plan, reply: LocalTrialReply(text: text, model: model.name, promptTokens: nil,
            outputTokens: capped ? 256 : 12, elapsedSeconds: 1.25, outputLimitReached: capped))
    }
    @MainActor func testApprovedFixtureReplyIsNotAutosavedAndExplicitSaveReopensExactRecordWithoutReplay() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root), transport = LocalFixtureTransport()
        let local = LocalAIController(adapter: LocalAIAdapter(transport: transport))
        await local.check()
        let original = library.draft
        await local.review(session: original, model: try XCTUnwrap(local.readiness.models.first), brief: "Exact optional context")
        let plan = try XCTUnwrap(local.pending); XCTAssertNil(local.completedReply)
        let before = await transport.log(); XCTAssertFalse(before.contains { $0.route == .chat })
        local.approve(plan); await local.wait()
        let completed = try XCTUnwrap(local.completedReply)
        XCTAssertEqual(completed.id, plan.id); XCTAssertEqual(completed.question, original.prompt)
        XCTAssertEqual(completed.brief, "Exact optional context"); XCTAssertEqual(completed.modelDigest, plan.model.digest)
        XCTAssertEqual(completed.reply, local.reply); XCTAssertNil(library.draft.localReplies)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path))
        library.editNotes("Whole draft saves explicitly")
        let result = await library.saveLocalReply(completed, for: library.draft), saved = try XCTUnwrap(result)
        XCTAssertEqual(saved.localReplies, [completed]); XCTAssertEqual(saved.notes, "Whole draft saves explicitly")
        XCTAssertFalse(library.hasUnsavedChanges)
        let reopened = RoundtableLibrary(root: root); await reopened.open(saved.id)
        XCTAssertEqual(reopened.draft.localReplies, [completed]); XCTAssertNil(reopened.pendingLivePlan)
        let fresh = LocalAIController(adapter: LocalAIAdapter(transport: transport))
        XCTAssertNil(fresh.pending); XCTAssertNil(fresh.completedReply); XCTAssertNil(fresh.replyPlan)
        local.approve(plan); await local.wait()
        let log = await transport.log(); XCTAssertEqual(log.filter { $0.route == .chat }.count, 1)
        let duplicate = await library.saveLocalReply(completed, for: library.draft); XCTAssertNil(duplicate)
        let disk = try await RoundtableStore(root: root).load(saved.id); XCTAssertEqual(disk, saved)
        let json = String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
        XCTAssertFalse(json.contains("pending")); XCTAssertFalse(json.contains("localWeights"))
    }
    @MainActor func testStaleDifferentSessionAndDiskConflictKeepDraftDiskAndCompletedRecord() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root)
        let old = library.draft, reply = try record(old)
        library.editNotes("Newer unsaved notes")
        let stale = await library.saveLocalReply(reply, for: old); XCTAssertNil(stale)
        let other = try record(RoundtableSession())
        let wrong = await library.saveLocalReply(other, for: library.draft); XCTAssertNil(wrong)
        await library.save(); let saved = library.draft
        var foreign = saved; foreign.notes = "Another window's notes"
        let newer = try await RoundtableStore(root: root).save(foreign)
        let conflict = await library.saveLocalReply(reply, for: saved); XCTAssertNil(conflict)
        XCTAssertEqual(library.draft, saved); XCTAssertEqual(reply.question, old.prompt)
        let disk = try await RoundtableStore(root: root).load(saved.id); XCTAssertEqual(disk, newer)
        XCTAssertNil(disk.localReplies); XCTAssertFalse(library.error.isEmpty)
    }
    @MainActor func testRecordsSurviveCopyBriefDecisionAndCloudFixtureSavesWithoutEnteringCloudOrMarkdown() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root, liveService: HistoryFixtureLive())
        let reply = try record(library.draft, text: "PRIVATE LOCAL REPLY SENTINEL", capped: true)
        let first = await library.saveLocalReply(reply, for: library.draft); XCTAssertNotNil(first)
        let brief = await library.saveLocalBrief("Session brief differs from reply context", for: library.draft); XCTAssertNotNil(brief)
        let reviewed = library.draft
        let decision = try RoundtableDecision(session: reviewed, sourceRunID: nil, choice: "Keep planning", rationale: "Local record", dissent: "Unverified", nextSteps: "Review")
        let ok = await library.confirmDecision(decision, for: reviewed); XCTAssertTrue(ok)
        await library.prepareLive(claude: "/usr/bin/false", codex: "/usr/bin/false", limits: LiveLimits())
        let plan = try XCTUnwrap(library.pendingLivePlan)
        XCTAssertEqual(plan.question, reviewed.prompt) // LivePlan has no local-history field.
        XCTAssertFalse(plan.question.contains(reply.reply.text)); XCTAssertFalse(plan.question.contains(reply.brief))
        library.approveLive(plan); await library.waitForLive()
        let originalID = library.draft.id
        await library.save(asNew: true)
        XCTAssertNotEqual(library.draft.id, originalID); XCTAssertEqual(library.draft.localReplies, [reply])
        let copied = try await RoundtableStore(root: root).load(library.draft.id)
        XCTAssertEqual(copied.localReplies, [reply]); XCTAssertEqual(copied.decisions?.count, 1); XCTAssertEqual(copied.liveRuns?.count, 1)
        XCTAssertTrue(try XCTUnwrap(copied.localReplies?.first).reply.outputLimitReached)
        for notes in [true, false] { for replies in [true, false] {
            var options = RoundtableExportOptions(); options.includeNotes = notes; options.includeReplies = replies
            let markdown = try RoundtableMarkdown.render(copied, options: options)
            XCTAssertFalse(markdown.contains(reply.reply.text)); XCTAssertFalse(markdown.contains(reply.brief))
        } }
    }
    @MainActor func testHistorySnapshotDoesNotSaveEditsOrRestoreApprovalAndSaveRevokesCloudTicket() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root)
        let reply = try record(library.draft)
        await library.prepareLive(claude: "/usr/bin/false", codex: "/usr/bin/false", limits: LiveLimits())
        let old = try XCTUnwrap(library.pendingLivePlan)
        let saved = await library.saveLocalReply(reply, for: library.draft); XCTAssertNotNil(saved)
        XCTAssertNil(library.pendingLivePlan); library.approveLive(old); XCTAssertFalse(library.liveRunning)
        library.editInputs(prompt: "New unsaved question", mode: "quick", objective: "plan")
        let draft = library.draft, snapshot = await library.localReplySnapshot()
        XCTAssertEqual(snapshot?.localReplies, [reply]); XCTAssertEqual(snapshot?.prompt, reply.question)
        XCTAssertEqual(library.draft, draft); XCTAssertTrue(library.hasUnsavedChanges)
        let disk = try await RoundtableStore(root: root).load(draft.id); XCTAssertEqual(disk, snapshot)
        library.newSession(); let empty = await library.localReplySnapshot()
        XCTAssertNil(empty?.localReplies); XCTAssertEqual(library.draft.revision, 0)
    }
    @MainActor func testTenReplyBoundAndEncodedSizeFailureAreAtomic() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root)
        for _ in 0..<10 {
            let result = await library.saveLocalReply(try record(library.draft), for: library.draft); XCTAssertNotNil(result)
        }
        let ten = library.draft
        let tooMany = await library.saveLocalReply(try record(ten), for: ten); XCTAssertNil(tooMany)
        let disk = try await RoundtableStore(root: root).load(ten.id); XCTAssertEqual(disk, ten)
        var oversized = RoundtableSession()
        oversized.localReplies = try (0..<10).map { _ in try record(oversized, text: String(repeating: "\u{0001}", count: 40_000)) }
        try oversized.validate()
        XCTAssertGreaterThan(try JSONEncoder().encode(oversized).count, 2_000_000)
        do { _ = try await RoundtableStore(root: root).save(oversized); XCTFail("Oversized encoding saved") } catch {}
        let unchanged = try await RoundtableStore(root: root).load(ten.id); XCTAssertEqual(unchanged, ten)
    }
    func testMalformedRecordsFailValidationWithoutCreatingStorage() throws {
        var session = RoundtableSession(); let good = try record(session)
        let data = try JSONEncoder().encode(good)
        for (key, value): (String, Any) in [("question", " "), ("brief", String(repeating: "🧶", count: 513)), ("modelDigest", "bad"), ("timeoutSeconds", 0)] {
            var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]; object[key] = value
            let bad = try JSONDecoder().decode(SavedLocalReply.self, from: JSONSerialization.data(withJSONObject: object))
            XCTAssertThrowsError(try bad.validate())
        }
        session.localReplies = [good, good]; XCTAssertThrowsError(try session.validate())
        session.localReplies = [good]; session.payloadVersion = 4; XCTAssertThrowsError(try session.validate())
        let plan = try LocalTrialPlan(session: RoundtableSession(), model: LocalModel(name: "fixture", digest: String(repeating: "a", count: 64), bytes: 20_000_000, localWeights: true))
        for elapsed in [-1.0, .infinity, .nan] {
            XCTAssertThrowsError(try SavedLocalReply(plan: plan, reply: LocalTrialReply(text: "Reply", model: "fixture", promptTokens: -1, outputTokens: nil, elapsedSeconds: elapsed, outputLimitReached: false)))
        }
    }
    func testVersionFourMigrationPreservesPayloadAndAdvancesVersionBeforeNewWrites() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("local-data/roundtable")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var old = RoundtableSession(); old.payloadVersion = 4; old.revision = 1; old.localPlanningBrief = "Keep existing brief"
        let hex = try JSONEncoder().encode(old).map { String(format: "%02x", $0) }.joined()
        var db: OpaquePointer?; XCTAssertEqual(sqlite3_open(folder.appendingPathComponent("sessions.sqlite").path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE sessions (id TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL, payload BLOB NOT NULL); INSERT INTO sessions VALUES ('\(old.id.uuidString)',1,x'\(hex)'); PRAGMA user_version=4", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let store = RoundtableStore(root: root), loaded = try await store.load(old.id)
        XCTAssertEqual(loaded, old); XCTAssertNil(loaded.localReplies)
        XCTAssertEqual(sqlite3_open(folder.appendingPathComponent("sessions.sqlite").path, &db), SQLITE_OK)
        var stmt: OpaquePointer?; sqlite3_prepare_v2(db, "SELECT hex(payload), (SELECT user_version FROM pragma_user_version) FROM sessions", -1, &stmt, nil); sqlite3_step(stmt)
        XCTAssertEqual(String(cString: sqlite3_column_text(stmt, 0)).lowercased(), hex)
        XCTAssertEqual(sqlite3_column_int(stmt, 1), 7, "v1.7 rejects a database above its supported v4")
        sqlite3_finalize(stmt); sqlite3_close(db)
        let saved = try await store.save(loaded); XCTAssertEqual(saved.payloadVersion, 7); XCTAssertEqual(saved.localPlanningBrief, old.localPlanningBrief)
    }
}
