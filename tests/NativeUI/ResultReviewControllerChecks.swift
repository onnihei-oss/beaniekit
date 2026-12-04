import Foundation
import CSQLite
import BeanieKitCore

private actor ResultLostAcknowledgement:WorkResultSaving {
    let store:RoundtableStore
    private var first=true
    init(_ store:RoundtableStore) {self.store=store}
    func saveWorkResult(_ value:WorkResultAssessment) async throws -> WorkResultAssessment {
        let saved=try await store.saveWorkResult(value)
        if first {first=false;throw POSIXError(.EIO)}
        return saved
    }
}
@MainActor enum ResultReviewControllerChecks {
    static func run(root:URL,settings:WorkspaceSettings) async throws {
        guard let original=settings.currentProject else {fatalError("Original fixture project missing")}
        let folder=root.appendingPathComponent("result-review-external-project")
        let project=try WorkspaceProject(name:"Portfolio result review",goal:"Inspect the real project result",folder:folder.path)
        await settings.switchProject(project.id,adding:project)
        let store=RoundtableStore(root:root,projectID:project.id)
        var work=ProjectWork(profileID:project.profile.id);work.title="Gallery helper";work.outcome="Improve source";work.acceptance="Review source; runtime remains unchecked";work.notes="PRIVATE_REVIEW_NOTE";work=try await store.saveProjectWork(work)
        _ = try await store.saveWorkCapabilities(WorkCapabilities(projectID:project.id))
        let file=try WorkFile(id:"f1",path:"Gallery.swift",base:"func gallery() -> Int {1}\n")
        var attempt=try WorkAttempt(projectID:project.id,task:ProjectSourceWork(work),files:[file],skills:[],behavior:WorkCapabilities(projectID:project.id).behavior,capabilitiesRevision:1,model:TeamModel(provider:.codex,model:"gpt-review-offline",source:"No call"))
        attempt=try await store.saveWorkAttempt(attempt)
        attempt.response=String(decoding:try JSONSerialization.data(withJSONObject:["version":1,"summary":"Improve sample","files":[["id":"f1","baseSHA256":file.hash,"edits":[["old":"{1}","new":"{2}"]]]]]),as:UTF8.self);attempt.state="proposed";attempt.tokens=20;attempt=try await store.saveWorkAttempt(attempt)
        attempt.state="staging";attempt=try await store.saveWorkAttempt(attempt);attempt.manifestHash=try WorkBundleFiles.stage(root:root,attempt:attempt);attempt.state="staged";attempt=try await store.saveWorkAttempt(attempt)
        let worker=settings.multiFileWorker()!;await worker.load();worker.openTask(work.id)
        worker.editTitle("Keep dirty title",epoch:worker.epoch);worker.reviewResult(attempt.id);await worker.wait();precondition(worker.resultReview==nil && worker.title=="Keep dirty title")
        worker.discardTaskEdits();worker.editTools(epoch:worker.epoch) {$0.behavior="Keep Toolbox edits"};worker.reviewResult(attempt.id);await worker.wait();precondition(worker.resultReview==nil && worker.hasToolEdits);worker.discardToolEdits()
        worker.reviewResult(attempt.id);await worker.wait();guard let cancelled=worker.resultReview else {fatalError(worker.error)}
        precondition(worker.hasEdits && !worker.approvedWork)
        settings.requestQuit();precondition(!settings.terminating && settings.error.contains("Save or discard"))
        await settings.switchProject(original.id);precondition(settings.currentProject==project)
        worker.dismissResultReview(cancelled.id);let empty=try await store.workResults();precondition(empty.isEmpty && !worker.hasEdits)
        worker.reviewResult(attempt.id);worker.cancel();await worker.wait();precondition(worker.resultReview==nil)
        worker.reviewResult(attempt.id);await worker.wait();guard let review=worker.resultReview else {fatalError(worker.error)}
        // Sidebar navigation revokes model approvals but retains this local
        // review. Exact task, context epoch and saved evidence still govern it.
        worker.invalidate();precondition(worker.resultReview?.id==review.id)
        let value=try WorkResultAssessment(snapshot:review.snapshot,verdict:.needsChanges,performed:"Read candidate; runtime not run",reason:"Needs a runtime check",unresolved:"Not played",nextStep:"Inspect gallery in its project")
        let path=root.appendingPathComponent("local-data/project-contexts/"+project.id.uuidString+"/roundtable/sessions.sqlite").path
        try DecisionWorkControllerChecks.execute(path,"CREATE TRIGGER reject_result_review BEFORE INSERT ON work_records WHEN NEW.kind='result-review' BEGIN SELECT RAISE(ABORT,'fixture'); END")
        worker.recordResult(value,review:review);await worker.wait();precondition(worker.unsaved && worker.hasAcceptedResultReview && !worker.busy && !worker.approvedWork)
        worker.cancel();precondition(worker.hasAcceptedResultReview && worker.resultReview?.id==review.id)
        let canQuit=await settings.stopLiveBeforeQuit();precondition(!canQuit && worker.unsaved)
        await settings.switchProject(original.id);precondition(settings.currentProject==project)
        try DecisionWorkControllerChecks.execute(path,"DROP TRIGGER reject_result_review")
        worker.saveResult();await worker.wait();precondition(!worker.unsaved && !worker.hasAcceptedResultReview && worker.resultReview==nil,worker.error)
        let saved=try await store.workResults();precondition(saved.count==1 && saved[0].id==value.id && worker.resultIsCurrent(saved[0]))
        let uncertain=MultiFileLibrary(root:root,project:project,resultStore:ResultLostAcknowledgement(store));await uncertain.load();uncertain.openTask(work.id);uncertain.reviewResult(attempt.id);await uncertain.wait()
        guard let second=uncertain.resultReview else {fatalError(uncertain.error)}
        let accepted=try WorkResultAssessment(snapshot:second.snapshot,verdict:.accepted,performed:"Owner reviewed exact source only",reason:"Owner chose acceptance",unresolved:"Runtime not run",nextStep:"")
        uncertain.recordResult(accepted,review:second);await uncertain.wait();precondition(uncertain.unsaved)
        work.acceptance="Later owner criteria";_ = try await store.saveProjectWork(work)
        uncertain.saveResult();await uncertain.wait();precondition(!uncertain.unsaved && uncertain.resultReview==nil,uncertain.error)
        let rows=try await store.workResults();precondition(rows.count==2 && rows.first?.id==accepted.id && !uncertain.resultIsCurrent(rows[0]))
        let reopened=MultiFileLibrary(root:root,project:project);await reopened.load();reopened.openTask(work.id)
        precondition(reopened.results==rows && reopened.pending==nil && reopened.resultReview==nil && reopened.selections.isEmpty && !reopened.unsaved)
        precondition(!FileManager.default.fileExists(atPath:project.folder))
        let checks=try await store.workChecks(),mutations=try await store.workMutations();precondition(checks.isEmpty && mutations.isEmpty)
        await settings.switchProject(original.id);precondition(settings.currentProject==original,settings.error)
        print("PASS: actual result-review controller preserves dirty drafts, cancels without history, blocks Quit/project switch, retains accepted feedback through Stop/rejected save, retries exact ID, reconciles lost acknowledgement after criteria change, and reopens historical reviews with no files or authority. No model, compiler or project-folder access.")
    }
}
