import XCTest
import CSQLite
@testable import BeanieKitCore

final class TableStorageTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Table storage \(UUID())")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        return root
    }
    private func dbPath(_ root: URL) -> String { root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path }
    private func scalar(_ root: URL, _ query: String) -> Int {
        var db: OpaquePointer?; XCTAssertEqual(sqlite3_open(dbPath(root), &db), SQLITE_OK); defer { sqlite3_close(db) }
        var stmt: OpaquePointer?; XCTAssertEqual(sqlite3_prepare_v2(db, query, -1, &stmt, nil), SQLITE_OK); defer { sqlite3_finalize(stmt) }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW)
        return Int(sqlite3_column_int(stmt, 0))
    }
    private func rawPayload(_ root: URL, _ id: UUID) -> Data {
        var db: OpaquePointer?; XCTAssertEqual(sqlite3_open(dbPath(root), &db), SQLITE_OK); defer { sqlite3_close(db) }
        var stmt: OpaquePointer?; sqlite3_prepare_v2(db, "SELECT payload FROM sessions WHERE id = '\(id.uuidString)'", -1, &stmt, nil); defer { sqlite3_finalize(stmt) }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW)
        return Data(bytes: sqlite3_column_blob(stmt, 0), count: Int(sqlite3_column_bytes(stmt, 0)))
    }
    private func tableCount(_ root: URL) -> Int {
        scalar(root, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name LIKE 'roundtable_table_%'")
    }

    func testSideTablesRoundTripInInsertionOrderAndSetupReplaces() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let session = try await store.save(RoundtableSession())
        let other = try await store.save(RoundtableSession())
        let a = UUID(), b = UUID(), c = UUID()
        let first = try await store.saveTableRunPayload(runID: a, sessionID: session.id, payload: Data("A1".utf8), expectedRevision: nil)
        XCTAssertEqual(first, 1)
        _ = try await store.saveTableRunPayload(runID: b, sessionID: session.id, payload: Data("B1".utf8), expectedRevision: nil)
        _ = try await store.saveTableRunPayload(runID: c, sessionID: other.id, payload: Data("C1".utf8), expectedRevision: nil)
        let second = try await store.saveTableRunPayload(runID: a, sessionID: session.id, payload: Data("A2".utf8), expectedRevision: 1)
        XCTAssertEqual(second, 2)
        let rows = try await store.tableRunPayloads(sessionID: session.id)
        XCTAssertEqual(rows.map(\.runID), [a, b]); XCTAssertEqual(rows.map(\.revision), [2, 1])
        XCTAssertEqual(rows.map { String(decoding: $0.payload, as: UTF8.self) }, ["A2", "B1"])
        let missing = try await store.tableSetupPayload(sessionID: session.id); XCTAssertNil(missing)
        try await store.saveTableSetupPayload(sessionID: session.id, payload: Data("S1".utf8))
        try await store.saveTableSetupPayload(sessionID: session.id, payload: Data("S2".utf8))
        let setup = try await store.tableSetupPayload(sessionID: session.id); XCTAssertEqual(setup, Data("S2".utf8))
        // A fresh store instance sees the same rows, and the schema version is unchanged.
        let again = try await RoundtableStore(root: root).tableRunPayloads(sessionID: session.id); XCTAssertEqual(again.count, 2)
        XCTAssertEqual(scalar(root, "SELECT user_version FROM pragma_user_version"), 7)
    }

    func testRevisionConflictsAreRejectedWithoutOverwrite() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let session = try await store.save(RoundtableSession()); let run = UUID()
        _ = try await store.saveTableRunPayload(runID: run, sessionID: session.id, payload: Data("one".utf8), expectedRevision: nil)
        _ = try await store.saveTableRunPayload(runID: run, sessionID: session.id, payload: Data("two".utf8), expectedRevision: 1)
        do { _ = try await store.saveTableRunPayload(runID: run, sessionID: session.id, payload: Data("stale".utf8), expectedRevision: 1); XCTFail("stale revision accepted") } catch {}
        do { _ = try await store.saveTableRunPayload(runID: run, sessionID: session.id, payload: Data("dup".utf8), expectedRevision: nil); XCTFail("duplicate insert accepted") } catch {}
        do { _ = try await store.saveTableRunPayload(runID: UUID(), sessionID: session.id, payload: Data("ghost".utf8), expectedRevision: 1); XCTFail("update of absent row accepted") } catch {}
        do { _ = try await store.saveTableRunPayload(runID: UUID(), sessionID: UUID(), payload: Data("x".utf8), expectedRevision: nil); XCTFail("unknown session accepted") } catch {}
        let rows = try await store.tableRunPayloads(sessionID: session.id)
        XCTAssertEqual(rows.count, 1); XCTAssertEqual(rows[0].revision, 2); XCTAssertEqual(rows[0].payload, Data("two".utf8))
    }

    func testOversizePayloadsAreRejectedAndLimitsAreInclusive() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let session = try await store.save(RoundtableSession())
        do { _ = try await store.saveTableRunPayload(runID: UUID(), sessionID: session.id, payload: Data(count: 1_000_001), expectedRevision: nil); XCTFail("oversize run accepted") } catch {}
        do { try await store.saveTableSetupPayload(sessionID: session.id, payload: Data(count: 200_001)); XCTFail("oversize setup accepted") } catch {}
        let runs = try await store.tableRunPayloads(sessionID: session.id); XCTAssertTrue(runs.isEmpty)
        let setup = try await store.tableSetupPayload(sessionID: session.id); XCTAssertNil(setup)
        _ = try await store.saveTableRunPayload(runID: UUID(), sessionID: session.id, payload: Data(count: 1_000_000), expectedRevision: nil)
        try await store.saveTableSetupPayload(sessionID: session.id, payload: Data(count: 200_000))
    }

    func testReadsOnAFreshDatabaseDoNotCreateTables() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let id = UUID()
        let runs = try await store.tableRunPayloads(sessionID: id); XCTAssertTrue(runs.isEmpty)
        let setup = try await store.tableSetupPayload(sessionID: id); XCTAssertNil(setup)
        XCTAssertEqual(tableCount(root), 0)
        XCTAssertEqual(scalar(root, "SELECT user_version FROM pragma_user_version"), 7)
        _ = try await store.save(RoundtableSession())
        XCTAssertEqual(tableCount(root), 0)
    }

    func testSessionWithoutRefsStaysPayloadVersionSevenWithNoRefsKey() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        var draft = RoundtableSession(); XCTAssertEqual(draft.requiredPayloadVersion, 7)
        let saved = try await store.save(draft)
        XCTAssertEqual(saved.payloadVersion, 7)
        let json = String(decoding: rawPayload(root, saved.id), as: UTF8.self)
        XCTAssertFalse(json.contains("tableRunRefs")); XCTAssertTrue(json.contains("\"payloadVersion\":7"))
        draft = saved
        let again = try await store.save(draft); XCTAssertEqual(again.payloadVersion, 7)
    }

    func testSessionWithRefsSavesAsVersionEightAndRoundTrips() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        var session = try await store.save(RoundtableSession())
        let ref = TableRunRef(id: UUID(), question: session.prompt)
        try session.recordTableRunRef(ref)
        XCTAssertEqual(session.requiredPayloadVersion, 8)
        try session.recordTableRunRef(ref); XCTAssertEqual(session.tableRunRefs, [ref])
        XCTAssertThrowsError(try session.recordTableRunRef(TableRunRef(id: ref.id, question: "different")))
        let saved = try await store.save(session)
        XCTAssertEqual(saved.payloadVersion, 8); XCTAssertEqual(saved.tableRunRefs, [ref])
        let loaded = try await store.load(saved.id); XCTAssertEqual(loaded, saved)
        XCTAssertTrue(String(decoding: rawPayload(root, saved.id), as: UTF8.self).contains("tableRunRefs"))
        XCTAssertEqual(scalar(root, "SELECT user_version FROM pragma_user_version"), 7)
    }

    func testPayloadVersionSevenWithRefsAndOversizeRefsAreRejected() throws {
        var session = RoundtableSession()
        try session.recordTableRunRef(TableRunRef(id: UUID(), question: "q"))
        XCTAssertEqual(session.payloadVersion, 8)
        session.payloadVersion = 7
        XCTAssertThrowsError(try session.validate())
        session.payloadVersion = 8; XCTAssertNoThrow(try session.validate())
        var big = RoundtableSession()
        XCTAssertThrowsError(try big.recordTableRunRef(TableRunRef(id: UUID(), question: String(repeating: "x", count: 8193))))
        for _ in 0..<50 { try big.recordTableRunRef(TableRunRef(id: UUID(), question: "q")) }
        XCTAssertThrowsError(try big.recordTableRunRef(TableRunRef(id: UUID(), question: "q")))
    }

    func testDecisionSourcedFromATableRefValidatesAndNeedsMatchingQuestion() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        var session = try await store.save(RoundtableSession())
        let ref = TableRunRef(id: UUID(), question: "A table question")
        XCTAssertThrowsError(try RoundtableDecision(session: session, sourceRunID: ref.id, choice: "c", rationale: "", dissent: "", nextSteps: ""))
        try session.recordTableRunRef(ref)
        let decision = try RoundtableDecision(session: session, sourceRunID: ref.id, choice: "Go", rationale: "r", dissent: "", nextSteps: "")
        XCTAssertEqual(decision.question, ref.question)
        session.decisions = [decision]
        let saved = try await store.save(session)
        XCTAssertEqual(saved.payloadVersion, 8); XCTAssertEqual(saved.decisions?.count, 1)
        let loaded = try await store.load(saved.id); XCTAssertEqual(loaded, saved)
        // Without the ref the same decision no longer validates.
        var bare = loaded; bare.tableRunRefs = nil; bare.payloadVersion = 7
        XCTAssertThrowsError(try bare.validate())
    }

    func testAtMostFiftyTableRunsPerSession() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let session = try await store.save(RoundtableSession()); let other = try await store.save(RoundtableSession())
        for n in 0..<50 { _ = try await store.saveTableRunPayload(runID: UUID(), sessionID: session.id, payload: Data("r\(n)".utf8), expectedRevision: nil) }
        do { _ = try await store.saveTableRunPayload(runID: UUID(), sessionID: session.id, payload: Data("51".utf8), expectedRevision: nil); XCTFail("51st run accepted") } catch {}
        _ = try await store.saveTableRunPayload(runID: UUID(), sessionID: other.id, payload: Data("o".utf8), expectedRevision: nil)
        let rows = try await store.tableRunPayloads(sessionID: session.id)
        XCTAssertEqual(rows.count, 50)
        let first = rows[0]
        let updated = try await store.saveTableRunPayload(runID: first.runID, sessionID: session.id, payload: Data("again".utf8), expectedRevision: first.revision)
        XCTAssertEqual(updated, 2, "updates of existing rows are not blocked by the cap")
        let others = try await store.tableRunPayloads(sessionID: other.id); XCTAssertEqual(others.count, 1)
    }
}
