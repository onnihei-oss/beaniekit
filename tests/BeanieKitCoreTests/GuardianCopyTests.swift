import XCTest
import Darwin
import CryptoKit
@testable import BeanieKitCore

final class GuardianCopyTests: XCTestCase {
    private func fixture() async throws -> (URL, URL, GuardianArchivePlan) {
        let physical = try XCTUnwrap(realpath(NSTemporaryDirectory(), nil)); defer { free(physical) }
        let base = URL(fileURLWithPath: String(cString: physical)).appendingPathComponent("Guardian copy \(UUID())")
        let root = base.appendingPathComponent("app"), source = base.appendingPathComponent("Capture samples"), target = base.appendingPathComponent("Copy target")
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for marker in Set(Workspace.markers + ["guardian/archive_plan.py", "guardian/copy_plan.py"]) {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: repo.appendingPathComponent(marker), to: file)
        }
        // Temporary backend only; fresh fixtures cannot have old ctime. Production has no clock switch.
        let backend = root.appendingPathComponent("guardian/archive_plan.py")
        let code = try String(contentsOf: backend, encoding: .utf8)
        try code.replacingOccurrences(of: "def identity(info):", with: "scanner.file_age_days = lambda info: 45\nCLOCK_NOTE = 'SAMPLE TIMELINE: generated test fixtures'\n\ndef identity(info):").write(to: backend, atomically: true, encoding: .utf8)
        for directory in [source.appendingPathComponent("nested"), target] { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        try Data(repeating: 65, count: 131072).write(to: source.appendingPathComponent("first.mp4"))
        try Data(repeating: 66, count: 32768).write(to: source.appendingPathComponent("nested/second.mkv"))
        try Data("Protected notes".utf8).write(to: source.appendingPathComponent("notes.txt"))
        let result = await ScriptRunner.run(try GuardianPlanScanner.request(root: root.path, source: source.path, kind: .captures, destination: target.path))
        let snapshot = try GuardianPlanScanner.decode(result, source: source.path, kind: .captures, destination: target.path)
        XCTAssertEqual(snapshot.candidateCount, 2)
        let saved = try await RoundtableStore(root: root).saveArchivePlan(GuardianArchivePlan(snapshot: snapshot))
        return (base, root, saved)
    }
    @MainActor func testExactApprovalCopiesVerifiesAndReopensWithoutAnyWorkerCall() async throws {
        let (base, root, plan) = try await fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let library = GuardianPlanLibrary(root: root); await library.load(); library.open(plan.id)
        let review = try library.copyReview()
        XCTAssertFalse(FileManager.default.fileExists(atPath: review.outputPath))
        let before = try await RoundtableStore(root: root).guardianCopies(); XCTAssertTrue(before.isEmpty)
        library.approveCopy(review); await library.wait()
        let job = try XCTUnwrap(library.copies.first)
        XCTAssertEqual(job.state, .verified, library.error + job.issue); XCTAssertEqual(job.evidence.count, 2)
        for item in job.evidence {
            let source = try Data(contentsOf: URL(fileURLWithPath: plan.snapshot.source).appendingPathComponent(item.relativePath))
            let copy = try Data(contentsOf: URL(fileURLWithPath: job.outputPath).appendingPathComponent(item.relativePath))
            XCTAssertEqual(source, copy)
            XCTAssertEqual(SHA256.hash(data: copy).map { String(format: "%02x", $0) }.joined(), item.sha256)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: job.outputPath + "/notes.txt"))
        let reopened = GuardianPlanLibrary(root: root, runner: { _ in XCTFail("Reopen invoked a file worker"); return ScriptResult(status: .failed, exitCode: 1, output: "", truncated: false) })
        await reopened.load(); reopened.open(plan.id)
        XCTAssertEqual(reopened.copies, library.copies); XCTAssertEqual(reopened.draft?.snapshot, plan.snapshot)
        XCTAssertFalse(reopened.canReviewCopy)
        _ = try await RoundtableStore(root: root).save(RoundtableSession())
        let retained = try await RoundtableStore(root: root).guardianCopies(); XCTAssertEqual(retained, library.copies)
    }
    @MainActor func testStaleReviewAndConcurrentAttemptNeverDispatch() async throws {
        let (base, root, plan) = try await fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let library = GuardianPlanLibrary(root: root, runner: { _ in XCTFail("Conflict dispatched copy"); return ScriptResult(status: .failed, exitCode: 1, output: "", truncated: false) })
        await library.load(); library.open(plan.id)
        let review = try library.copyReview()
        library.source += "/different"; library.approveCopy(review); XCTAssertFalse(library.busy)
        library.open(plan.id)
        let currentReview = try library.copyReview()
        let competing = try await RoundtableStore(root: root).saveGuardianCopy(GuardianCopyJob(plan: plan))
        library.approveCopy(currentReview); await library.wait(); XCTAssertTrue(library.saveFailed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: review.outputPath)); XCTAssertFalse(FileManager.default.fileExists(atPath: competing.outputPath))
        let records = try await RoundtableStore(root: root).guardianCopies(); XCTAssertEqual(records, [competing])
    }
    @MainActor func testCancelledSupersededAndReloadedReviewsCannotBeReplayed() async throws {
        let (base, root, plan) = try await fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let library = GuardianPlanLibrary(root: root, runner: { _ in XCTFail("Revoked review dispatched a worker"); return ScriptResult(status: .failed, exitCode: 1, output: "", truncated: false) })
        await library.load(); library.open(plan.id)
        let cancelled = try library.copyReview(); library.cancelCopyReview(); library.approveCopy(cancelled); XCTAssertFalse(library.busy)
        let old = try library.copyReview(); _ = try library.copyReview(); library.approveCopy(old); XCTAssertFalse(library.busy)
        let reloaded = try library.copyReview(); await library.load(); library.approveCopy(reloaded); XCTAssertFalse(library.busy)
        let reopened = try library.copyReview(); library.open(plan.id); library.approveCopy(reopened); XCTAssertFalse(library.busy)
        let records = try await RoundtableStore(root: root).guardianCopies(); XCTAssertTrue(records.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: plan.snapshot.destination.path), [])
    }
    func testAtomicPlanRevisionAndCopyRevisionConflictsPreserveOriginalSpec() async throws {
        let (base, root, plan) = try await fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let store = RoundtableStore(root: root); let oldReview = try GuardianCopyJob(plan: plan)
        var changed = plan; changed.lastCheck = .init(state: "matches", message: "Separate check")
        let newer = try await store.saveArchivePlan(changed)
        do { _ = try await store.saveGuardianCopy(oldReview); XCTFail("Stale plan accepted") } catch { }
        let review = try GuardianCopyJob(plan: newer), saved = try await store.saveGuardianCopy(review)
        do { _ = try await RoundtableStore(root: root).saveGuardianCopy(GuardianCopyJob(plan: newer)); XCTFail("Duplicate attempt accepted") } catch { }
        var interrupted = saved; interrupted.state = .interrupted
        let updated = try await store.saveGuardianCopy(interrupted)
        do { _ = try await store.saveGuardianCopy(interrupted); XCTFail("Stale copy update accepted") } catch { }
        let retained = try await store.guardianCopies(); XCTAssertEqual(retained, [updated]); XCTAssertEqual(updated.spec, review.spec)
    }
    @MainActor func testCancelledCopySavesInterruptedAndReopenNeverRetries() async throws {
        let (base, root, plan) = try await fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let library = GuardianPlanLibrary(root: root, runner: { request in
            await ScriptRunner.run(ProcessRequest(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"], directory: request.directory, timeout: 12))
        })
        await library.load(); library.open(plan.id); let review = try library.copyReview()
        library.approveCopy(review); try await Task.sleep(nanoseconds: 150_000_000); library.cancel(); await library.wait()
        XCTAssertEqual(library.copies.first?.state, .interrupted); XCTAssertFalse(FileManager.default.fileExists(atPath: review.outputPath))
        let reopened = GuardianPlanLibrary(root: root); await reopened.load(); reopened.open(plan.id)
        let job = try XCTUnwrap(reopened.copies.first)
        reopened.verifyCopy(id: job.id, revision: job.revision); await reopened.wait()
        XCTAssertEqual(reopened.copies.first?.state, .failed); XCTAssertFalse(FileManager.default.fileExists(atPath: review.outputPath))
    }
    @MainActor func testUnknownAfterRealCopyRequiresExplicitReadOnlyVerify() async throws {
        let (base, root, plan) = try await fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let library = GuardianPlanLibrary(root: root, runner: { request in
            let result = await ScriptRunner.run(request)
            XCTAssertEqual(result.status, .succeeded, result.output)
            return ScriptResult(status: .succeeded, exitCode: 0, output: "lost transport response", truncated: false)
        })
        await library.load(); library.open(plan.id); library.approveCopy(try library.copyReview()); await library.wait()
        let unknown = try XCTUnwrap(library.copies.first); XCTAssertEqual(unknown.state, .interrupted); XCTAssertTrue(unknown.evidence.isEmpty)
        let path = URL(fileURLWithPath: unknown.outputPath).appendingPathComponent("first.mp4")
        let before = try path.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let reopened = GuardianPlanLibrary(root: root); await reopened.load(); reopened.open(plan.id)
        let job = try XCTUnwrap(reopened.copies.first); XCTAssertEqual(job.state, .interrupted)
        reopened.verifyCopy(id: job.id, revision: job.revision); await reopened.wait()
        XCTAssertEqual(reopened.copies.first?.state, .verified, reopened.error + (reopened.copies.first?.issue ?? ""))
        let after = try path.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        XCTAssertEqual(before.contentModificationDate, after.contentModificationDate); XCTAssertEqual(before.fileSize, after.fileSize)
    }
    @MainActor func testRunningCheckpointLoadOnlyUpdatesLocalRecordAndNeverDispatches() async throws {
        let (base, root, plan) = try await fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let saved = try await RoundtableStore(root: root).saveGuardianCopy(GuardianCopyJob(plan: plan))
        try FileManager.default.moveItem(atPath: plan.snapshot.source, toPath: base.appendingPathComponent("unavailable source").path)
        let library = GuardianPlanLibrary(root: root, runner: { _ in XCTFail("Loading running job invoked worker"); return ScriptResult(status: .failed, exitCode: 1, output: "", truncated: false) })
        await library.load(); library.open(plan.id)
        XCTAssertEqual(library.copies.first?.state, .interrupted); XCTAssertEqual(library.copies.first?.spec, saved.spec)
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.outputPath))
    }

    func testBatchBoundsAndFreeSpaceHeadroomAreEnforcedBeforeReview() async throws {
        let (base, _, plan) = try await fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let template = try XCTUnwrap((JSONSerialization.jsonObject(with: JSONEncoder().encode(plan.snapshot)) as? [String:Any]))
        let entries = try XCTUnwrap(template["entries"] as? [[String:Any]])
        let candidate = try XCTUnwrap(entries.first { $0["decision"] as? String == "candidate" })
        let mib: Int64 = 1024 * 1024
        for (sizes, free, allowed) in [([Int64](repeating:16*mib,count:4),128*mib+65536,true),
                                       ([16*mib+1],128*mib,false),([Int64](repeating:16*mib,count:4)+[1],256*mib,false),
                                       ([Int64](repeating:0,count:51),256*mib,false),
                                       ([Int64](repeating:16*mib,count:4),128*mib+65535,false)] {
            var object=template; var destination=try XCTUnwrap(object["destination"] as? [String:Any]);destination["freeBytes"]=free;object["destination"]=destination
            object["entries"]=sizes.enumerated().map { index,size -> [String:Any] in
                var entry=candidate;entry["relativePath"]="capture-\(index).mp4";entry["bytes"]=size
                var identity=entry["identity"] as! [Int64];identity[2]=size;entry["identity"]=identity;return entry
            }
            object["candidateCount"]=sizes.count;object["candidateBytes"]=sizes.reduce(0,+)
            let snapshot=try JSONDecoder().decode(GuardianPlanSnapshot.self,from:JSONSerialization.data(withJSONObject:object))
            var saved=try GuardianArchivePlan(snapshot:snapshot);saved.revision=1
            if allowed { let job=try GuardianCopyJob(plan:saved);try job.validate() }
            else { XCTAssertThrowsError(try GuardianCopyJob(plan:saved)) }
        }
    }

    func testStorageFailureRepliesExplainCauseWithoutPermittingRetry() async throws {
        let (base, _, plan) = try await fixture(); defer { try? FileManager.default.removeItem(at: base) }
        let job=try GuardianCopyJob(plan:plan)
        for (code,reason) in [("diskFull","space"),("accessDenied","access"),("resourceLimit","open more files")] {
            let data=try JSONSerialization.data(withJSONObject:["ok":false,"jobID":job.id.uuidString.lowercased(),"phase":"copy","specHash":job.specHash,"errorCode":code])
            XCTAssertThrowsError(try GuardianCopyWorker.reply(ScriptResult(status:.failed,exitCode:2,output:String(decoding:data,as:UTF8.self),truncated:false),job:job,phase:"copy")) { error in
                XCTAssertTrue(error.localizedDescription.contains(reason));XCTAssertTrue(error.localizedDescription.contains("No retry or removal"))
            }
        }
    }

    @MainActor func testDiskFullAfterRealPrefixPersistsFailureWithoutRepairOnReopen() async throws {
        let (base,root,plan)=try await fixture();defer { try? FileManager.default.removeItem(at:base) }
        let worker=root.appendingPathComponent("guardian/copy_plan.py"),source=try String(contentsOf:worker,encoding:.utf8)
        let needle="\n            view = view[written:]\n"
        XCTAssertEqual(source.components(separatedBy:needle).count,2)
        try source.replacingOccurrences(of:needle,with:needle+"        raise OSError(errno.ENOSPC, 'Injected generated sample disk full')\n").write(to:worker,atomically:true,encoding:.utf8)
        let library=GuardianPlanLibrary(root:root);await library.load();library.open(plan.id)
        let review=try library.copyReview();library.approveCopy(review);await library.wait()
        let failed=try XCTUnwrap(library.copies.first);XCTAssertEqual(failed.state,.failed);XCTAssertTrue(failed.issue.contains("ran out of space"))
        let file=URL(fileURLWithPath:failed.outputPath).appendingPathComponent("first.mp4")
        XCTAssertEqual(try file.resourceValues(forKeys:[.fileSizeKey]).fileSize,65536)
        XCTAssertFalse(FileManager.default.fileExists(atPath:failed.outputPath+"/.beaniekit-receipt.json"))
        let before=try Data(contentsOf:file)
        let reopened=GuardianPlanLibrary(root:root,runner:{ _ in XCTFail("Reopen dispatched a worker");return ScriptResult(status:.failed,exitCode:1,output:"",truncated:false) })
        await reopened.load();reopened.open(plan.id);XCTAssertEqual(reopened.copies.first,failed)
        reopened.approveCopy(review);XCTAssertFalse(reopened.busy)
        let check=GuardianPlanLibrary(root:root);await check.load();check.open(plan.id);check.verifyCopy(id:failed.id,revision:failed.revision);await check.wait()
        XCTAssertEqual(check.copies.first?.state,.failed);XCTAssertEqual(try Data(contentsOf:file),before)
    }
}
