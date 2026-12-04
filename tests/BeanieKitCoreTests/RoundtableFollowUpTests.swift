import XCTest
import CSQLite
@testable import BeanieKitCore

private actor FollowUpModelSpy: LiveExecuting {
    private var calls = 0
    func count() -> Int { calls }
    func progress(plan: LivePlan) async -> LiveRunResult? { nil }
    func execute(plan: LivePlan) async -> LiveRunResult { calls += 1; var r = LiveRunResult(plan: plan); r.state = "failed"; return r }
}
final class RoundtableFollowUpTests: XCTestCase {
    // Plain arguments allow real actor operations to complete before XCTest assertions.
    private func equal<T: Equatable>(_ a: T, _ b: T, file: StaticString = #filePath, line: UInt = #line) { XCTAssertEqual(a,b,file:file,line:line) }
    private func yes(_ a: Bool, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(a,message,file:file,line:line) }
    private func no(_ a: Bool, file: StaticString = #filePath, line: UInt = #line) { XCTAssertFalse(a,file:file,line:line) }
    private func none<T>(_ a: T?, file: StaticString = #filePath, line: UInt = #line) { XCTAssertNil(a,file:file,line:line) }
    private func unwrap<T>(_ a: T?, file: StaticString = #filePath, line: UInt = #line) throws -> T { try XCTUnwrap(a,file:file,line:line) }
    private func root() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Follow-up café \(UUID())")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        return root
    }
    private func source(_ store: RoundtableStore, team: TeamConfiguration? = nil, rationale: String = "Preserve character identity") async throws -> RoundtableSession {
        var s = RoundtableSession(); s.title = "BeanieKit UI choice"; s.prompt = "Which Butler design should we test?"; s.mode = "deep"
        s.notes = "PRIVATE_NOTES"; s.localPlanningBrief = "PRIVATE_BRIEF"; s.teamConfiguration = team
        try s.recordPreview(#"{"mode":"quick","calls":5,"roles":[],"note":"PRIVATE_PREVIEW"}"#)
        let plan = try LivePlan(session: s, claude: "/usr/bin/false", codex: "/usr/bin/false", limits: LiveLimits())
        var run = LiveRunResult(plan: plan); run.state = "failed"; run.error = "PRIVATE_RUN"; s.liveRuns = [run]
        let model = LocalModel(name: "fixture:small", digest: String(repeating: "a", count: 64), bytes: 2_000_000, localWeights: true)
        let local = try LocalTrialPlan(session: s, model: model)
        s.localReplies = [try SavedLocalReply(plan: local, reply: LocalTrialReply(text: "PRIVATE_LOCAL_REPLY", model: model.name, promptTokens: 1, outputTokens: 2, elapsedSeconds: 0, outputLimitReached: false))]
        s.decisions = [try RoundtableDecision(session: s, sourceRunID: run.id, choice: "Keep the original Butler", rationale: rationale,
            dissent: "Arm motion still needs visual review", nextSteps: "Inspect the complete pose transition"),
            try RoundtableDecision(session: s, choice: "PRIVATE_OTHER_DECISION", rationale: "", dissent: "", nextSteps: "")]
        s.prompt = "PRIVATE_LATER_QUESTION"
        return try await store.save(s)
    }
    private func follow(_ s: RoundtableSession, question: String = "What evidence would resolve the recorded dissent?") throws -> RoundtableFollowUp {
        try RoundtableFollowUp(session: s, decisionID: unwrap(s.decisions?.first?.id), nextQuestion: question)
    }
    private func sql(_ root: URL, _ query: String) throws {
        var db: OpaquePointer?; equal(sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }; equal(sqlite3_exec(db, query, nil, nil, nil), SQLITE_OK)
    }
    func testSelectedDecisionIsCompleteAndAllUnrelatedPrivateFieldsAreExcluded() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root), team = try TeamConfiguration.auto(providers: [.codex], catalog: [TeamModel(provider: .codex, model: "gpt-fixture", source: "fixture")], size: 2)
        let s = try await source(store, team: team), f = try follow(s)
        equal(f.source.decision, s.decisions?.first); equal(f.source.sessionRevision, s.revision)
        yes(f.question.contains(f.source.context)); yes(f.question.contains("not verified fact"))
        yes(f.question.contains("Arm motion still needs visual review")); yes(f.question.contains("Which Butler design"))
        equal(f.team, team); none(s.liveRuns?.first?.team)
        no(String(decoding: try JSONEncoder().encode(f), as: UTF8.self).contains("PRIVATE_"))
        let child = try f.makeSession(); equal(child, try f.makeSession())
        equal(child.id, f.id); equal(child.mode, "deep"); equal(child.objective, "plan")
        yes(child.notes.isEmpty); none(child.localPlanningBrief); none(child.previewJSON)
        none(child.localReplies); none(child.liveRuns); none(child.decisions)
        let saved = try await store.save(child, matchingFollowUp: f)
        equal(try await store.load(s.id), s); equal(try await RoundtableStore(root: root).followUp(for: saved.id), f)
        var edited = saved; edited.prompt = "Owner independently changed the child"; _ = try await store.save(edited)
        equal(try await store.followUp(for: child.id), f)
        do { _ = try await store.save(child, matchingFollowUp: f); XCTFail("Replay created or overwrote a child") } catch {}
        equal(try await store.list().count, 2)
    }
    func testStaleSourcePristineChildAndFuturePayloadRejectionsWriteNeitherRecord() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root), s = try await source(store), f = try follow(s)
        var child = try f.makeSession(); child.notes = "Unreviewed extra context"
        do { _ = try await store.save(child, matchingFollowUp: f); XCTFail("Accepted changed child") } catch {}
        var changed = s; changed.notes = "New saved note"; _ = try await store.save(changed)
        do { _ = try await store.save(f.makeSession(), matchingFollowUp: f); XCTFail("Accepted stale source") } catch {}
        none(try await store.followUp(for: f.id)); equal(try await store.list().count, 1)
        var value = try JSONSerialization.jsonObject(with: JSONEncoder().encode(f)) as! [String: Any]
        for mutation in [["version": 2], ["question": "Forged compiled question"], ["mode": "unknown"]] as [[String: Any]] {
            let bad = value.merging(mutation) { _, new in new }
            let decoded = try JSONDecoder().decode(RoundtableFollowUp.self, from: JSONSerialization.data(withJSONObject: bad))
            XCTAssertThrowsError(try decoded.validate())
        }
        value["source"] = NSNull()
        XCTAssertThrowsError(try JSONDecoder().decode(RoundtableFollowUp.self, from: JSONSerialization.data(withJSONObject: value)))
    }
    func testCloudLocalAndEncodedBoundsRefuseWithoutTruncationOrTransport() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root), s = try await source(store, rationale: String(repeating: "x", count: 8100))
        XCTAssertThrowsError(try follow(s))
        let model = TeamModel(provider: .ollama, model: "fixture:small", source: "fixture", digest: String(repeating: "a", count: 64), bytes: 2_000_000)
        let local = try TeamConfiguration.auto(providers: [.ollama], catalog: [model], size: 2)
        let localSource = try await source(store, team: local, rationale: String(repeating: "x", count: 3000))
        XCTAssertThrowsError(try follow(localSource)) { yes($0.localizedDescription.contains("4096")) }
        let escaped = try await source(store, rationale: String(repeating: "\u{1}", count: 3900))
        XCTAssertThrowsError(try follow(escaped)) { yes($0.localizedDescription.contains("32 KB")) }
        XCTAssertThrowsError(try follow(escaped, question: String(repeating: "🧶", count: 301)))
        XCTAssertThrowsError(try follow(escaped, question: " \n "))
        equal(try await store.list().count, 3)
    }
    func testCompetingWriterCommitsWhileCreationWaitsAndNoChildOrLineageIsLeft() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root), s = try await source(store), f = try follow(s)
        var db: OpaquePointer?; equal(sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        equal(sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        var changed = s; changed.revision += 1; changed.notes = "Competing committed writer"
        let hex = try JSONEncoder().encode(changed).map { String(format: "%02x", $0) }.joined()
        equal(sqlite3_exec(db, "UPDATE sessions SET revision=\(changed.revision),payload=x'\(hex)' WHERE id='\(s.id.uuidString)'", nil, nil, nil), SQLITE_OK)
        let started = Date(); let task = Task { try await store.save(f.makeSession(), matchingFollowUp: f) }
        try await Task.sleep(for: .milliseconds(150))
        equal(sqlite3_exec(db, "COMMIT", nil, nil, nil), SQLITE_OK)
        do { _ = try await task.value; XCTFail("Stale source committed") } catch {}
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(started), 0.15)
        equal(try await store.load(s.id), changed); none(try await store.followUp(for: f.id)); equal(try await store.list().count, 1)
    }
    func testCancellationAndLineageInsertFailureRollbackChild() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root), s = try await source(store), f = try follow(s)
        let cancelled = Task { while !Task.isCancelled { await Task.yield() }; return try await store.save(f.makeSession(), matchingFollowUp: f) }
        cancelled.cancel(); do { _ = try await cancelled.value; XCTFail("Cancelled creation saved") } catch {}
        // Force a real post-child-insert constraint failure. The whole transaction must roll back.
        try sql(root, "CREATE TABLE roundtable_followups (child_id TEXT PRIMARY KEY,source_id TEXT,payload BLOB CHECK(length(payload)<1))")
        do { _ = try await store.save(f.makeSession(), matchingFollowUp: f); XCTFail("Saved child without lineage") } catch {}
        equal(try await store.list().count, 1)
    }
    @MainActor func testLibraryCreatesReopensAndClearsLineageOnNewCopyAndProjectTransitions() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root), s = try await source(store), spy = FollowUpModelSpy(), library = RoundtableLibrary(root: root, liveService: spy)
        await library.open(s.id); library.editNotes("PRIVATE_UNSAVED_EDITS"); let replacing = library.draft
        let selected = try unwrap(await library.followUpSource(decisionID: unwrap(s.decisions?.first?.id), replacing: replacing))
        let f = try follow(selected), created = await library.createFollowUp(f, replacing: replacing)
        yes(created, library.error); equal(library.followUpOrigin, f); none(library.pendingLivePlan)
        no(library.hasUnsavedChanges); equal(try await store.load(s.id), s)
        let reopened = RoundtableLibrary(root: root, liveService: spy); await reopened.open(f.id)
        equal(reopened.followUpOrigin, f); yes(reopened.followUpWarning.isEmpty); none(reopened.pendingLivePlan)
        await reopened.prepareLive(claude: "/usr/bin/false", codex: "/usr/bin/false", limits: LiveLimits())
        let reviewedRun = try unwrap(reopened.pendingLivePlan); equal(reviewedRun.question, f.question)
        reopened.editInputs(prompt: "A changed follow-up question", mode: reopened.draft.mode, objective: "plan")
        none(reopened.pendingLivePlan); reopened.approveLive(reviewedRun); await reopened.waitForLive()
        await reopened.save(); equal(reopened.followUpOrigin, f)
        equal(try await store.followUp(for: f.id), f)
        await reopened.save(asNew: true); none(reopened.followUpOrigin); yes(reopened.followUpWarning.isEmpty)
        none(try await store.followUp(for: reopened.draft.id)); await reopened.open(f.id)
        reopened.newSession(); none(reopened.followUpOrigin)
        await reopened.open(f.id)
        let profile = try unwrap(ProjectProfiles.decode(Data(#"{"schema_version":1,"profiles":{"beaniekit":{"description":"Native app","review_gate":"Owner review","skills":[],"mcp":[],"cli":[]}}}"#.utf8)).first)
        let project = await reopened.createProjectSession(try ProjectStarter(profile: profile, task: "A separate starter"), replacing: reopened.draft)
        yes(project); none(reopened.followUpOrigin)
        equal(await spy.count(), 0)
    }
    @MainActor func testStaleCurrentDraftOrSourceKeepsEditsAndRevokesApproval() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root), s = try await source(store), spy = FollowUpModelSpy(), library = RoundtableLibrary(root: root, liveService: spy)
        await library.open(s.id); let f = try follow(s), original = library.draft
        library.editNotes("Keep unsaved edits")
        no(await library.createFollowUp(f, replacing: original)); equal(library.draft.notes, "Keep unsaved edits")
        let current = library.draft; var changed = s; changed.notes = "Other writer"; _ = try await store.save(changed)
        no(await library.createFollowUp(f, replacing: current)); equal(library.draft, current)
        none(try await store.followUp(for: f.id))
        await library.open(s.id); await library.prepareLive(claude: "/usr/bin/false", codex: "/usr/bin/false", limits: LiveLimits())
        let ticket = try unwrap(library.pendingLivePlan), snapshot = library.draft
        _ = await library.followUpSource(decisionID: try unwrap(s.decisions?.first?.id), replacing: snapshot)
        none(library.pendingLivePlan); library.approveLive(ticket); await library.waitForLive(); equal(await spy.count(), 0)
    }
    @MainActor func testCorruptOriginDoesNotPreventSessionOpenAndSourceNavigationIsGuarded() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root), s = try await source(store), f = try follow(s)
        _ = try await store.save(f.makeSession(), matchingFollowUp: f)
        let library = RoundtableLibrary(root: root); await library.open(f.id); let child = library.draft
        library.editNotes("Unsaved child")
        no(await library.openFollowUpSource(f, replacing: child)); equal(library.draft.notes, "Unsaved child")
        yes(await library.openFollowUpSource(f, replacing: library.draft)); equal(library.draft.id, s.id); none(library.followUpOrigin)
        try sql(root, "UPDATE roundtable_followups SET payload=x'7B7D' WHERE child_id='\(f.id.uuidString)'")
        await library.open(f.id)
        equal(library.draft.id, f.id); yes(library.error.isEmpty); no(library.followUpWarning.isEmpty); none(library.followUpOrigin)
        equal(try await store.load(f.id), child)
        await library.save(asNew: true); yes(library.followUpWarning.isEmpty)
    }
    func testWorkspaceCapacityFailureLeavesNoExtraChildAndPreservesSource() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root), s = try await source(store)
        for index in 0..<128 {
            let f = try follow(s, question: "Bounded follow-up \(index)")
            _ = try await store.save(f.makeSession(), matchingFollowUp: f)
        }
        let extra = try follow(s)
        do { _ = try await store.save(extra.makeSession(), matchingFollowUp: extra); XCTFail("Capacity was exceeded") } catch {
            yes(error.localizedDescription.contains("128"))
        }
        equal(try await store.list().count, 129); none(try await store.followUp(for: extra.id)); equal(try await store.load(s.id), s)
    }
    @MainActor func testMissingCurrentSourceRetainsChildAndHistoricalOrigin() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root), s = try await source(store), f = try follow(s)
        _ = try await store.save(f.makeSession(), matchingFollowUp: f)
        let library = RoundtableLibrary(root: root); await library.open(f.id); let child = library.draft
        try sql(root, "DELETE FROM sessions WHERE id='\(s.id.uuidString)'") // disposable fixture only
        no(await library.openFollowUpSource(f, replacing: child)); equal(library.draft, child); equal(library.followUpOrigin, f)
        yes(!library.error.isEmpty); equal(try await store.followUp(for: f.id), f)
    }
}
