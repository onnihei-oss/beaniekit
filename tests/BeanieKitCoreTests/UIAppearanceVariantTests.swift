import XCTest
import CSQLite
@testable import BeanieKitCore

final class UIAppearanceVariantTests: XCTestCase {
    private var original: UIWorkerStyle { UIWorkerStyle(headline: "Original workshop", subtitle: "A saved appearance", layout: "split", density: "comfortable", accent: "teal", butlerSize: 64) }
    private func root() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Local variants café \(UUID())")
        for marker in Workspace.markers {
            let p = root.appendingPathComponent(marker); try FileManager.default.createDirectory(at: p.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("Offline marker; never executed".utf8).write(to: p)
        }
        return root
    }
    private func job(_ store: RoundtableStore, renderer: Int = 4) async throws -> UIWorkerJob {
        let paths = renderer == 1 ? UIWorkerContract.legacySources : renderer == 2 ? UIWorkerContract.legacyAnimatedSources : renderer == 3 ? UIWorkerContract.greetingSources : renderer == 4 ? UIWorkerContract.riggedSources : renderer == 5 ? UIWorkerContract.contactSources : UIWorkerContract.attachedSources
        var j = UIWorkerJob(id: UUID(), brief: "PRIVATE_BRIEF", model: TeamModel(provider: .codex, model: "gpt-fixture", source: "OFFLINE FIXTURE"), sources: Dictionary(uniqueKeysWithValues: paths.map { ($0,String(repeating: "a", count: 64)) }))
        j.style = original; j.state = "awaitingBuild"; j.manifestHash = String(repeating: "b", count: 64); j.response = "PRIVATE_RESPONSE"
        return try await store.saveUIWorkerJob(j)
    }
    private func variant(_ job: UIWorkerJob, headline: String = "Edited by the owner") throws -> UIAppearanceVariant {
        var style = try XCTUnwrap(job.style); style.headline = headline; style.density = "compact"; style.accent = "brass"; style.butlerSize = 80
        return try UIAppearanceVariant(parent: UIAppearanceParent(job: job), style: style)
    }
    private func sql(_ root: URL, _ text: String) throws {
        var db: OpaquePointer?; XCTAssertEqual(sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }; XCTAssertEqual(sqlite3_exec(db, text, nil, nil, nil), SQLITE_OK)
    }
    private func altered(_ value: UIAppearanceVariant, _ edit: (inout [String:Any]) -> Void) throws -> UIAppearanceVariant {
        var data = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String:Any]); edit(&data)
        return try JSONDecoder().decode(UIAppearanceVariant.self, from: JSONSerialization.data(withJSONObject: data))
    }
    func testOwnerVariantReopensWithoutModelMetadataArtifactsOrParentMutation() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }; let store = RoundtableStore(root: root)
        let initial = try await store.uiAppearanceVariants(); XCTAssertTrue(initial.isEmpty)
        for renderer in [1,2,3,4,5,6] {
            let parent = try await job(store, renderer: renderer), draft = try variant(parent)
            let saved = try await store.saveUIAppearanceVariant(draft); XCTAssertEqual(saved, draft)
            let loaded = try await RoundtableStore(root: root).uiAppearanceVariants(); XCTAssertTrue(loaded.contains(saved))
            XCTAssertEqual(saved.parent.rendererVersion, renderer); XCTAssertEqual(saved.parent.style, original)
            let bytes = String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
            for excluded in ["PRIVATE_", "tokens", "model", "approval", "executable", "sources", "buildHash"] { XCTAssertFalse(bytes.contains(excluded), excluded) }
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(parent.folder).path))
            let jobs = try await store.uiWorkerJobs(); XCTAssertEqual(jobs.first(where: { $0.id == parent.id }), parent)
        }
        let sessions = try await store.list(); XCTAssertTrue(sessions.isEmpty)
    }
    func testStrictStyleParentAndFormatBoundsNeverTruncate() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }; let store = RoundtableStore(root: root)
        let parent = try await job(store), reference = try UIAppearanceParent(job: parent)
        XCTAssertThrowsError(try UIAppearanceVariant(parent: reference, style: original))
        for text in [String(repeating: "🧶", count: 25), "Contains\ncontrol", " "] {
            var style = original; style.headline = text; XCTAssertThrowsError(try UIAppearanceVariant(parent: reference, style: style))
        }
        var style = original; style.headline = String(repeating: "🧶", count: 24); style.subtitle = String(repeating: "🧶", count: 45)
        let exact = try UIAppearanceVariant(parent: reference, style: style); XCTAssertEqual(exact.style.headline.utf8.count, 96); XCTAssertEqual(exact.style.subtitle.utf8.count, 180)
        style.butlerSize = 81; XCTAssertThrowsError(try UIAppearanceVariant(parent: reference, style: style))
        var failed = parent; failed.state = "failed"; XCTAssertThrowsError(try UIAppearanceParent(job: failed))
        let future = try altered(exact) { $0["version"] = 2 }; XCTAssertThrowsError(try future.validate())
        do { _ = try await store.saveUIAppearanceVariant(future); XCTFail("Future variant saved") } catch {}
        let kept = try await store.uiAppearanceVariants(); XCTAssertTrue(kept.isEmpty)
    }
    func testFrozenParentChangeRefusesNewSaveWhileHistoryRemainsReadable() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }; let store = RoundtableStore(root: root)
        let parent = try await job(store), first = try variant(parent); _ = try await store.saveUIAppearanceVariant(first)
        let pending = try variant(parent, headline: "Keep this draft")
        var changed = parent; changed.message = "A newer job revision"; changed = try await store.saveUIWorkerJob(changed)
        XCTAssertFalse(pending.parent.matches(changed))
        do { _ = try await store.saveUIAppearanceVariant(pending); XCTFail("Stale parent accepted") } catch {}
        let kept = try await RoundtableStore(root: root).uiAppearanceVariants(); XCTAssertEqual(kept, [first]); XCTAssertEqual(pending.style.headline, "Keep this draft")
        try sql(root, "DELETE FROM ui_worker_jobs")
        let historical = try await store.uiAppearanceVariants(); XCTAssertEqual(historical, [first])
        do { _ = try await store.saveUIAppearanceVariant(pending); XCTFail("Missing parent accepted") } catch {}
    }
    func testConcurrentDuplicateSaveHasOneImmutableWinnerAndFailureKeepsDraft() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }; let store = RoundtableStore(root: root)
        let parent = try await job(store), draft = try variant(parent)
        let successes = await withTaskGroup(of: Bool.self, returning: Int.self) { group in
            for _ in 0..<2 { group.addTask { (try? await RoundtableStore(root: root).saveUIAppearanceVariant(draft)) != nil } }
            var count = 0; for await success in group { if success { count += 1 } }; return count
        }
        XCTAssertEqual(successes, 1)
        try sql(root, "CREATE TRIGGER fail_variant BEFORE INSERT ON ui_appearance_variants BEGIN SELECT RAISE(ABORT,'fixture storage failure'); END")
        let second = try variant(parent, headline: "Retain after failed save")
        do { _ = try await store.saveUIAppearanceVariant(second); XCTFail("Injected failure saved") } catch {}
        XCTAssertEqual(second.style.headline, "Retain after failed save")
        let kept = try await store.uiAppearanceVariants(); XCTAssertEqual(kept, [draft])
        let jobs = try await store.uiWorkerJobs(); XCTAssertEqual(jobs, [parent])
    }
    func testCancellationBeforeAccessCreatesNoStorageAndFutureOrCorruptFormatCannotBeAdopted() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }; let store = RoundtableStore(root: root)
        let parent = try await job(store), draft = try variant(parent), missing = root.appendingPathComponent("never-accessed")
        let cancelled = Task { withUnsafeCurrentTask { $0?.cancel() }; return try await RoundtableStore(root: missing).saveUIAppearanceVariant(draft) }
        do { _ = try await cancelled.value; XCTFail("Cancelled save accessed storage") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
        _ = try await store.saveUIAppearanceVariant(draft)
        try sql(root, "UPDATE ui_appearance_variant_format SET version=2")
        do { _ = try await store.uiAppearanceVariants(); XCTFail("Future format read") } catch {}
        do { _ = try await store.saveUIAppearanceVariant(variant(parent)); XCTFail("Future format overwritten") } catch {}
        try sql(root, "UPDATE ui_appearance_variant_format SET version=1; UPDATE ui_appearance_variants SET parent_id='wrong'")
        do { _ = try await store.uiAppearanceVariants(); XCTFail("Mismatched metadata adopted") } catch {}
        do { _ = try await store.saveUIAppearanceVariant(variant(parent)); XCTFail("Corrupt history ignored") } catch {}
    }
    func testHistoryBoundsPreserveAllRowsAndOriginalJob() async throws {
        let root = try root(); defer { try? FileManager.default.removeItem(at: root) }; let store = RoundtableStore(root: root)
        for _ in 0..<4 {
            let parent = try await job(store)
            for index in 0..<16 { _ = try await store.saveUIAppearanceVariant(variant(parent, headline: "Variant \(index)")) }
            do { _ = try await store.saveUIAppearanceVariant(variant(parent)); XCTFail("Per-parent cap exceeded") } catch {}
        }
        let parent = try await job(store)
        do { _ = try await store.saveUIAppearanceVariant(variant(parent)); XCTFail("Workspace cap exceeded") } catch {}
        let kept = try await RoundtableStore(root: root).uiAppearanceVariants(); XCTAssertEqual(kept.count, 64)
        let jobs = try await store.uiWorkerJobs(); XCTAssertEqual(jobs.count, 5)
    }
}
