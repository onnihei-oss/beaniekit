import Foundation
import CSQLite
import BeanieKitCore

actor SourceHandoffReturnGate {
    static let shared = SourceHandoffReturnGate()
    private var armed=false,entered=false
    private var waiting:CheckedContinuation<Void,Never>?,release:CheckedContinuation<Void,Never>?
    func arm() { armed=true;entered=false }
    func pauseIfArmed() async {
        guard armed else {return};armed=false;entered=true;waiting?.resume();waiting=nil
        await withCheckedContinuation {release=$0}
    }
    func waitForEntry() async {if !entered {await withCheckedContinuation {waiting=$0}}}
    func resume() {release?.resume();release=nil}
}
private struct NoHandoffModel:SourcePatchGenerating {
    func generate(_ review:SourcePatchReview,deadline:ExecutionDeadline) async throws ->TeamTurnReply {throw SessionStoreError.invalid("Fixed failure fixture; no model contacted")}
}
private struct NoHandoffCompiler:SourcePreviewCompiling {
    func compile(root:URL,attempt:SourcePreviewBuild,deadline:ExecutionDeadline)async throws ->String {throw SessionStoreError.invalid("Fixed failure fixture; no compiler process")}
}
enum SourceWorkHandoffChecks {
    @MainActor static func run(root:URL,staged:UUID) async throws {
        let store=RoundtableStore(root:root),model=TeamModel(provider:.codex,model:"gpt-source-fixture",source:"No model calls")
        let library=SourcePatchLibrary(root:root,service:SourcePatchService(root:root,client:NoHandoffModel()),previewService:SourcePreviewService(root:root,compiler:NoHandoffCompiler()))
        let path=root.appendingPathComponent("OwnerSelected.swift")
        try Data("import SwiftUI\nstruct Sample:View {var body:some View {Text(\"Fixture\")}}\n".utf8).write(to:path,options:.withoutOverwriting)
        let selected=try SelectedProjectSource.read(path)
        var work=ProjectWork(profileID:"beaniekit");work.title="Source task handoff";work.outcome="Readable approval controls";work.acceptance="Inspect compact layout";work.notes="PRIVATE_HANDOFF_NOTE"
        work=try await store.saveProjectWork(work)
        let brief=try ProjectSourceBrief(work:work,includesReview:false)
        func patchReview() async throws -> SourcePatchReview {
            try library.select(selected);library.brief="Existing owner source task"
            library.review(model:model,executable:"/usr/bin/false");await library.wait()
            guard let review=library.pending else {fatalError(library.error)};return review
        }
        func buildReview() async throws ->SourcePreviewReview {
            try library.select(selected);library.previewViewType="Sample";library.reviewPreview(staged);await library.wait()
            guard let review=library.pendingPreview else {fatalError(library.error)};return review
        }
        func refused(_ value:ProjectSourceBrief,_ snapshot:SourcePatchDraftSnapshot,workspace:()->Bool = {true}) async {
            do {try await library.acceptProjectBrief(value,replacing:snapshot,isCurrentWorkspace:workspace);fatalError("Unreviewed or stale handoff accepted")}
            catch {}
        }
        func sql(_ text:String) {
            var db:OpaquePointer?;precondition(sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path,&db)==SQLITE_OK);defer {sqlite3_close(db)}
            precondition(sqlite3_exec(db,text,nil,nil,nil)==SQLITE_OK)
        }
        // Failed source-record check preserves both kinds of outstanding review.
        let oldPatch=try await patchReview(),patchSnapshot=library.projectBriefDestination()
        work.notes += " changed";work=try await store.saveProjectWork(work)
        await refused(brief,patchSnapshot)
        precondition(library.pending?.id==oldPatch.id && library.source?.hash==selected.hash && library.brief==patchSnapshot.brief && !library.busy)
        let oldBuild=try await buildReview(),buildSnapshot=library.projectBriefDestination()
        await refused(brief,buildSnapshot)
        precondition(library.pendingPreview?.id==oldBuild.id && library.source?.hash==selected.hash && library.brief==buildSnapshot.brief && !library.busy)
        let latest=try ProjectSourceBrief(work:work,includesReview:false)
        let cancelled=Task { @MainActor in withUnsafeCurrentTask {$0?.cancel()};try await library.acceptProjectBrief(latest,replacing:buildSnapshot,isCurrentWorkspace:{true}) }
        do {try await cancelled.value;fatalError("Pre-cancelled adoption accepted")}catch {precondition(error is CancellationError)}
        precondition(library.pendingPreview?.id==oldBuild.id && library.source?.hash==selected.hash)
        await refused(latest,buildSnapshot,workspace:{false})
        precondition(library.pendingPreview?.id==oldBuild.id && library.source?.hash==selected.hash)
        // Destination changes cannot be undone to make an old token valid again.
        for change in 0..<3 {
            let snapshot=library.projectBriefDestination()
            if change==0 {let before=library.brief;library.brief="Edited away";library.brief=before}
            if change==1 {library.clearSource();try library.select(selected)}
            if change==2 {let before=library.previewViewType;library.previewViewType="Other";library.previewViewType=before}
            await refused(latest,snapshot);precondition(library.brief==snapshot.brief && library.source?.hash==selected.hash)
        }
        let other=SourcePatchLibrary(root:root)
        await refused(latest,other.projectBriefDestination())
        // Exact final-return cancellation, workspace change and destination edit.
        for change in 0..<3 {
            let pending=try await patchReview(),snapshot=library.projectBriefDestination();var current=true
            await SourceHandoffReturnGate.shared.arm()
            let operation=Task { @MainActor in try await library.acceptProjectBrief(latest,replacing:snapshot,isCurrentWorkspace:{current}) }
            await SourceHandoffReturnGate.shared.waitForEntry()
            precondition(library.busy)
            await refused(latest,snapshot) // Busy reservation prevents a competing adoption.
            if change==0 {operation.cancel()}
            if change==1 {current=false}
            if change==2 {library.brief="Owner changed task while rechecking"}
            await SourceHandoffReturnGate.shared.resume()
            do {try await operation.value;fatalError("Delayed invalid adoption accepted")}catch {}
            precondition(!library.busy && library.source?.hash==selected.hash)
            if change<2 {precondition(library.pending?.id==pending.id && library.brief==snapshot.brief)}
            else {precondition(library.brief=="Owner changed task while rechecking")}
        }
        // Local throwing clients exercise failed-result persistence. They never
        // contact a provider or invoke a compiler; reject the terminal update.
        // One ordinary fixed failure creates the additive build table first.
        let primer=try await buildReview();library.approvePreview(primer);await library.wait()
        precondition(!library.hasUnsavedResults)
        for build in [false,true] {
            if build {_ = try await buildReview()} else {_ = try await patchReview()}
            let snapshot=library.projectBriefDestination()
            let table=build ? "source_preview_builds":"source_patch_jobs"
            sql("CREATE TRIGGER handoff_reject BEFORE UPDATE ON \(table) BEGIN SELECT RAISE(ABORT,'handoff fixture update rejection'); END")
            if build {library.approvePreview(library.pendingPreview!)} else {library.approve(library.pending!)}
            await library.wait();precondition(library.hasUnsavedResults)
            await refused(latest,snapshot)
            sql("DROP TRIGGER handoff_reject")
            if build {library.retryPreviewSave()} else {library.retrySave()}
            await library.wait();precondition(!library.hasUnsavedResults)
            await refused(latest,snapshot) // Consumed review ID cannot still match.
        }
        // A handoff never reads the old source or its artifacts implicitly.
        let pending=try await patchReview(),snapshot=library.projectBriefDestination()
        let beforeBuilds=try await store.sourcePreviewBuilds(),beforeJobs=try await store.sourcePatchJobs()
        try FileManager.default.moveItem(at:path,to:root.appendingPathComponent("OriginalUnavailable.swift"))
        try await library.acceptProjectBrief(latest,replacing:snapshot,isCurrentWorkspace:{true})
        precondition(library.brief==latest.text && !library.brief.contains("PRIVATE_") && library.source==nil && library.pending==nil && library.pendingPreview==nil && !library.workPending && !library.approvedWork)
        library.approve(pending);await library.wait();precondition(!library.workPending)
        let builds=try await store.sourcePreviewBuilds(),jobs=try await store.sourcePatchJobs()
        precondition(builds==beforeBuilds && jobs==beforeJobs && builds.allSatisfy {$0.state=="failed"} && jobs.count==2)
        print("PASS: native source-task handoff privacy, token/ABA/selection/preview/consumed-review, both pending approvals, busy/unsaved/workspace/cancellation guards and no implicit source read; fixed failure clients only, no provider or compiler process")
    }
}
