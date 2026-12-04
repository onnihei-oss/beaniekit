import Foundation
import CSQLite
import BeanieKitCore

private actor DecisionCommitGate {
    private var entered=false
    private var continuation:CheckedContinuation<Void,Never>?
    func pause() async {entered=true;await withCheckedContinuation {continuation=$0}}
    func waitForEntry() async throws {for _ in 0..<500 {if entered {return};try await Task.sleep(for:.milliseconds(10))};throw POSIXError(.ETIMEDOUT)}
    func release() {continuation?.resume();continuation=nil}
}
private actor DecisionFixtureStore:DecisionWorkSaving {
    enum Mode:Equatable {case uncertain,paused,corruptHistory}
    let store:RoundtableStore,mode:Mode,gate:DecisionCommitGate?
    private var calls=0
    init(store:RoundtableStore,mode:Mode,gate:DecisionCommitGate?=nil) {self.store=store;self.mode=mode;self.gate=gate}
    func createDecisionWork(_ intent:DecisionWorkIntent) async throws -> ProjectWork {
        calls+=1;let result=try await store.createDecisionWork(intent)
        if mode == .uncertain,calls==1 {throw POSIXError(.EIO)}
        if mode == .paused {await gate?.pause()}
        if mode == .corruptHistory {
            let workspace=await store.root
            let path=workspace.appendingPathComponent("local-data/project-contexts/"+intent.projectID.uuidString+"/roundtable/sessions.sqlite").path
            try DecisionWorkControllerChecks.execute(path,"INSERT INTO work_records VALUES ('attempt','corrupt-test-row',1,x'01')")
        }
        return result
    }
}
@MainActor enum DecisionWorkControllerChecks {
    nonisolated static func execute(_ path:String,_ statement:String) throws {
        var db:OpaquePointer?;guard sqlite3_open(path,&db)==SQLITE_OK else {throw POSIXError(.EIO)};defer {sqlite3_close(db)}
        guard sqlite3_exec(db,statement,nil,nil,nil)==SQLITE_OK else {throw POSIXError(.EIO)}
    }
    static func run(root:URL,settings:WorkspaceSettings) async throws {
        guard let original=settings.currentProject else {fatalError("Current fixture project required")}
        let folder=root.appendingPathComponent("gallery-work-project");try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
        let file=folder.appendingPathComponent("Gallery.swift");try Data("func gallery() -> Int {1}\n".utf8).write(to:file)
        let project=try WorkspaceProject(name:"External gallery project",goal:"Improve the gallery",folder:folder.path)
        await settings.switchProject(project.id,adding:project)
        guard let worker=settings.multiFileWorker() else {fatalError(settings.error)}
        let source=settings.roundtableLibrary(),store=RoundtableStore(root:root,projectID:project.id)
        worker.editAcceptance("Inspect selected source",epoch:worker.epoch);worker.saveTask();await worker.wait()
        worker.saveCapabilities(WorkCapabilities(projectID:project.id));await worker.wait()
        try worker.select([WorkSelection(project:project,url:file,id:"f1")],epoch:worker.epoch)
        worker.reviewRun(model:TeamModel(provider:.codex,model:"gpt-offline-source",source:"No dispatch"),executable:"/usr/bin/false",skillIDs:[]);await worker.wait()
        guard let previous=worker.pending,let oldTask=worker.selectedTask else {fatalError(worker.error)}
        let oldFiles=worker.selections.map(\.file)
        source.editTitle("Gallery plan");source.editInputs(prompt:"How should the external gallery project coordinate its helpers?",mode:"quick",objective:"plan");source.editNotes("PRIVATE_SESSION_NOTE")
        let decision=try RoundtableDecision(session:source.draft,choice:"Coordinate gallery helpers",rationale:"ORIGIN_ONLY_REASON",dissent:"ORIGIN_ONLY_DISSENT",nextSteps:"Check the selected helper snapshot")
        let confirmed=await source.confirmDecision(decision,for:source.draft);precondition(confirmed,source.error)
        let clean=source.draft
        source.editNotes("Keep this unsaved note")
        worker.reviewDecisionTask(decision.id,source:source);await worker.wait()
        precondition(worker.decisionReview==nil && worker.pending?.id==previous.id && worker.selections.map(\.file)==oldFiles && source.draft.notes=="Keep this unsaved note")
        source.editNotes(clean.notes)
        worker.reviewDecisionTask(decision.id,source:source);await worker.wait()
        guard let cancelled=worker.decisionReview else {fatalError(worker.error)}
        precondition(worker.hasEdits && worker.selectedTask==oldTask && worker.pending?.id==previous.id && worker.selections.map(\.file)==oldFiles)
        settings.requestQuit();precondition(!settings.terminating && settings.error.contains("Save or discard"))
        await settings.switchProject(original.id);precondition(settings.currentProject==project)
        worker.dismissDecisionReview();precondition(worker.decisionReview==nil && worker.pending?.id==previous.id && worker.selections.map(\.file)==oldFiles)
        let cancelledRows=try await store.projectWorks(project.profile.id);precondition(cancelledRows.count==1)
        worker.createDecisionTask(cancelled.intent.editing(title:"Stale",outcome:"Do",acceptance:"Inspect"),review:cancelled)
        precondition(!worker.hasAcceptedDecisionTask)
        worker.reviewDecisionTask(decision.id,source:source);await worker.wait()
        guard let stale=worker.decisionReview else {fatalError(worker.error)}
        source.editTitle("Keep later source edits")
        worker.createDecisionTask(stale.intent.editing(title:"Gallery task",outcome:"Coordinate helpers",acceptance:"Inspect"),review:stale)
        precondition(!worker.hasAcceptedDecisionTask && source.draft.title=="Keep later source edits" && worker.selectedTask==oldTask)
        source.editTitle(clean.title);worker.dismissDecisionReview()
        worker.editTitle("Keep dirty Work criteria",epoch:worker.epoch)
        worker.reviewDecisionTask(decision.id,source:source);await worker.wait()
        precondition(worker.decisionReview==nil && worker.title=="Keep dirty Work criteria")
        worker.discardTaskEdits()
        worker.editTools(epoch:worker.epoch) {$0.behavior="Keep dirty Toolbox instructions"}
        worker.reviewDecisionTask(decision.id,source:source);await worker.wait()
        precondition(worker.decisionReview==nil && worker.toolDraft.behavior=="Keep dirty Toolbox instructions")
        worker.discardToolEdits()
        let wrongSource=RoundtableLibrary(root:root,project:original)
        worker.reviewDecisionTask(decision.id,source:wrongSource);await worker.wait();precondition(worker.decisionReview==nil)
        worker.reviewDecisionTask(decision.id,source:source);await worker.wait()
        guard let oldDestination=worker.decisionReview else {fatalError(worker.error)}
        worker.editTitle("Later target edit",epoch:worker.epoch)
        worker.createDecisionTask(oldDestination.intent.editing(title:"Must refuse",outcome:"G",acceptance:"C"),review:oldDestination)
        precondition(!worker.hasAcceptedDecisionTask && worker.title=="Later target edit")
        worker.discardTaskEdits();worker.dismissDecisionReview()
        // Accepted rejection remains owned through Stop, Quit coordination and
        // project switch. Retry uses the identical task ID, with no model call.
        let path=root.appendingPathComponent("local-data/project-contexts/"+project.id.uuidString+"/roundtable/sessions.sqlite").path
        try execute(path,"CREATE TRIGGER reject_new_decision_task BEFORE INSERT ON project_work BEGIN SELECT RAISE(ABORT,'decision task fixture rejection'); END")
        worker.reviewDecisionTask(decision.id,source:source);await worker.wait()
        guard let failing=worker.decisionReview else {fatalError(worker.error)}
        let accepted=failing.intent.editing(title:"Gallery task",outcome:"Coordinate helpers",acceptance:"Compile selected snapshot; browser behavior unchecked")
        worker.createDecisionTask(accepted,review:failing);worker.cancel()
        let quit=await settings.stopLiveBeforeQuit();precondition(!quit && worker.unsaved && worker.hasAcceptedDecisionTask,worker.error)
        await settings.switchProject(original.id);precondition(settings.currentProject==project)
        precondition(worker.selectedTask==oldTask && worker.selections.map(\.file)==oldFiles)
        try execute(path,"DROP TRIGGER reject_new_decision_task")
        worker.saveResult();await worker.wait()
        let acceptedSaved=try await store.projectWork(accepted.task.id)
        precondition(acceptedSaved?.source==accepted.task.source && !worker.unsaved && !worker.hasAcceptedDecisionTask)
        precondition(worker.decisionTaskNavigation==nil && worker.notice.contains("navigation stopped"))
        let afterRetry=try await store.projectWorks(project.profile.id);precondition(afterRetry.count==2)
        // A fresh success directly adopts the exact returned record, clears the
        // old capabilities and does not depend on a broad history refresh.
        let healthy=MultiFileLibrary(root:root,project:project);await healthy.load()
        healthy.reviewDecisionTask(decision.id,source:source);await healthy.wait()
        guard let review=healthy.decisionReview else {fatalError(healthy.error)}
        let fresh=review.intent.editing(title:"Fresh gallery task",outcome:"Keep source explicit",acceptance:"Review exact helper bytes")
        healthy.createDecisionTask(fresh,review:review);await healthy.wait()
        precondition(healthy.selectedTask?.id==fresh.task.id && healthy.selectedTask?.source==fresh.task.source && healthy.selections.isEmpty && healthy.pending==nil)
        guard let event=healthy.decisionTaskNavigation else {fatalError(healthy.notice)}
        precondition(healthy.canNavigateDecisionTask(event));healthy.cancel();precondition(!healthy.canNavigateDecisionTask(event))
        // Simulate lost acknowledgement AFTER a real commit. Reconcile before
        // source freshness, even after the original session is saved again.
        let uncertainStore=DecisionFixtureStore(store:store,mode:.uncertain),uncertain=MultiFileLibrary(root:root,project:project,decisionStore:uncertainStore)
        uncertain.reviewDecisionTask(decision.id,source:source);await uncertain.wait()
        guard let uncertainReview=uncertain.decisionReview else {fatalError(uncertain.error)}
        let same=uncertainReview.intent.editing(title:"Uncertain task",outcome:"Persist once",acceptance:"Inspect saved origin")
        uncertain.createDecisionTask(same,review:uncertainReview);await uncertain.wait();precondition(uncertain.unsaved && uncertain.hasAcceptedDecisionTask)
        source.editNotes("Later source edits stay private");await source.save()
        uncertain.saveResult();await uncertain.wait()
        let exact=try await store.projectWork(same.task.id)
        precondition(!uncertain.unsaved && exact?.id==same.task.id && uncertain.selectedTask==exact && uncertain.decisionTaskNavigation==nil)
        precondition(source.draft.notes=="Later source edits stay private")
        // Deterministic post-commit pause: block the history read, AFTER direct
        // adoption, then Stop. The old pre-await validity must never navigate.
        let gate=DecisionCommitGate(),pausedStore=DecisionFixtureStore(store:store,mode:.paused,gate:gate),paused=MultiFileLibrary(root:root,project:project,decisionStore:pausedStore)
        paused.reviewDecisionTask(decision.id,source:source);await paused.wait()
        guard let pauseReview=paused.decisionReview else {fatalError(paused.error)}
        let pauseIntent=pauseReview.intent.editing(title:"Post-commit task",outcome:"Save before refresh",acceptance:"No late navigation")
        paused.createDecisionTask(pauseIntent,review:pauseReview);try await gate.waitForEntry()
        var lock:OpaquePointer?;precondition(sqlite3_open(path,&lock)==SQLITE_OK);defer {sqlite3_close(lock)}
        precondition(sqlite3_exec(lock,"BEGIN EXCLUSIVE",nil,nil,nil)==SQLITE_OK)
        await gate.release()
        for _ in 0..<100 {if paused.notice.contains("Decision task saved locally") {break};try await Task.sleep(for:.milliseconds(10))}
        precondition(paused.notice.contains("Decision task saved locally") && paused.busy && paused.selectedTask?.id==pauseIntent.task.id)
        paused.cancel();precondition(sqlite3_exec(lock,"COMMIT",nil,nil,nil)==SQLITE_OK);await paused.wait()
        precondition(paused.decisionTaskNavigation==nil && paused.notice.contains("navigation stopped"),paused.notice)
        let postCommit=try await store.projectWork(pauseIntent.task.id);precondition(postCommit?.id==pauseIntent.task.id)
        // An unrelated corrupt history row cannot turn a successful save into a
        // duplicate retry, or cause opening a new draft instead of the saved ID.
        let broken=MultiFileLibrary(root:root,project:project,decisionStore:DecisionFixtureStore(store:store,mode:.corruptHistory))
        broken.reviewDecisionTask(decision.id,source:source);await broken.wait()
        guard let brokenReview=broken.decisionReview else {fatalError(broken.error)}
        let historyIntent=brokenReview.intent.editing(title:"Saved despite history",outcome:"Keep committed task",acceptance:"Open exact record")
        broken.createDecisionTask(historyIntent,review:brokenReview);await broken.wait()
        precondition(!broken.unsaved && !broken.hasAcceptedDecisionTask && broken.selectedTask?.id==historyIntent.task.id && !broken.error.isEmpty)
        try execute(path,"DELETE FROM work_records WHERE kind='attempt' AND id='corrupt-test-row'")
        let persisted=try await store.projectWork(historyIntent.task.id);precondition(broken.selectedTask==persisted)
        let tasks=try await store.projectWorks(project.profile.id);precondition(tasks.count==6)
        await settings.switchProject(original.id);precondition(settings.currentProject==original,settings.error)
        print("PASS: actual decision-task controller preserves cancelled/dirty/stale source and destination drafts, blocks Quit/switch, retains one accepted UUID through Stop and rejected/lost acknowledgements, reconciles after source changes, adopts exact committed tasks despite corrupt history, clears file/run authority, and suppresses post-commit late navigation. No model or project execution call.")
    }
}
