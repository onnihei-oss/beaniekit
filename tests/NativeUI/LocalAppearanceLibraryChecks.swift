import Foundation
import CSQLite
import BeanieKitCore

private struct NeverLocalVariantModel: UIWorkerGenerating {
    func generate(_ review: UIWorkerReview) async throws -> TeamTurnReply { fatalError("Local variants must never call a model") }
}
private struct NeverLocalVariantBackend: UIWorkerBuilding {
    func perform(root: URL, job: UIWorkerJob, action: String) async throws -> String { fatalError("Local variants must never stage/build") }
}
enum LocalAppearanceLibraryChecks {
    @MainActor static func run(root supplied: URL) async throws {
        let root = supplied.appendingPathComponent("local-variant-library-fixture")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker); try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("Offline marker only".utf8).write(to: file, options: .withoutOverwriting)
        }
        let style = UIWorkerStyle(headline: "Library baseline", subtitle: "No model or artifacts", layout: "split", density: "compact", accent: "teal", butlerSize: 64)
        let raw: [String:Any] = ["id":UUID().uuidString,"revision":0,"updatedAt":0,"brief":"Private original brief",
            "model":["provider":"codex","model":"gpt-local-fixture","source":"OFFLINE METADATA"],"state":"awaitingBuild",
            "sources":Dictionary(uniqueKeysWithValues:UIWorkerContract.sources.map {($0,String(repeating:"a",count:64))}),
            "response":"Private original response","style":try JSONSerialization.jsonObject(with:JSONEncoder().encode(style)),
            "manifestHash":String(repeating:"b",count:64),"message":"Metadata only"]
        let store = RoundtableStore(root: root)
        let parent = try await store.saveUIWorkerJob(JSONDecoder().decode(UIWorkerJob.self, from: JSONSerialization.data(withJSONObject: raw)))
        let reference = try UIAppearanceParent(job: parent)
        let library = UIImplementationLibrary(root: root, service: UIImplementationService(root: root, client: NeverLocalVariantModel(), backend: NeverLocalVariantBackend()))
        func draft(_ title: String) throws -> UIAppearanceVariant {
            var edited = style; edited.headline = title; return try UIAppearanceVariant(parent: reference, style: edited)
        }
        func sql(_ command: String) throws {
            var db: OpaquePointer?
            guard sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db) == SQLITE_OK else { fatalError("Fixture database unavailable") }
            defer { sqlite3_close(db) }
            guard sqlite3_exec(db, command, nil, nil, nil) == SQLITE_OK else { fatalError("Fixture SQL setup failed") }
        }
        let first = try draft("Synchronous acceptance")
        let accepted = try library.beginLocalVariantSave(first)
        precondition(library.savingLocalVariant && library.workPending, "Save was not registered synchronously before any task could run")
        library.cancel() // The actual normal-Quit live cancellation path.
        precondition(library.savingLocalVariant && library.workPending, "Live cancellation killed an accepted local save")
        await accepted.value; await library.wait()
        precondition(!library.hasUnsavedResults && !library.workPending)
        try sql("CREATE TRIGGER fail_local_variant BEFORE INSERT ON ui_appearance_variants BEGIN SELECT RAISE(ABORT,'fixture local save rejected'); END")
        let second = try draft("Keep the exact retry identity")
        await (try library.beginLocalVariantSave(second)).value
        precondition(library.localVariantSaveFailed && library.hasUnsavedResults && library.workPending)
        precondition(library.localVariantError.contains("fixture local save rejected"))
        await (try library.beginLocalVariantSave(second)).value
        precondition(library.localVariantError.contains("fixture local save rejected"), "Retry changed its accepted identity")
        try sql("DROP TRIGGER fail_local_variant")
        try await library.retryLocalVariantSave()
        let recovered = try await store.uiAppearanceVariants()
        precondition(recovered.count == 2 && recovered.filter { $0.id == second.id }.count == 1)
        precondition(!library.workPending && !library.hasUnsavedResults)
        // An uncertain prior commit is reconciled exactly without another insert.
        let committed = try draft("Already committed exact record")
        _ = try await store.saveUIAppearanceVariant(committed)
        try await library.saveLocalVariant(committed)
        let reconciled = try await store.uiAppearanceVariants(); precondition(reconciled.count == 3)
        var object = try JSONSerialization.jsonObject(with:JSONEncoder().encode(committed)) as! [String:Any]
        var changedStyle = object["style"] as! [String:Any];changedStyle["headline"] = "Do not replace this identity";object["style"] = changedStyle
        let mismatch = try JSONDecoder().decode(UIAppearanceVariant.self,from:JSONSerialization.data(withJSONObject:object))
        await (try library.beginLocalVariantSave(mismatch)).value
        precondition(library.localVariantSaveFailed && library.workPending)
        library.discardUnsavedLocalVariant();precondition(!library.workPending)
        let after = try await store.uiAppearanceVariants();precondition(after == reconciled)
        let editor = UUID(); library.localVariantEditorOpened(editor)
        let fourth = try draft("Wait for successful native editor closure")
        await (try library.beginLocalVariantSave(fourth, editorID: editor)).value
        precondition(library.workPending && !library.hasUnsavedResults, "Successful modal closure was not tracked")
        var waitStarted = false, waitReturned = false
        let waiting = Task { @MainActor in waitStarted = true; await library.wait(); waitReturned = true }
        while !waitStarted { await Task.yield() }
        await Task.yield()
        precondition(!waitReturned, "Quit wait returned before the accepted editor closed")
        library.localVariantEditorClosed(UUID())
        await Task.yield()
        precondition(!waitReturned, "An unrelated editor released the accepted editor wait")
        library.localVariantEditorClosed(editor); await waiting.value
        precondition(waitReturned && !library.workPending)
        let jobs = try await store.uiWorkerJobs();precondition(jobs == [parent])
        precondition(!FileManager.default.fileExists(atPath:root.appendingPathComponent("local-data/ui-worker").path))
        precondition(!FileManager.default.fileExists(atPath:root.appendingPathComponent("local-data/roundtable/team-turns").path))
        // Recovery itself can fail saving an interrupted checkpoint on reopen.
        // The actual cached library must retain that result and protect Quit.
        let running = try await store.saveUIAppearanceBuild(UIAppearanceBuild(variant: first, sources: parent.sources))
        try sql("CREATE TRIGGER fail_interrupted_build BEFORE UPDATE ON ui_appearance_builds BEGIN SELECT RAISE(ABORT,'fixture interrupted save rejected'); END")
        let reopened = UIImplementationLibrary(root: root, service: UIImplementationService(root: root, client: NeverLocalVariantModel(), backend: NeverLocalVariantBackend()))
        await reopened.load()
        precondition(reopened.localBuildSaveFailed && reopened.hasUnsavedResults && reopened.workPending)
        precondition(reopened.localBuilds.count == 1 && reopened.localBuilds[0].id == running.id && reopened.localBuilds[0].state == "interrupted")
        reopened.cancel(); await reopened.wait()
        precondition(reopened.localBuildSaveFailed && reopened.workPending, "Quit cancellation erased the unsaved interrupted result")
        reopened.review(model: parent.model, executable: "/usr/bin/false")
        precondition(reopened.pending == nil && !reopened.busy, "An unsaved local build permitted new model preparation")
        try sql("DROP TRIGGER fail_interrupted_build")
        reopened.retryLocalBuildPersistence(); await reopened.wait()
        precondition(!reopened.localBuildSaveFailed && !reopened.workPending && reopened.localBuilds[0].state == "interrupted")
        precondition(!FileManager.default.fileExists(atPath:root.appendingPathComponent("local-data/ui-worker").path))
        print("PASS: actual native library synchronous registration, live-cancel independence, retained failure, exact retry after repaired SQLite, uncertain-commit reconciliation, successful editor closure and explicit discard; zero model/backend/artifact operations")
        print("PASS: native library reopen recovery save failure retains exact interrupted local build, blocks Quit/new model preparation, and persistence-only retry recovers without artifact creation")
    }
}
