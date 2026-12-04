import XCTest
import Darwin
@testable import BeanieKitCore

final class GuardianRestoreTests: XCTestCase {
    @MainActor private func fixture(large: Bool = false) async throws -> (URL, URL, GuardianArchivePlan, GuardianCopyJob, URL) {
        let physical = try XCTUnwrap(realpath(NSTemporaryDirectory(), nil)); defer { free(physical) }
        let base = URL(fileURLWithPath: String(cString: physical)).appendingPathComponent("Guardian restore \(UUID())")
        let root = base.appendingPathComponent("app"), original = base.appendingPathComponent("Original samples"), target = base.appendingPathComponent("Copy target"), recovery = base.appendingPathComponent("Recovery target")
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for marker in Set(Workspace.markers + ["guardian/archive_plan.py", "guardian/copy_plan.py", "guardian/restore_plan.py"]) {
            let path = root.appendingPathComponent(marker); try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: repo.appendingPathComponent(marker), to: path)
        }
        let backend = root.appendingPathComponent("guardian/archive_plan.py"), source = try String(contentsOf: backend, encoding: .utf8)
        try source.replacingOccurrences(of: "def identity(info):", with: "scanner.file_age_days = lambda info: 45\nCLOCK_NOTE = 'SAMPLE TIMELINE: generated fixtures'\n\ndef identity(info):").write(to: backend, atomically: true, encoding: .utf8)
        for path in [original.appendingPathComponent("nested"), target, recovery] { try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true) }
        try Data(repeating: 65, count: large ? 2*1024*1024 : 8192).write(to: original.appendingPathComponent("first.mp4"))
        try Data(repeating: 66, count: 4096).write(to: original.appendingPathComponent("nested/second.mkv"))
        try Data("Protected notes".utf8).write(to: original.appendingPathComponent("notes.txt"))
        let scan = await ScriptRunner.run(try GuardianPlanScanner.request(root: root.path, source: original.path, kind: .captures, destination: target.path))
        let snapshot = try GuardianPlanScanner.decode(scan, source: original.path, kind: .captures, destination: target.path)
        let saved = try await RoundtableStore(root: root).saveArchivePlan(GuardianArchivePlan(snapshot: snapshot))
        let library = GuardianPlanLibrary(root: root); await library.load(); library.open(saved.id); library.approveCopy(try library.copyReview()); await library.wait()
        let copy = try XCTUnwrap(library.copies.first); XCTAssertEqual(copy.state, .verified, library.error + copy.issue)
        return (base, root, saved, copy, recovery)
    }
    @MainActor private func review(_ library: GuardianPlanLibrary, _ plan: GuardianArchivePlan, _ copy: GuardianCopyJob, _ target: URL) async throws -> GuardianRestoreJob {
        library.open(plan.id); library.recoveryTarget = target.path; library.prepareRestore(copyID: copy.id); await library.wait()
        return try XCTUnwrap(library.restoreReview, library.error)
    }
    @MainActor func testRestoreWithoutOriginalsAndReopenPreservesAllRecordsWithoutDispatch() async throws {
        let (base, root, plan, copy, target) = try await fixture(); defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.moveItem(atPath: plan.snapshot.source, toPath: base.appendingPathComponent("Unavailable originals").path)
        let library = GuardianPlanLibrary(root: root); await library.load()
        let pending = try await review(library, plan, copy, target)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.outputPath)); let before = try await RoundtableStore(root: root).guardianRestores(); XCTAssertTrue(before.isEmpty)
        library.approveRestore(pending); await library.wait()
        let restored = try XCTUnwrap(library.restores.first); XCTAssertEqual(restored.state, .verified, library.error + restored.issue)
        XCTAssertEqual(restored.evidence.count, 2)
        XCTAssertNil(restored.archiveGraceDeadline(configuredDays: nil))
        XCTAssertNil(restored.archiveGraceDeadline(configuredDays: 0))
        XCTAssertNil(restored.archiveGraceDeadline(configuredDays: 7, now: restored.updatedAt.addingTimeInterval(-1)))
        XCTAssertEqual(restored.archiveGraceDeadline(configuredDays: 7, now: restored.updatedAt),
                       restored.updatedAt.addingTimeInterval(7 * 86_400))
        for file in restored.evidence {
            let recovered = try Data(contentsOf: URL(fileURLWithPath: restored.outputPath).appendingPathComponent(file.relativePath))
            XCTAssertEqual(recovered, try Data(contentsOf: URL(fileURLWithPath: copy.outputPath).appendingPathComponent(file.relativePath)))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: restored.outputPath + "/notes.txt"))
        let reopened = GuardianPlanLibrary(root: root, runner: { _ in XCTFail("Reopen invoked worker"); return ScriptResult(status: .failed, exitCode: 1, output: "", truncated: false) })
        await reopened.load(); reopened.open(plan.id)
        XCTAssertEqual(reopened.restores, library.restores); XCTAssertNil(reopened.restoreReview); XCTAssertEqual(reopened.recoveryTarget, "")
        let copies = try await RoundtableStore(root: root).guardianCopies(); XCTAssertEqual(copies, [copy])
        _ = try await RoundtableStore(root: root).save(RoundtableSession())
        let retained = try await RoundtableStore(root: root).guardianRestores(); XCTAssertEqual(retained, library.restores)
        let plans = try await RoundtableStore(root: root).archivePlans(); XCTAssertEqual(plans, [plan])
    }
    @MainActor func testCancelledSupersededTargetEditedReloadedAndOpenedReviewsCannotRun() async throws {
        let (base, root, plan, copy, target) = try await fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let library = GuardianPlanLibrary(root: root, runner: { request in
            if request.arguments.contains("prepare") { return await ScriptRunner.run(request) }
            XCTFail("Revoked review dispatched write"); return ScriptResult(status: .failed, exitCode: 1, output: "", truncated: false)
        }); await library.load()
        var pending = try await review(library, plan, copy, target)
        library.cancelRestoreReview(); library.approveRestore(pending); XCTAssertFalse(library.busy)
        pending = try await review(library, plan, copy, target)
        library.prepareRestore(copyID: copy.id); await library.wait(); library.approveRestore(pending); XCTAssertFalse(library.busy)
        pending = try await review(library, plan, copy, target)
        library.recoveryTarget += "/different"; library.approveRestore(pending); XCTAssertFalse(library.busy)
        pending = try await review(library, plan, copy, target)
        await library.load(); library.approveRestore(pending); XCTAssertFalse(library.busy)
        pending = try await review(library, plan, copy, target)
        library.open(plan.id); library.approveRestore(pending); XCTAssertFalse(library.busy)
        let records = try await RoundtableStore(root: root).guardianRestores(); XCTAssertTrue(records.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [])
    }
    @MainActor func testStaleCopyAndDuplicateAttemptStopBeforeDispatch() async throws {
        let (base, root, plan, copy, target) = try await fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let library = GuardianPlanLibrary(root: root, runner: { request in
            if request.arguments.contains("prepare") { return await ScriptRunner.run(request) }
            XCTFail("Conflicting checkpoint dispatched"); return ScriptResult(status: .failed, exitCode: 1, output: "", truncated: false)
        }); await library.load()
        let old = try await review(library, plan, copy, target)
        let newer = try await RoundtableStore(root: root).saveGuardianCopy(copy)
        library.approveRestore(old); await library.wait(); XCTAssertTrue(library.saveFailed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.outputPath))
        await library.load(); let first = try await review(library, plan, newer, target)
        let stored = try await RoundtableStore(root: root).saveGuardianRestore(first)
        library.prepareRestore(copyID: copy.id); await library.wait(); let second = try XCTUnwrap(library.restoreReview)
        library.approveRestore(second); await library.wait(); XCTAssertTrue(library.saveFailed)
        let records = try await RoundtableStore(root: root).guardianRestores(); XCTAssertEqual(records, [stored])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [])
    }
    @MainActor func testQuitCancellationSavesInterruptedAndReadOnlyCheckNeverRestarts() async throws {
        let (base, root, plan, copy, target) = try await fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let library = GuardianPlanLibrary(root: root, runner: { request in
            if request.arguments.contains("prepare") { return await ScriptRunner.run(request) }
            return await ScriptRunner.run(ProcessRequest(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"], directory: request.directory, timeout: 12))
        }); await library.load()
        let pending = try await review(library, plan, copy, target); library.approveRestore(pending)
        try await Task.sleep(nanoseconds: 150_000_000); library.cancel(); await library.wait()
        XCTAssertEqual(library.restores.first?.state, .interrupted)
        let reopened = GuardianPlanLibrary(root: root); await reopened.load(); reopened.open(plan.id)
        let job = try XCTUnwrap(reopened.restores.first); reopened.verifyRestore(id: job.id, revision: job.revision); await reopened.wait()
        XCTAssertEqual(reopened.restores.first?.state, .failed); XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [])
    }
    @MainActor func testUnknownAfterRealRestoreNeedsExplicitReadOnlyVerification() async throws {
        let (base, root, plan, copy, target) = try await fixture(); defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.moveItem(atPath: plan.snapshot.source, toPath: base.appendingPathComponent("Unavailable originals").path)
        let library = GuardianPlanLibrary(root: root, runner: { request in
            let result = await ScriptRunner.run(request)
            if request.arguments.contains("restore") { XCTAssertEqual(result.status, .succeeded, result.output); return ScriptResult(status: .succeeded, exitCode: 0, output: "unknown transport", truncated: false) }
            return result
        }); await library.load()
        let pending = try await review(library, plan, copy, target); library.approveRestore(pending); await library.wait()
        let unknown = try XCTUnwrap(library.restores.first); XCTAssertEqual(unknown.state, .interrupted); XCTAssertTrue(unknown.evidence.isEmpty)
        let file = URL(fileURLWithPath: unknown.outputPath).appendingPathComponent("first.mp4")
        let before = try file.resourceValues(forKeys: [.contentModificationDateKey,.fileSizeKey])
        let reopened = GuardianPlanLibrary(root: root); await reopened.load(); reopened.open(plan.id)
        let current = try XCTUnwrap(reopened.restores.first); reopened.verifyRestore(id: current.id, revision: current.revision); await reopened.wait()
        XCTAssertEqual(reopened.restores.first?.state, .verified, reopened.error + (reopened.restores.first?.issue ?? ""))
        let after = try file.resourceValues(forKeys: [.contentModificationDateKey,.fileSizeKey]); XCTAssertEqual(before.contentModificationDate, after.contentModificationDate); XCTAssertEqual(before.fileSize, after.fileSize)
    }
    @MainActor func testRunningCheckpointReopensInterruptedWithoutAnyFolderReads() async throws {
        let (base, root, plan, copy, target) = try await fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let library = GuardianPlanLibrary(root: root); await library.load(); let pending = try await review(library, plan, copy, target)
        let stored = try await RoundtableStore(root: root).saveGuardianRestore(pending)
        try FileManager.default.moveItem(atPath: copy.outputPath, toPath: base.appendingPathComponent("Unavailable copy").path)
        let reopened = GuardianPlanLibrary(root: root, runner: { _ in XCTFail("Load invoked worker"); return ScriptResult(status: .failed, exitCode: 1, output: "", truncated: false) })
        await reopened.load(); reopened.open(plan.id)
        XCTAssertEqual(reopened.restores.first?.state, .interrupted); XCTAssertEqual(reopened.restores.first?.spec, stored.spec); XCTAssertNil(reopened.restoreReview)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [])
    }
    @MainActor func testClosingBeforePreparationStartsOrWhileItRunsNeverPublishesReview() async throws {
        let (base, root, plan, copy, target) = try await fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let library = GuardianPlanLibrary(root: root, runner: { request in
            try? await Task.sleep(nanoseconds: 200_000_000)
            return await ScriptRunner.run(request)
        }); await library.load(); library.open(plan.id); library.recoveryTarget = target.path
        library.prepareRestore(copyID: copy.id); library.cancelRestoreReview(); await library.wait()
        XCTAssertNil(library.restoreReview)
        library.prepareRestore(copyID: copy.id); try await Task.sleep(nanoseconds: 50_000_000); library.cancelRestoreReview(); await library.wait()
        XCTAssertNil(library.restoreReview); XCTAssertFalse(library.busy)
        let records = try await RoundtableStore(root: root).guardianRestores(); XCTAssertTrue(records.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [])
    }
    @MainActor func testRestoreRevisionAndMalformedProofCannotOverwriteRecords() async throws {
        let (base, root, plan, copy, target) = try await fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let library = GuardianPlanLibrary(root: root); await library.load(); let pending = try await review(library, plan, copy, target)
        let store = RoundtableStore(root: root); let saved = try await store.saveGuardianRestore(pending)
        var interrupted = saved; interrupted.state = .interrupted
        _ = try await store.saveGuardianRestore(interrupted)
        do { _ = try await store.saveGuardianRestore(interrupted); XCTFail("Stale restore update accepted") } catch { }
        var malformed = saved; malformed.state = .verified
        XCTAssertThrowsError(try malformed.validate())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String:Any]); object["recordVersion"] = 2
        let future = try JSONDecoder().decode(GuardianRestoreJob.self, from: JSONSerialization.data(withJSONObject: object)); XCTAssertThrowsError(try future.validate())
        var unverified = copy; unverified.state = .copied; XCTAssertThrowsError(try GuardianRestoreJob.Source(copy: unverified))
    }

    @MainActor func testTimeoutAfterRealRestorePrefixPersistsUnknownAndNeverResumes() async throws {
        let (base,root,plan,copy,target)=try await fixture(large:true);defer { try? FileManager.default.removeItem(at:base) }
        let worker=root.appendingPathComponent("guardian/copy_plan.py"),source=try String(contentsOf:worker,encoding:.utf8)
        let needle="\n            view = view[written:]\n";XCTAssertEqual(source.components(separatedBy:needle).count,2)
        try source.replacingOccurrences(of:needle,with:needle+"        os.fsync(target)\n        import time; time.sleep(20)\n").write(to:worker,atomically:true,encoding:.utf8)
        let library=GuardianPlanLibrary(root:root,runner:{ request in
            if request.arguments.contains("restore") {
                return await ScriptRunner.run(ProcessRequest(executable:request.executable,arguments:request.arguments,directory:request.directory,environment:request.environment,timeout:1.5,outputLimit:request.outputLimit,isolatedProcessGroup:request.isolatedProcessGroup))
            }
            if request.arguments.contains("verify") { XCTFail("Timeout automatically verified a partial restore") }
            return await ScriptRunner.run(request)
        });await library.load()
        let pending=try await review(library,plan,copy,target);library.approveRestore(pending);await library.wait()
        let interrupted=try XCTUnwrap(library.restores.first);XCTAssertEqual(interrupted.state,.interrupted)
        let file=URL(fileURLWithPath:interrupted.outputPath).appendingPathComponent("first.mp4")
        XCTAssertEqual(try file.resourceValues(forKeys:[.fileSizeKey]).fileSize,65536)
        let before=try Data(contentsOf:file)
        let reopened=GuardianPlanLibrary(root:root,runner:{ _ in XCTFail("Reopen dispatched a worker");return ScriptResult(status:.failed,exitCode:1,output:"",truncated:false) })
        await reopened.load();reopened.open(plan.id);XCTAssertEqual(reopened.restores.first,interrupted);XCTAssertNil(reopened.restoreReview)
        let check=GuardianPlanLibrary(root:root);await check.load();check.open(plan.id);check.verifyRestore(id:interrupted.id,revision:interrupted.revision);await check.wait()
        XCTAssertEqual(check.restores.first?.state,.failed);XCTAssertEqual(try Data(contentsOf:file),before)
    }
}
