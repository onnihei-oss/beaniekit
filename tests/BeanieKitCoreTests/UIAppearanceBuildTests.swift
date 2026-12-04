import XCTest
import CSQLite
@testable import BeanieKitCore

private func localBuildSQL(_ root: URL, _ sql: String) throws {
    var db: OpaquePointer?
    guard sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db) == SQLITE_OK else { throw SessionStoreError.invalid("Fixture database unavailable") }
    defer { sqlite3_close(db) }
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw SessionStoreError.invalid("Fixture SQL failed") }
}
private actor LocalBuildBackendFixture: UIAppearanceBuilding {
    var stages = 0, builds = 0
    let pause: Bool, rejectTerminalSave: Bool
    init(pause: Bool = false, rejectTerminalSave: Bool = false) { self.pause = pause; self.rejectTerminalSave = rejectTerminalSave }
    func counts() -> (Int,Int) { (stages, builds) }
    func perform(root: URL, attempt: UIAppearanceBuild, action: String) async throws -> String {
        if action == "stage" {
            stages += 1
            let hash = try await UIAppearanceBuildBackend().perform(root: root, attempt: attempt, action: action)
            if rejectTerminalSave { try localBuildSQL(root, "CREATE TRIGGER reject_local_result BEFORE UPDATE ON ui_appearance_builds BEGIN SELECT RAISE(ABORT,'fixture terminal save rejected'); END") }
            return hash
        }
        builds += 1
        try Data("ACTUAL PARTIAL FIXTURE BYTES, NOT A COMPILED APP".utf8).write(to: root.appendingPathComponent(attempt.folder + "/partial-build-fixture.txt"), options: .withoutOverwriting)
        if pause { try await Task.sleep(for: .seconds(30)) }
        throw SessionStoreError.invalid("Fixture compiler failure; partial bytes retained")
    }
}
final class UIAppearanceBuildTests: XCTestCase {
    private func fixture() async throws -> (URL, UIWorkerJob, UIAppearanceVariant) {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Owner build café \(UUID())")
        for name in Set(Workspace.markers + UIWorkerContract.sources) {
            let target = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: repo.appendingPathComponent(name), to: target)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let style = UIWorkerStyle(headline: "Historical original", subtitle: "Original private fixture", layout: "split", density: "compact", accent: "teal", butlerSize: 64)
        var parent = UIWorkerJob(id: UUID(), brief: "PRIVATE_PARENT_BRIEF", model: TeamModel(provider: .codex, model: "gpt-metadata-fixture", source: "METADATA ONLY; no model run"), sources: Dictionary(uniqueKeysWithValues: UIWorkerContract.legacySources.map { ($0,String(repeating: "a", count: 64)) }))
        parent.state = "awaitingBuild"; parent.style = style; parent.manifestHash = String(repeating: "b", count: 64); parent.response = "PRIVATE_PARENT_RESPONSE"
        let store = RoundtableStore(root: root); parent = try await store.saveUIWorkerJob(parent)
        var edited = style; edited.headline = "Your café \\(literal) workshop"; edited.accent = "brass"
        let variant = try UIAppearanceVariant(parent: UIAppearanceParent(job: parent), style: edited)
        _ = try await store.saveUIAppearanceVariant(variant)
        return (root, parent, variant)
    }
    func testHistoricalRendererThreeBuildReopensWithExactEvidenceAndRejectsVersionFourRelabel() async throws {
        let (root, _, variant) = try await fixture(), store = RoundtableStore(root: root)
        let selection = Dictionary(uniqueKeysWithValues: UIWorkerContract.greetingSources.map { ($0, "") })
        var attempt = try UIAppearanceBuild(variant: variant, sources: UIWorkerContract.sourceHashes(root: root, matching: selection))
        XCTAssertEqual(attempt.rendererVersion, 3)
        attempt = try await store.saveUIAppearanceBuild(attempt)
        attempt.manifestHash = try await UIAppearanceBuildBackend().perform(root: root, attempt: attempt, action: "stage")
        attempt.state = "awaitingBuild"; attempt = try await store.saveUIAppearanceBuild(attempt)
        XCTAssertNoThrow(try UIAppearanceBuildEvidence.check(root: root, attempt: attempt, compiled: false))
        let folder = root.appendingPathComponent(attempt.folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("ButlerArmRig.swift").path))
        attempt.state = "building"; attempt = try await store.saveUIAppearanceBuild(attempt)
        // Deliberately fake retained output: evidence validation only; never execute/open.
        var files: [String:String] = [:]
        for name in UIWorkerContract.builtFiles(version: 3) {
            let file = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let bytes = Data("FAKE HISTORICAL RECEIPT FIXTURE: \(name)".utf8)
            try bytes.write(to: file); files[name] = UIWorkerContract.hash(bytes)
        }
        let origin = try UIAppearanceVariantOrigin(variant)
        let receipt = try JSONSerialization.data(withJSONObject: ["version":3, "id":attempt.id.uuidString, "manifestHash":attempt.manifestHash!, "ownerVariant":["id":origin.id.uuidString,"sha256":origin.sha256], "files":files, "installed":false])
        try receipt.write(to: folder.appendingPathComponent("build-receipt.json"))
        attempt.buildHash = UIWorkerContract.hash(receipt); attempt.state = "built"
        attempt = try await store.saveUIAppearanceBuild(attempt)
        let reopened = try await RoundtableStore(root: root).uiAppearanceBuilds()
        XCTAssertEqual(reopened, [attempt]); XCTAssertEqual(reopened.first?.rendererVersion, 3)
        XCTAssertNoThrow(try UIAppearanceBuildEvidence.check(root: root, attempt: attempt, compiled: true))
        let manifestURL = folder.appendingPathComponent("manifest.json")
        var manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as! [String:Any]
        manifest["version"] = 4
        let changed = try JSONSerialization.data(withJSONObject: manifest); try changed.write(to: manifestURL)
        var relabeled = attempt; relabeled.manifestHash = UIWorkerContract.hash(changed)
        XCTAssertThrowsError(try UIAppearanceBuildEvidence.check(root: root, attempt: relabeled, compiled: false))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("build-receipt.json")), receipt)
    }
    func testPreparationCancelSupersedeChangedRendererAndReopenCannotStage() async throws {
        let (root, _, variant) = try await fixture(), backend = LocalBuildBackendFixture()
        let service = UIAppearanceBuildService(root: root, backend: backend)
        let old = try await service.prepareStage(variant.id), fresh = try await service.prepareStage(variant.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("local-data/ui-worker").path))
        do { _ = try await service.execute(old); XCTFail("Superseded approval") } catch {}
        await service.revoke(fresh.id)
        do { _ = try await service.execute(fresh); XCTFail("Cancelled approval") } catch {}
        let changed = try await service.prepareStage(variant.id)
        try Data("Changed renderer".utf8).write(to: root.appendingPathComponent("macOS/BeanieKit/UIWorkerDesign.swift"))
        do { _ = try await service.execute(changed); XCTFail("Changed renderer") } catch {}
        let reopened = UIAppearanceBuildService(root: root, backend: backend)
        do { _ = try await reopened.execute(changed); XCTFail("Restored approval") } catch {}
        let counts = await backend.counts(); XCTAssertEqual(counts.0, 0); XCTAssertEqual(counts.1, 0)
        let records = try await RoundtableStore(root: root).uiAppearanceBuilds(); XCTAssertTrue(records.isEmpty)
    }
    func testOwnerProvenanceCurrentSourcesSeparatePatchReviewAndOriginalsPreserved() async throws {
        let (root, parent, variant) = try await fixture(), backend = LocalBuildBackendFixture()
        let service = UIAppearanceBuildService(root: root, backend: backend), store = RoundtableStore(root: root)
        let sources = try UIWorkerContract.sourceHashes(root: root)
        let review = try await service.prepareStage(variant.id), staged = try await service.execute(review)
        XCTAssertEqual(staged.state, "awaitingBuild"); XCTAssertEqual(staged.variant.parent.rendererVersion, 1)
        XCTAssertEqual(staged.sources, sources); XCTAssertEqual(Set(staged.sources.keys), Set(UIWorkerContract.sources))
        let text = String(decoding: try JSONEncoder().encode(staged), as: UTF8.self)
        for excluded in ["PRIVATE_PARENT", "\"model\"", "\"tokens\"", "\"approval\""] { XCTAssertFalse(text.contains(excluded)) }
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent(staged.folder + "/manifest.json"))) as! [String:Any]
        let origin = manifest["ownerVariant"] as! [String:String]
        XCTAssertEqual(origin["id"], variant.id.uuidString); XCTAssertEqual(origin["sha256"], try UIAppearanceVariantOrigin(variant).sha256)
        do { _ = try await service.execute(review); XCTFail("Stage replay") } catch {}
        let compile = try await service.prepareBuild(staged.id)
        XCTAssertTrue(compile.patch.contains("--- a/macOS/BeanieKit/UIWorkerDesign.swift"))
        XCTAssertTrue(compile.patch.contains("Your caf")); await service.revoke(compile.id)
        do { _ = try await service.execute(compile); XCTFail("Cancelled build") } catch {}
        let jobs = try await store.uiWorkerJobs(), variants = try await store.uiAppearanceVariants()
        XCTAssertEqual(jobs, [parent]); XCTAssertEqual(variants, [variant]); XCTAssertEqual(try UIWorkerContract.sourceHashes(root: root), sources)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("local-data/roundtable/team-turns").path))
        let counts = await backend.counts(); XCTAssertEqual(counts.0, 1); XCTAssertEqual(counts.1, 0)
    }
    func testTamperedPatchAfterReviewBlocksCompilerAndOpening() async throws {
        let (root, _, variant) = try await fixture(), backend = LocalBuildBackendFixture()
        let service = UIAppearanceBuildService(root: root, backend: backend)
        let staged = try await service.execute(service.prepareStage(variant.id)), review = try await service.prepareBuild(staged.id)
        try Data("malicious changed patch".utf8).write(to: root.appendingPathComponent(staged.folder + "/change.patch"))
        do { _ = try await service.execute(review); XCTFail("Changed reviewed patch") } catch {}
        do { _ = try await service.preview(staged.id); XCTFail("Stage is not a build") } catch {}
        let counts = await backend.counts(); XCTAssertEqual(counts.1, 0)
    }
    func testTwoServicesOneBuildWinnerAndFailureRetainsPartialsWithoutAutomaticRetry() async throws {
        let (root, _, variant) = try await fixture(), backend = LocalBuildBackendFixture()
        let one = UIAppearanceBuildService(root: root, backend: backend), two = UIAppearanceBuildService(root: root, backend: backend)
        let staged = try await one.execute(one.prepareStage(variant.id))
        let a = try await one.prepareBuild(staged.id), b = try await two.prepareBuild(staged.id)
        async let first = Result(catchingAsync: { try await one.execute(a) }); async let second = Result(catchingAsync: { try await two.execute(b) })
        let results = await [first, second]
        XCTAssertEqual(results.compactMap { try? $0.get() }.count, 1)
        let counts = await backend.counts(); XCTAssertEqual(counts.1, 1)
        let history = try await UIAppearanceBuildService(root: root, backend: backend).attempts()
        XCTAssertEqual(history.count, 1); XCTAssertEqual(history[0].state, "failed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(staged.folder + "/partial-build-fixture.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(staged.folder + "/build-receipt.json").path))
        let next = try await one.prepareStage(variant.id); XCTAssertNotEqual(next.attempt.id, staged.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(next.attempt.folder).path))
    }
    func testCancellationPersistsTerminalAndReopenNeverResumes() async throws {
        let (root, _, variant) = try await fixture(), backend = LocalBuildBackendFixture(pause: true)
        let service = UIAppearanceBuildService(root: root, backend: backend)
        let staged = try await service.execute(service.prepareStage(variant.id)), review = try await service.prepareBuild(staged.id)
        let task = Task { try await service.execute(review) }
        while await backend.counts().1 == 0 { await Task.yield() }
        task.cancel(); let cancelled = try await task.value; XCTAssertEqual(cancelled.state, "cancelled")
        XCTAssertEqual(cancelled.message,"Cancelled. Partial files remain; this attempt will not resume automatically.")
        let store = RoundtableStore(root: root), running = try UIAppearanceBuild(variant: variant, sources: UIWorkerContract.sourceHashes(root: root))
        _ = try await store.saveUIAppearanceBuild(running)
        let reopened = try await UIAppearanceBuildService(root: root, backend: backend).attempts()
        XCTAssertTrue(reopened.contains { $0.id == running.id && $0.state == "interrupted" })
        XCTAssertTrue(reopened.contains { $0.id == cancelled.id && $0.state == "cancelled" })
        let counts = await backend.counts(); XCTAssertEqual(counts.0, 1); XCTAssertEqual(counts.1, 1)
    }
    func testTerminalSaveFailureRetainsExactResultAndRetryOnlyPersists() async throws {
        let (root, _, variant) = try await fixture(), backend = LocalBuildBackendFixture(rejectTerminalSave: true)
        let service = UIAppearanceBuildService(root: root, backend: backend), review = try await service.prepareStage(variant.id)
        do { _ = try await service.execute(review); XCTFail("Rejected terminal save") } catch {}
        let unsaved = await service.hasUnsavedResult(); XCTAssertTrue(unsaved)
        let retained = try await service.attempts(); XCTAssertEqual(retained[0].id, review.attempt.id); XCTAssertEqual(retained[0].state, "awaitingBuild")
        do { _ = try await service.prepareStage(variant.id); XCTFail("New action with unsaved result") } catch {}
        try localBuildSQL(root, "DROP TRIGGER reject_local_result")
        try await service.retryPersistence()
        let saved = try await service.attempts(); XCTAssertEqual(saved.count, 1); XCTAssertEqual(saved[0].id, review.attempt.id); XCTAssertEqual(saved[0].state, "awaitingBuild")
        let counts = await backend.counts(); XCTAssertEqual(counts.0, 1); XCTAssertEqual(counts.1, 0)
        let pending = await service.hasUnsavedResult(); XCTAssertFalse(pending)
    }
    func testStorageBoundsFrozenIdentityOptimisticRevisionAndFutureFormatRefusal() async throws {
        let (root, _, variant) = try await fixture(), store = RoundtableStore(root: root)
        let sources = try UIWorkerContract.sourceHashes(root: root)
        var original = try await store.saveUIAppearanceBuild(UIAppearanceBuild(variant: variant, sources: sources))
        var forged = original; forged.state = "built"; forged.manifestHash = String(repeating:"b",count:64); forged.buildHash = String(repeating:"c",count:64)
        do { _ = try await store.saveUIAppearanceBuild(forged); XCTFail("Skipped build approval/checkpoint") } catch {}
        original.state = "interrupted"; _ = try await store.saveUIAppearanceBuild(original)
        do { _ = try await store.saveUIAppearanceBuild(original); XCTFail("Stale revision") } catch {}
        for _ in 0..<3 { _ = try await store.saveUIAppearanceBuild(UIAppearanceBuild(variant: variant, sources: sources)) }
        do { _ = try await store.saveUIAppearanceBuild(UIAppearanceBuild(variant: variant, sources: sources)); XCTFail("Per-variant cap") } catch {}
        try localBuildSQL(root,"UPDATE ui_appearance_build_format SET version=99")
        do { _ = try await store.uiAppearanceBuilds(); XCTFail("Future format") } catch {}
        do { _ = try await store.saveUIAppearanceBuild(UIAppearanceBuild(variant: variant, sources: sources)); XCTFail("Future write") } catch {}
        try localBuildSQL(root,"UPDATE ui_appearance_build_format SET version=1; UPDATE ui_appearance_builds SET variant_id='bad'")
        do { _ = try await store.uiAppearanceBuilds(); XCTFail("Corrupt identity") } catch {}
    }
    func testReplacedSavedVariantCancellationAndWholeWorkspaceCapacityRefuseBeforeEffects() async throws {
        let (root, parent, variant) = try await fixture(), store = RoundtableStore(root: root)
        let service = UIAppearanceBuildService(root: root), review = try await service.prepareStage(variant.id)
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(variant)) as! [String:Any]
        var style = object["style"] as! [String:Any]; style["headline"] = "Changed exact saved variant"; object["style"] = style
        let changed = try JSONSerialization.data(withJSONObject: object).map { String(format:"%02x",$0) }.joined()
        try localBuildSQL(root,"UPDATE ui_appearance_variants SET payload=X'\(changed)' WHERE id='\(variant.id.uuidString)'")
        do { _ = try await service.execute(review); XCTFail("Replaced saved variant") } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("local-data/ui-worker").path))
        let original = try JSONEncoder().encode(variant).map { String(format:"%02x",$0) }.joined()
        try localBuildSQL(root,"UPDATE ui_appearance_variants SET payload=X'\(original)' WHERE id='\(variant.id.uuidString)'")
        let sources = try UIWorkerContract.sourceHashes(root: root)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try await store.saveUIAppearanceBuild(UIAppearanceBuild(variant: variant, sources: sources))
        }
        do { try await cancelled.value; XCTFail("Cancelled checkpoint") } catch { XCTAssertTrue(error is CancellationError) }
        let empty = try await store.uiAppearanceBuilds(); XCTAssertTrue(empty.isEmpty)
        var variants = [variant]
        for i in 1..<16 {
            var edit = parent.style!; edit.headline = "Capacity variant \(i)"
            let value = try UIAppearanceVariant(parent: UIAppearanceParent(job: parent), style: edit)
            _ = try await store.saveUIAppearanceVariant(value); variants.append(value)
        }
        for value in variants {
            for _ in 0..<4 { _ = try await store.saveUIAppearanceBuild(UIAppearanceBuild(variant: value, sources: sources)) }
        }
        var another = parent; another.id = UUID(); another.revision = 0
        another = try await store.saveUIWorkerJob(another)
        var edit = another.style!; edit.headline = "Unused per-variant capacity"
        let extra = try UIAppearanceVariant(parent: UIAppearanceParent(job: another), style: edit)
        _ = try await store.saveUIAppearanceVariant(extra)
        do { _ = try await store.saveUIAppearanceBuild(UIAppearanceBuild(variant: extra, sources: sources)); XCTFail("Workspace cap") } catch {}
        let full = try await store.uiAppearanceBuilds(); XCTAssertEqual(full.count, 64)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("local-data/ui-worker").path))
    }
}

private extension Result where Failure == Error {
    init(catchingAsync operation: () async throws -> Success) async {
        do { self = .success(try await operation()) } catch { self = .failure(error) }
    }
}
