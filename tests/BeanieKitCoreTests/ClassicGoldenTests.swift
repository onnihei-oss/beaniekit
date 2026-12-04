import XCTest
import CSQLite
@testable import BeanieKitCore

/// Migration safety net for the Classic team engine. The fixtures were generated once from the
/// pre-migration code (run with BEANIEKIT_WRITE_GOLDEN=1, filter ClassicGoldenTests/testWriteGolden)
/// and must keep loading, saving and re-running identically.
private actor GoldenClient: TeamTurnExecuting {
    private(set) var prompts: [String] = []
    func turn(plan: LivePlan, index: Int, model: TeamModel, prompt: String) async throws -> TeamTurnReply {
        prompts.append(prompt)
        return TeamTurnReply(text: "GOLDEN REPLY \(index) from \(model.model)", reportedModel: model.model, tokens: 100 + index)
    }
}

final class ClassicGoldenTests: XCTestCase {
    private let sessionID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let runID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private let decisionID = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
    private let created = Date(timeIntervalSince1970: 1_700_000_000)
    private let updated = Date(timeIntervalSince1970: 1_700_000_600)

    private func fixture() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Classic golden \(UUID())")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        return root
    }
    private func team() throws -> TeamConfiguration {
        let catalog = [TeamModel(provider: .claude, model: "claude-opus-5-5", source: "GOLDEN FIXTURE"),
                       TeamModel(provider: .codex, model: "gpt-golden-a", source: "GOLDEN FIXTURE"),
                       TeamModel(provider: .codex, model: "gpt-golden-b", source: "GOLDEN FIXTURE")]
        return try TeamConfiguration.auto(providers: [.claude, .codex], catalog: catalog, size: 3, peerDiscussion: true)
    }
    private func plan(for session: RoundtableSession) throws -> LivePlan {
        let team = try XCTUnwrap(session.teamConfiguration)
        var limits = LiveLimits(); limits.maxCalls = team.callCount
        return try LivePlan(session: session, claude: "/bin/sh", codex: "/bin/sh", limits: limits, team: team)
    }
    private func dir() -> URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures") }
    private func golden(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }
    private func rawPayload(_ root: URL, _ id: UUID) throws -> Data {
        var db: OpaquePointer?; XCTAssertEqual(sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?; sqlite3_prepare_v2(db, "SELECT payload FROM sessions WHERE id = '\(id.uuidString)'", -1, &stmt, nil); defer { sqlite3_finalize(stmt) }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW)
        return Data(bytes: sqlite3_column_blob(stmt, 0), count: Int(sqlite3_column_bytes(stmt, 0)))
    }
    private func rawRow(_ root: URL, _ id: UUID) throws -> (revision: Int, userVersion: Int) {
        var db: OpaquePointer?; XCTAssertEqual(sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?; sqlite3_prepare_v2(db, "SELECT revision,(SELECT user_version FROM pragma_user_version) FROM sessions WHERE id = '\(id.uuidString)'", -1, &stmt, nil); defer { sqlite3_finalize(stmt) }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW)
        return (Int(sqlite3_column_int(stmt, 0)), Int(sqlite3_column_int(stmt, 1)))
    }
    private func insertRaw(_ root: URL, id: UUID, revision: Int, payload: Data) throws {
        var db: OpaquePointer?; XCTAssertEqual(sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let hex = payload.map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(sqlite3_exec(db, "INSERT INTO sessions (id, revision, payload) VALUES ('\(id.uuidString)', \(revision), x'\(hex)')", nil, nil, nil), SQLITE_OK)
    }

    /// One-off generator; skipped unless BEANIEKIT_WRITE_GOLDEN=1.
    func testWriteGolden() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BEANIEKIT_WRITE_GOLDEN"] == "1", "generator only")
        var session = RoundtableSession()
        session.id = sessionID; session.title = "Classic golden"; session.createdAt = created
        session.teamConfiguration = try team()
        let live = try plan(for: session)
        var run = await TeamRoundtableService(client: GoldenClient()).execute(plan: live)
        XCTAssertEqual(run.state, "complete")
        run.runID = runID; run.elapsedSeconds = 1.5
        session.liveRuns = [run]
        session.notes = "Golden notes ää 🧶\n$(touch never)"
        session.localPlanningBrief = "Golden local brief"
        try session.recordPreview(#"{"mode":"quick","calls":5,"roles":[],"note":"offline preview"}"#)
        let localModel = LocalModel(name: "fixture:small", digest: String(repeating: "a", count: 64), bytes: 20_000_000, localWeights: true)
        let localPlan = try LocalTrialPlan(session: session, model: localModel, brief: "Golden local brief")
        session.localReplies = [try SavedLocalReply(plan: localPlan, reply: LocalTrialReply(text: "GOLDEN LOCAL REPLY", model: localModel.name, promptTokens: nil,
            outputTokens: 12, elapsedSeconds: 1.25, outputLimitReached: false), completedAt: Date(timeIntervalSince1970: 1_700_000_200))]
        let decisionJSON = """
        {"id":"\(decisionID)","confirmedAt":1700000300,"question":"\(session.prompt)","sourceRunID":"\(runID)","choice":"Golden choice","rationale":"Golden rationale","dissent":"Golden dissent","nextSteps":"Golden steps"}
        """
        session.decisions = [try JSONDecoder().decode(RoundtableDecision.self, from: Data(decisionJSON.utf8))]
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        _ = try await RoundtableStore(root: root).save(session)
        var saved = try JSONDecoder().decode(RoundtableSession.self, from: rawPayload(root, sessionID))
        saved.updatedAt = updated
        try FileManager.default.createDirectory(at: dir(), withIntermediateDirectories: true)
        try JSONEncoder().encode(saved).write(to: dir().appendingPathComponent("classic-v7-session.json"))
        // Re-run the reopened session's plan and record the exact prompt order.
        let client = GoldenClient()
        _ = await TeamRoundtableService(client: client).execute(plan: try plan(for: saved))
        let prompts = await client.prompts
        try JSONEncoder().encode(prompts).write(to: dir().appendingPathComponent("classic-v7-prompts.json"))
    }

    @MainActor func testClassicGoldenSessionReopensUnchanged() async throws {
        let data = try golden("classic-v7-session")
        let expected = try JSONDecoder().decode(RoundtableSession.self, from: data)
        XCTAssertEqual(expected.payloadVersion, 7); XCTAssertEqual(expected.revision, 1)
        XCTAssertEqual(expected.liveRuns?.count, 1); XCTAssertEqual(expected.decisions?.count, 1)
        XCTAssertEqual(expected.notes, "Golden notes ää 🧶\n$(touch never)"); XCTAssertEqual(expected.localPlanningBrief, "Golden local brief")
        XCTAssertNotNil(expected.previewJSON); XCTAssertEqual(expected.localReplies?.count, 1)
        XCTAssertEqual(expected.teamConfiguration?.members.count, 3); XCTAssertEqual(expected.teamConfiguration?.discusses, true)
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        _ = try await store.list()
        try insertRaw(root, id: expected.id, revision: expected.revision, payload: data)
        let loaded = try await store.load(expected.id)
        XCTAssertEqual(loaded, expected)
        // Saving again bumps revision and updatedAt only, and rewrites the payload as version 7.
        let saved = try await store.save(loaded)
        XCTAssertEqual(saved.revision, expected.revision + 1); XCTAssertGreaterThan(saved.updatedAt, expected.updatedAt)
        var normalised = saved; normalised.revision = expected.revision; normalised.updatedAt = expected.updatedAt
        XCTAssertEqual(normalised, expected)
        let raw = try rawPayload(root, expected.id)
        // JSON tree comparison: golden raw JSON vs re-saved raw JSON, ignoring only revision and updatedAt.
        func tree(_ data: Data) throws -> NSDictionary {
            let object = try JSONSerialization.jsonObject(with: data) as! NSDictionary
            let copy = NSMutableDictionary(dictionary: object); copy.removeObject(forKey: "revision"); copy.removeObject(forKey: "updatedAt"); return copy
        }
        XCTAssertEqual(try tree(raw), try tree(data))
        let again = try JSONDecoder().decode(RoundtableSession.self, from: raw)
        XCTAssertEqual(again.payloadVersion, 7); XCTAssertEqual(again, saved)
        let row = try rawRow(root, expected.id); XCTAssertEqual(row.revision, expected.revision + 1); XCTAssertEqual(row.userVersion, 7)
        let reloaded = try await store.load(expected.id); XCTAssertEqual(reloaded, saved)
    }

    func testClassicGoldenSessionRerunsIdentically() async throws {
        let expected = try JSONDecoder().decode(RoundtableSession.self, from: golden("classic-v7-session"))
        let goldenPrompts = try JSONDecoder().decode([String].self, from: golden("classic-v7-prompts"))
        let goldenRun = try XCTUnwrap(expected.liveRuns?.first)
        XCTAssertEqual(goldenPrompts.count, 8)
        let client = GoldenClient()
        let run = await TeamRoundtableService(client: client).execute(plan: try plan(for: expected))
        let prompts = await client.prompts
        XCTAssertEqual(prompts, goldenPrompts)
        XCTAssertEqual(run.state, "complete"); XCTAssertEqual(run.turns, goldenRun.turns)
        XCTAssertEqual(run.team, goldenRun.team); XCTAssertEqual(run.reportedTokens, goldenRun.reportedTokens)
        XCTAssertEqual(run.callsStarted, goldenRun.callsStarted); XCTAssertEqual(run.usageUnknown, goldenRun.usageUnknown)
        XCTAssertNotEqual(run.runID, goldenRun.runID)
    }
    // Version 5 databases are already covered by AutoTeamTests.testVersionFiveMigrationPreservesLegacyRowsAndBlocksOldWriter.
}
