import Foundation
import CSQLite
import BeanieKitCore

actor HandoffReturnGate {
    static let shared=HandoffReturnGate()
    private var armed=false,entered=false
    private var waiting:CheckedContinuation<Void,Never>?,release:CheckedContinuation<Void,Never>?
    func arm() {armed=true;entered=false}
    func pauseIfArmed() async {
        guard armed else {return};armed=false;entered=true;waiting?.resume();waiting=nil
        await withCheckedContinuation {release=$0}
    }
    func waitForEntry() async {if !entered {await withCheckedContinuation {waiting=$0}}}
    func resume() {release?.resume();release=nil}
}

/// Compiles the actual native library class; no views/windows/provider calls.
@main struct LinkedWorkPreviewChecks {
    @MainActor static func main() async throws {
        guard CommandLine.arguments.count == 2 else { fatalError("Exact isolated fixture root required") }
        let root=URL(fileURLWithPath:CommandLine.arguments[1]).resolvingSymlinksInPath()
        try await LocalAppearanceLibraryChecks.run(root: root)
        let store=RoundtableStore(root:root)
        let preparation=UIImplementationService(root:root)
        let unapproved=try await preparation.prepare(brief:"Non-executable evidence fixture",model:TeamModel(provider:.codex,model:"gpt-work-native-fixture",source:"offline"),executable:"/usr/bin/false")
        await preparation.revoke(unapproved.id)
        var job=unapproved.job
        job.sources=try UIWorkerContract.sourceHashes(root:root,matching:Dictionary(uniqueKeysWithValues:UIWorkerContract.legacySources.map {($0,"")}))
        job.style=UIWorkerStyle(headline:"Work preview guards",subtitle:"No execution or model call",layout:"split",density:"compact",accent:"teal",butlerSize:64)
        let folder=root.appendingPathComponent(job.folder)
        func files(_ names:Set<String>)throws->[String:String] {
            var result:[String:String]=[:]
            for name in names {
                let path=folder.appendingPathComponent(name);try FileManager.default.createDirectory(at:path.deletingLastPathComponent(),withIntermediateDirectories:true)
                let data=Data(("NOT EXECUTABLE: "+name).utf8);try data.write(to:path);result[name]=UIWorkerContract.hash(data)
            };return result
        }
        let inputs=try files(UIWorkerContract.stagedFiles(version:1)),outputs=try files(UIWorkerContract.builtFiles(version:1))
        let style=try JSONSerialization.jsonObject(with:JSONEncoder().encode(job.style))
        let manifest=try JSONSerialization.data(withJSONObject:["version":1,"style":style,"files":inputs]),receipt=try JSONSerialization.data(withJSONObject:["version":1,"files":outputs])
        try manifest.write(to:folder.appendingPathComponent("manifest.json"));try receipt.write(to:folder.appendingPathComponent("build-receipt.json"))
        job.manifestHash=UIWorkerContract.hash(manifest);job.buildHash=UIWorkerContract.hash(receipt);job.state="built"
        var saved=try await store.saveUIWorkerJob(job)
        let reference=try await ProjectBuildReference.checked(saved.id,root:root),library=UIImplementationLibrary(root:root)
        try await library.openLinkedPreview(reference)
        precondition(library.previewJob == saved && !library.busy,"Exact linked job must publish")
        library.closePreview();precondition(library.previewJob == nil,"Close clears presentation")

        library.review(model:saved.model,executable:"/usr/bin/false")
        precondition(library.busy,"Synchronous preparation barrier")
        do {try await library.openLinkedPreview(reference);fatalError("Busy worker silently accepted navigation")}
        catch {precondition(error.localizedDescription.contains("busy"),"Busy failure must explain why editor stays open")}
        library.cancel();await library.wait();precondition(library.previewJob == nil && library.pending == nil && !library.busy)
        saved.message="Changed job revision after work link";saved=try await store.saveUIWorkerJob(saved)
        do {try await library.openLinkedPreview(reference);fatalError("Newer job replaced linked evidence")}
        catch {precondition(error.localizedDescription.contains("linked build changed"))}
        precondition(library.previewJob == nil && !library.busy)
        let fresh=try await ProjectBuildReference.checked(saved.id,root:root)
        let cancelled=Task { @MainActor in withUnsafeCurrentTask {$0?.cancel()};try await library.openLinkedPreview(fresh) }
        do {try await cancelled.value;fatalError("Cancelled navigation published")}
        catch {precondition(error is CancellationError)}
        precondition(library.previewJob == nil && !library.busy)

        // A real SQLite exclusive lock delays the actual final loader. Invalidate
        // while it awaits that read; no synthetic delay in production code.
        let ready=DispatchSemaphore(value:0),done=DispatchSemaphore(value:0)
        let database=root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path
        DispatchQueue.global().async {
            var db:OpaquePointer?;precondition(sqlite3_open(database,&db)==SQLITE_OK)
            defer {sqlite3_close(db);done.signal()}
            precondition(sqlite3_exec(db,"BEGIN EXCLUSIVE",nil,nil,nil)==SQLITE_OK)
            ready.signal();Thread.sleep(forTimeInterval:0.4)
            precondition(sqlite3_exec(db,"COMMIT",nil,nil,nil)==SQLITE_OK)
        }
        precondition(ready.wait(timeout:.now()+2) == .success)
        let invalidator=Task { @MainActor in try await Task.sleep(for:.milliseconds(50));library.invalidate() }
        do {try await library.openLinkedPreview(fresh);fatalError("Invalidated delayed navigation published")}
        catch {precondition(error.localizedDescription.contains("navigation was cancelled"))}
        try await invalidator.value;precondition(done.wait(timeout:.now()+2) == .success)
        precondition(library.previewJob == nil && !library.busy)
        let jobs=try await store.uiWorkerJobs();precondition(jobs == [saved],"Unapproved preparation created no model/build job")
        precondition(!FileManager.default.fileExists(atPath:folder.appendingPathComponent("stage-request.json").path))
        // Actual saved-work text handoff through this same native library.
        var work=ProjectWork(profileID:"beaniekit")
        work.title="Appearance iteration";work.outcome="Keep the action visible";work.acceptance="Inspect the compact layout";work.notes="PRIVATE_HANDOFF_COMMENTARY"
        work=try await store.saveProjectWork(work)
        let brief=try ProjectAppearanceBrief(work:work,includesReview:false),before=library.brief
        library.review(model:saved.model,executable:"/usr/bin/false");await library.wait()
        precondition(library.pending != nil && !library.busy,"Fixture preparation must create a review, never run it")
        try await library.acceptProjectBrief(brief,replacing:before)
        precondition(library.brief==brief.text && library.pending==nil && !library.busy && !library.approvedWork)
        precondition(!library.brief.contains("PRIVATE_"))
        do {try await library.acceptProjectBrief(brief,replacing:before);fatalError("Old destination snapshot accepted twice")}
        catch {precondition(error.localizedDescription.contains("worker brief changed"))}
        let accepted=library.brief
        work.notes="Changed after review";work=try await store.saveProjectWork(work)
        do {try await library.acceptProjectBrief(brief,replacing:accepted);fatalError("Changed work replaced draft")}
        catch {precondition(error.localizedDescription.contains("saved work changed"))}
        precondition(library.brief==accepted && !library.busy)
        let latest=try ProjectAppearanceBrief(work:work,includesReview:false)
        let cancelledCopy=Task { @MainActor in withUnsafeCurrentTask {$0?.cancel()};try await library.acceptProjectBrief(latest,replacing:accepted) }
        do {try await cancelledCopy.value;fatalError("Cancelled handoff published")}catch {precondition(error is CancellationError)}
        precondition(library.brief==accepted && !library.busy)

        await HandoffReturnGate.shared.arm()
        let finalHop=Task { @MainActor in try await library.acceptProjectBrief(latest,replacing:accepted) }
        await HandoffReturnGate.shared.waitForEntry()
        finalHop.cancel();await HandoffReturnGate.shared.resume()
        do {try await finalHop.value;fatalError("Cancelled final return published the brief")}
        catch {precondition(error is CancellationError)}
        precondition(library.brief==accepted && !library.busy,"Final-return cancellation must preserve destination")

        let copyReady=DispatchSemaphore(value:0),copyDone=DispatchSemaphore(value:0)
        DispatchQueue.global().async {
            var db:OpaquePointer?;precondition(sqlite3_open(database,&db)==SQLITE_OK)
            defer {sqlite3_close(db);copyDone.signal()}
            precondition(sqlite3_exec(db,"BEGIN EXCLUSIVE",nil,nil,nil)==SQLITE_OK)
            copyReady.signal();Thread.sleep(forTimeInterval:0.4)
            precondition(sqlite3_exec(db,"COMMIT",nil,nil,nil)==SQLITE_OK)
        }
        precondition(copyReady.wait(timeout:.now()+2) == .success)
        let editor=Task { @MainActor in try await Task.sleep(for:.milliseconds(50));library.brief="Owner edited during handoff" }
        do {try await library.acceptProjectBrief(latest,replacing:accepted);fatalError("Delayed handoff overwrote owner edit")}
        catch {precondition(error.localizedDescription.contains("changed or the handoff was cancelled"))}
        try await editor.value;precondition(copyDone.wait(timeout:.now()+2) == .success)
        precondition(library.brief=="Owner edited during handoff" && library.pending==nil && !library.busy)
        let unchangedJobs=try await store.uiWorkerJobs();precondition(unchangedJobs==[saved])
        print("PASS: actual native preview and work-handoff guards; exact snapshot copy, old approval cleared, stale/double/busy/cancel refusal, SQLite-delayed destination edit preserved; no windows, models or builds executed")
    }
}
