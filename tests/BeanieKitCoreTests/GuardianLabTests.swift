import XCTest
import CSQLite
@testable import BeanieKitCore

final class GuardianLabTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Guardian samples \(UUID())")
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for marker in Set(Workspace.markers + ["guardian/fixture_archive.py"]) {
            let dest = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: repo.appendingPathComponent(marker), to: dest)
        }
        return root
    }
    private func prepare(_ root: URL, scenario: GuardianJob.Scenario = .healthy) async throws -> GuardianJob {
        let id = UUID()
        let result = await ScriptRunner.run(try GuardianWorker.request(root: root.path, id: id, phase: .prepare, scenario: scenario, hash: nil))
        let reply = try GuardianWorker.decode(result, id: id, phase: .prepare)
        return try GuardianJob(id: id, scenario: scenario, plan: XCTUnwrap(reply.plan), planHash: XCTUnwrap(reply.planHash))
    }
    @MainActor func testRealApprovedCopyVerifyRestoreAndOwnerReviewPersistIndependently() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let lab = GuardianLab(root: root); await lab.load(); lab.prepare(.healthy); await lab.wait()
        let planned = try XCTUnwrap(lab.current); XCTAssertEqual(planned.execution, .awaitingApproval)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("local-data/guardian-fixtures/\(planned.id.uuidString.lowercased())/archive/capture-a.fixture").path))
        lab.approve(id: planned.id, revision: planned.revision, hash: planned.planHash); await lab.wait()
        let completed = try XCTUnwrap(lab.current)
        XCTAssertEqual(completed.execution, .completed, lab.error); XCTAssertEqual(completed.validation, .restoreVerified)
        XCTAssertEqual(completed.review, .pending); XCTAssertEqual(completed.evidence.count, 3)
        let copyEvent = try XCTUnwrap(completed.events.first { $0.key == "copyFinished" }); XCTAssertTrue(copyEvent.message.contains("not yet verified"))
        let reopened = GuardianLab(root: root); await reopened.load()
        XCTAssertEqual(reopened.current, completed)
        reopened.approve(id: completed.id, revision: completed.revision, hash: completed.planHash)
        XCTAssertTrue(reopened.error.contains("stale")); XCTAssertFalse(reopened.busy)
        reopened.accept(id: completed.id, revision: completed.revision); await reopened.wait()
        XCTAssertEqual(reopened.current?.review, .accepted)
        let disk = try await RoundtableStore(root: root).guardianJobs(); XCTAssertEqual(disk.first?.review, .accepted)
    }
    @MainActor func testDamagedArchiveIsFailedNeverRestoreVerifiedAndCannotBeAccepted() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let lab = GuardianLab(root: root); await lab.load(); lab.prepare(.damaged); await lab.wait()
        let job = try XCTUnwrap(lab.current); lab.approve(id: job.id, revision: job.revision, hash: job.planHash); await lab.wait()
        XCTAssertEqual(lab.current?.execution, .failed); XCTAssertEqual(lab.current?.validation, .failed)
        XCTAssertTrue(lab.current?.issue.contains("checksumMismatch") == true); XCTAssertEqual(lab.current?.review, .pending)
        XCTAssertFalse(lab.current?.canAccept ?? true)
        let recovery = root.appendingPathComponent("local-data/guardian-fixtures/\(job.id.uuidString.lowercased())/recovery")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: recovery.path).isEmpty)
    }
    @MainActor func testStaleApprovalNeverCopiesAndDuplicateDispatchIsConsumed() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let lab = GuardianLab(root: root); await lab.load(); lab.prepare(.healthy); await lab.wait()
        let job = try XCTUnwrap(lab.current)
        lab.approve(id: job.id, revision: job.revision - 1, hash: job.planHash)
        XCTAssertFalse(lab.busy); XCTAssertEqual(lab.current?.execution, .awaitingApproval)
        lab.approve(id: job.id, revision: job.revision, hash: job.planHash)
        lab.approve(id: job.id, revision: job.revision, hash: job.planHash); await lab.wait()
        XCTAssertEqual(lab.current?.execution, .completed)
        XCTAssertEqual(lab.current?.events.filter { $0.key == "approved" }.count, 1)
    }
    func testStoreConflictDedupAndRoundtableCompatibilityWithoutSchemaChange() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let session = try await store.save(RoundtableSession())
        var job = try await store.saveGuardianJob(prepare(root))
        job.append("same", "first"); job.append("same", "duplicate ignored")
        let newer = try await store.saveGuardianJob(job)
        do { _ = try await store.saveGuardianJob(job); XCTFail("Stale write accepted") } catch {}
        let reopened = try await store.guardianJobs(); XCTAssertEqual(reopened, [newer]); XCTAssertEqual(newer.events.filter { $0.key == "same" }.count, 1)
        var oldSession = session; oldSession.notes = "Existing Roundtable writer still works"
        _ = try await RoundtableStore(root: root).save(oldSession)
        let retained = try await store.guardianJobs(); XCTAssertEqual(retained, [newer])
        var db: OpaquePointer?; XCTAssertEqual(sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }; var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &stmt, nil), SQLITE_OK); defer { sqlite3_finalize(stmt) }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW); XCTAssertEqual(sqlite3_column_int(stmt, 0), 7)
    }
    @MainActor func testReopenInterruptedDoesNotResumeAndReadOnlyReconcileCannotRepair() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root); var job = try await prepare(root)
        job.execution = .running; job.phase = .copy; _ = try await store.saveGuardianJob(job)
        let lab = GuardianLab(root: root); await lab.load()
        let stopped = try XCTUnwrap(lab.current); XCTAssertEqual(stopped.execution, .interrupted); XCTAssertEqual(stopped.validation, .unknown)
        let archive = root.appendingPathComponent("local-data/guardian-fixtures/\(job.id.uuidString.lowercased())/archive")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: archive.path).isEmpty)
        lab.reconcile(id: stopped.id, revision: stopped.revision); await lab.wait()
        XCTAssertEqual(lab.current?.execution, .interrupted); XCTAssertEqual(lab.current?.validation, .unknown)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: archive.path).isEmpty)
    }
    @MainActor func testFinishedBytesReconcileAfterLostCheckpointWithoutCopyOrApprovalReplay() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root); var job = try await prepare(root)
        for phase in [GuardianJob.Phase.copy, .verify, .restore] {
            _ = try GuardianWorker.decode(await ScriptRunner.run(try GuardianWorker.request(root: root.path, id: job.id, phase: phase, scenario: job.scenario, hash: job.planHash)), id: job.id, phase: phase)
        }
        job.execution = .running; job.phase = .restore; _ = try await store.saveGuardianJob(job)
        let lab = GuardianLab(root: root); await lab.load(); let stopped = try XCTUnwrap(lab.current)
        lab.reconcile(id: stopped.id, revision: stopped.revision); await lab.wait()
        XCTAssertEqual(lab.current?.execution, .completed); XCTAssertEqual(lab.current?.validation, .restoreVerified)
        XCTAssertEqual(lab.current?.review, .pending)
    }
    @MainActor func testCancellationPersistsUnknownOutcomeNoAutomaticRetry() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let job = try await prepare(root); _ = try await RoundtableStore(root: root).saveGuardianJob(job)
        let lab = GuardianLab(root: root, runner: { request in
            // An actual isolated sleeping process tests cancellation through the existing runner.
            await ScriptRunner.run(ProcessRequest(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"], directory: request.directory, timeout: 12))
        })
        await lab.load(); let saved = try XCTUnwrap(lab.current)
        lab.approve(id: saved.id, revision: saved.revision, hash: saved.planHash)
        try await Task.sleep(nanoseconds: 100_000_000); lab.cancel(); await lab.wait()
        XCTAssertFalse(lab.busy); XCTAssertEqual(lab.current?.execution, .interrupted, lab.error)
        let reopened = GuardianLab(root: root); await reopened.load()
        XCTAssertEqual(reopened.current?.execution, .interrupted); XCTAssertEqual(reopened.current?.review, .pending)
    }
    func testInvalidCompletionAndForgedMetadataDoNotBecomeEvidence() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        var job = try await prepare(root); job.execution = .completed
        XCTAssertThrowsError(try job.validate())
        job.validation = .restoreVerified; XCTAssertThrowsError(try job.validate())
        let result = ScriptResult(status: .succeeded, exitCode: 0, output: "{\"ok\":true,\"jobID\":\"spoof\",\"phase\":\"restore\"}", truncated: false)
        XCTAssertThrowsError(try GuardianWorker.decode(result, id: job.id, phase: .restore))
    }
    @MainActor func testConflictingApprovalCheckpointStopsBeforeAnyCopy() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let lab = GuardianLab(root: root); await lab.load(); lab.prepare(.healthy); await lab.wait()
        let old = try XCTUnwrap(lab.current)
        var other = old; other.append("otherWindow", "Newer checkpoint")
        _ = try await RoundtableStore(root: root).saveGuardianJob(other)
        lab.approve(id: old.id, revision: old.revision, hash: old.planHash); await lab.wait()
        XCTAssertTrue(lab.unsaved); XCTAssertTrue(lab.error.contains("changed"))
        let path = root.appendingPathComponent("local-data/guardian-fixtures/\(old.id.uuidString.lowercased())/archive")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: path.path).isEmpty)
        await lab.load(); XCTAssertFalse(lab.unsaved); XCTAssertEqual(lab.current?.execution, .awaitingApproval)
    }
    func testConcurrentFutureUpgradeCannotBeDowngradedByLegacyOpener() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        _ = try await RoundtableStore(root: root).save(RoundtableSession())
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "PRAGMA user_version=5; BEGIN IMMEDIATE; PRAGMA user_version=8", nil, nil, nil), SQLITE_OK)
        // The reader can inspect v5, then waits for the competing migration's write lock.
        let reader = Task { try await RoundtableStore(root: root).list() }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(sqlite3_exec(db, "COMMIT", nil, nil, nil), SQLITE_OK)
        do { _ = try await reader.value; XCTFail("Legacy opener accepted a future schema") } catch {}
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &stmt, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW); XCTAssertEqual(sqlite3_column_int(stmt, 0), 8)
    }
    func testConcurrentFirstLaunchAcrossStoreActorsCreatesOneRecognizedDatabase() async throws {
        for _ in 0..<8 {
            let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
            try await withThrowingTaskGroup(of: Void.self) { group in
                for index in 0..<8 {
                    group.addTask {
                        let store = RoundtableStore(root: root)
                        if index.isMultiple(of: 2) { _ = try await store.list() }
                        else { _ = try await store.guardianJobs() }
                    }
                }
                try await group.waitForAll()
            }
            let store = RoundtableStore(root: root)
            let saved = try await store.save(RoundtableSession())
            let reopened = try await store.load(saved.id); XCTAssertEqual(reopened, saved)
        }
    }
    @MainActor func testPreparationReadinessIsExplicitUntilSuccessfulLoad() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let lab = GuardianLab(root: root); XCTAssertFalse(lab.canPrepare)
        await lab.load(); XCTAssertTrue(lab.canPrepare)
        lab.prepare(.healthy); XCTAssertFalse(lab.canPrepare); await lab.wait()
        XCTAssertTrue(lab.canPrepare); XCTAssertEqual(lab.current?.execution, .awaitingApproval)
    }
    @MainActor func testReadFailureDoesNotCreateUnsavedWorkOrBlockQuit() async {
        let lab = GuardianLab(root: URL(fileURLWithPath: "/invalid-guardian-test-workspace"))
        await lab.load(); XCTAssertFalse(lab.error.isEmpty); XCTAssertFalse(lab.canPrepare)
        XCTAssertFalse(lab.unsaved); XCTAssertFalse(lab.workPending)
        lab.prepare(.healthy); XCTAssertFalse(lab.busy)
    }
    func testRecordVersionAndRevisionOverflowAreRejectedWithoutOverwrite() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        var job = try await prepare(root); job.revision = Int.max
        XCTAssertThrowsError(try job.validate())
        do { _ = try await RoundtableStore(root: root).saveGuardianJob(job); XCTFail("Overflow accepted") } catch {}
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(job)) as? [String: Any])
        object["revision"] = 0; object["recordVersion"] = 2
        let future = try JSONDecoder().decode(GuardianJob.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertThrowsError(try future.validate())
    }
    func testVersionedEnglishHelpOnlyListsNavigationActions() {
        XCTAssertEqual(GuardianAction.registryVersion, 2)
        XCTAssertEqual(GuardianAction.search("sample plan"), [.reviewSample])
        XCTAssertEqual(GuardianAction.search("SHA-256"), [.inspectEvidence])
        XCTAssertEqual(GuardianAction.search("suunnitelma"), [])
        XCTAssertTrue(GuardianAction.allCases.allSatisfy { !$0.help.contains(" / ") && !$0.help.contains("ä") })
        XCTAssertEqual(GuardianAction.search("approve everything"), [])
        XCTAssertFalse(GuardianAction.allCases.map(\.rawValue).contains("approve"))
    }
}
