import XCTest
import Darwin
@testable import BeanieKitCore

final class GuardianArchivePlanTests: XCTestCase {
    private func fixture() throws -> (URL, URL, URL, URL) {
        let temporary = try XCTUnwrap(realpath(NSTemporaryDirectory(), nil)); defer { free(temporary) }
        let base = URL(fileURLWithPath: String(cString: temporary)).appendingPathComponent("Archive plan \(UUID())")
        let root = base.appendingPathComponent("app"), source = base.appendingPathComponent("Captures"), destination = base.appendingPathComponent("Target")
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for marker in Set(Workspace.markers + ["guardian/archive_plan.py"]) {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: repo.appendingPathComponent(marker), to: file)
        }
        for path in [source, destination] { try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true) }
        try Data("synthetic capture".utf8).write(to: source.appendingPathComponent("capture.mp4"))
        try Data("protected document".utf8).write(to: source.appendingPathComponent("notes.txt"))
        return (base, root, source, destination)
    }
    private func scan(_ root: URL, _ source: URL, _ target: URL) async throws -> GuardianPlanSnapshot {
        let request = try GuardianPlanScanner.request(root: root.path, source: source.path, kind: .captures, destination: target.path)
        let result = await ScriptRunner.run(request)
        XCTAssertEqual(result.status, .succeeded, result.output)
        return try GuardianPlanScanner.decode(result, source: source.path, kind: .captures, destination: target.path)
    }
    func testRealScannerSaveReopenPreservesExactSnapshotAndRoundtableWriter() async throws {
        let (base, root, source, target) = try fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let snapshot = try await scan(root, source, target)
        XCTAssertEqual(snapshot.entries.count, 2); XCTAssertEqual(snapshot.candidateCount, 0) // New ctime protects generated files on the real clock.
        let value = try GuardianArchivePlan(snapshot: snapshot)
        let store = RoundtableStore(root: root); let saved = try await store.saveArchivePlan(value)
        _ = try await store.save(RoundtableSession())
        let reopened = try await RoundtableStore(root: root).archivePlans()
        XCTAssertEqual(reopened, [saved]); XCTAssertEqual(saved.snapshot, snapshot); XCTAssertEqual(saved.snapshotHash, snapshot.hash)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("local-data/guardian-fixtures").path))
    }
    @MainActor func testLoadOpenAndReopenNeverReadSavedSourcesOrGrantExecution() async throws {
        let (base, root, source, target) = try fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let snapshot = try await scan(root, source, target)
        let saved = try await RoundtableStore(root: root).saveArchivePlan(GuardianArchivePlan(snapshot: snapshot))
        try FileManager.default.moveItem(at: source, to: base.appendingPathComponent("source now unavailable"))
        let library = GuardianPlanLibrary(root: root, runner: { _ in XCTFail("Viewing invoked scanner"); return ScriptResult(status: .failed, exitCode: 1, output: "", truncated: false) })
        await library.load(); library.open(saved.id)
        XCTAssertEqual(library.draft, saved); XCTAssertEqual(library.source, snapshot.source); XCTAssertFalse(library.workPending)
        XCTAssertNil(library.draft?.lastCheck)
    }
    @MainActor func testExplicitSaveAndSeparateRechecksPreserveOriginalSnapshot() async throws {
        let (base, root, source, target) = try fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let library = GuardianPlanLibrary(root: root); await library.load(); library.source = source.path; library.destination = target.path
        library.scan(); await library.wait(); let preview = try XCTUnwrap(library.draft)
        XCTAssertEqual(preview.revision, 0)
        let before = try await RoundtableStore(root: root).archivePlans(); XCTAssertTrue(before.isEmpty)
        library.savePreview(id: preview.id, hash: "stale"); XCTAssertFalse(library.busy)
        library.savePreview(id: preview.id, hash: preview.snapshotHash); await library.wait()
        var saved = try XCTUnwrap(library.draft); XCTAssertEqual(saved.revision, 1)
        library.recheck(id: saved.id, revision: saved.revision); await library.wait()
        saved = try XCTUnwrap(library.draft); XCTAssertEqual(saved.lastCheck?.state, "matches", library.error)
        XCTAssertEqual(saved.snapshot, preview.snapshot)
        try Data("changed capture".utf8).write(to: source.appendingPathComponent("capture.mp4"))
        library.recheck(id: saved.id, revision: saved.revision); await library.wait()
        saved = try XCTUnwrap(library.draft); XCTAssertEqual(saved.lastCheck?.state, "changed")
        XCTAssertEqual(saved.snapshotHash, preview.snapshotHash); XCTAssertEqual(saved.snapshot, preview.snapshot)
        try FileManager.default.moveItem(at: source, to: base.appendingPathComponent("removed source"))
        library.recheck(id: saved.id, revision: saved.revision); await library.wait()
        XCTAssertEqual(library.draft?.lastCheck?.state, "unavailable")
    }
    @MainActor func testChangedInputsAndSaveConflictsNeverOverwriteSavedSnapshot() async throws {
        let (base, root, source, target) = try fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let library = GuardianPlanLibrary(root: root); await library.load(); library.source = source.path; library.destination = target.path
        library.scan(); await library.wait(); let preview = try XCTUnwrap(library.draft)
        library.source += "/different"; XCTAssertNil(library.draft)
        library.savePreview(id: preview.id, hash: preview.snapshotHash); XCTAssertFalse(library.busy)
        let saved = try await RoundtableStore(root: root).saveArchivePlan(preview)
        await library.load(); library.open(saved.id)
        var edited = saved; edited.lastCheck = .init(state: "unavailable", message: "Other window check")
        let newer = try await RoundtableStore(root: root).saveArchivePlan(edited)
        library.recheck(id: saved.id, revision: saved.revision); await library.wait()
        XCTAssertTrue(library.saveFailed); let retained = try await RoundtableStore(root: root).archivePlans(); XCTAssertEqual(retained, [newer])
        await library.load(); XCTAssertFalse(library.saveFailed)
    }
    func testMalformedOrFutureRecordsAndOverflowAreRejected() async throws {
        let (base, root, source, target) = try fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let snapshot = try await scan(root, source, target)
        var value = try GuardianArchivePlan(snapshot: snapshot); value.revision = Int.max
        XCTAssertThrowsError(try value.validate())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
        object["revision"] = 0; object["recordVersion"] = 2
        let future = try JSONDecoder().decode(GuardianArchivePlan.self, from: JSONSerialization.data(withJSONObject: object)); XCTAssertThrowsError(try future.validate())
        var bad = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as? [String: Any])
        bad["mutationsEnabled"] = true
        let executable = try JSONDecoder().decode(GuardianPlanSnapshot.self, from: JSONSerialization.data(withJSONObject: bad)); XCTAssertThrowsError(try executable.validate())
        bad["mutationsEnabled"] = false; bad["candidateCount"] = 1
        let wrongTotal = try JSONDecoder().decode(GuardianPlanSnapshot.self, from: JSONSerialization.data(withJSONObject: bad)); XCTAssertThrowsError(try wrongTotal.validate())
    }
    @MainActor func testCancelledScanNeverCreatesSavedPlan() async throws {
        let (base, root, source, _) = try fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let library = GuardianPlanLibrary(root: root, runner: { request in
            await ScriptRunner.run(ProcessRequest(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"], directory: request.directory, timeout: 12))
        })
        await library.load(); library.source = source.path; library.scan()
        try await Task.sleep(nanoseconds: 100_000_000); library.cancel(); await library.wait()
        XCTAssertNil(library.draft); XCTAssertFalse(library.busy)
        let records = try await RoundtableStore(root: root).archivePlans(); XCTAssertTrue(records.isEmpty)
    }
}
