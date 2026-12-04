import Foundation
import Darwin

/// Fixed native file operations, no commands/model/plugin dispatch.
struct WorkMutationDriver: Sendable {
    var hook:@Sendable(String)throws->Void={_ in}
    func prepare(_ review:WorkMutationReview,record:WorkMutation,lease:WorkMutationLease) throws -> String {
        try WorkMutationFiles.prepare(review.access,record:record,attempt:review.attempt,application:review.application,lease:lease,hook:hook)
    }
    func execute(_ review:WorkMutationReview,record:WorkMutation,lease:WorkMutationLease)->WorkMutationOutcome {WorkMutationFiles.execute(review.access,record:record,lease:lease,hook:hook)}
}
public actor WorkMutationService {
    private let root:URL,project:WorkspaceProject,store:RoundtableStore
    private let driver:WorkMutationDriver
    private var pending:WorkMutationReview?
    private var active=false
    private var unsaved:WorkMutation?
    public init(root:URL,project:WorkspaceProject) {self.root=root;self.project=project;store=RoundtableStore(root:root,projectID:project.id);driver=WorkMutationDriver()}
    init(root:URL,project:WorkspaceProject,driver:WorkMutationDriver) {self.root=root;self.project=project;store=RoundtableStore(root:root,projectID:project.id);self.driver=driver}
    public func revoke(_ id:UUID) {if pending?.id==id {pending=nil}}
    public func hasUnsavedResults()->Bool {unsaved != nil}
    private func available() throws {guard !active,unsaved==nil else {throw SessionStoreError.invalid("Finish or save the current project-change result first.")}}
    public func history() async throws -> [WorkMutation] {
        var values=try await store.workMutations()
        if let unsaved {values.removeAll {$0.id==unsaved.id};values.insert(unsaved,at:0)}
        // No project-folder read or automatic recovery/write on reopen. A saved
        // unfinished row may belong to another process; only explicit inspection
        // with fresh folder access can establish its current file effects.
        return values
    }
    private func persist(_ value:WorkMutation) async throws -> WorkMutation {
        do {let saved=try await store.saveWorkMutation(value);unsaved=nil;return saved}
        catch {unsaved=value;throw SessionStoreError.invalid("Project change evidence is unsaved. Save retained result before quitting; this retries persistence only, never file changes. "+error.localizedDescription)}
    }
    private func checkpoint(_ value:WorkMutation) async throws -> WorkMutation {
        do {let saved=try await store.saveWorkMutation(value);unsaved=nil;return saved}
        catch {
            var stopped=value;stopped.state="failed";stopped.receiptHash=nil;stopped.completed=[];stopped.updatedAt=Date()
            stopped.message="Dispatch checkpoint failed; no project file mutation was started. Backups, if prepared, are retained. Save result retries evidence only. "+String(error.localizedDescription.prefix(900))
            unsaved=stopped
            throw SessionStoreError.invalid("Project-change checkpoint failed. Save the retained non-dispatch outcome before quitting; no file action will replay.")
        }
    }
    public func retryPersistence() async throws {try availableForRetry();active=true;defer {active=false};if let unsaved {_ = try await persist(unsaved)}}
    private func availableForRetry() throws {guard !active else {throw SessionStoreError.invalid("Wait for the file operation to finish.")}}
    private func attempt(_ id:UUID) async throws -> WorkAttempt {
        guard let result=try await store.workAttempts().first(where:{$0.id==id}),result.state=="staged" else {throw SessionStoreError.invalid("Choose a saved staged multi-file candidate in this project.")};return result
    }
    private func current(_ attempt:WorkAttempt) async throws {
        guard let task=try await store.projectWork(attempt.task.id),try ProjectSourceWork(task)==attempt.task else {throw SessionStoreError.invalid("Task criteria changed; create a current candidate before applying. Rollback remains separate.")}
    }
    public func prepareApply(_ id:UUID,access:WorkProjectAccess) async throws -> WorkMutationReview {
        try available();pending=nil;active=true;defer {active=false}
        guard try access.belongs(to:project) else {throw SessionStoreError.invalid("Folder access belongs to another project or folder.")}
        let value=try await attempt(id);try await current(value);try WorkBundleFiles.verify(root:root,attempt:value)
        let candidates=try MultiFileProposal.decode(value.response,files:value.files).candidates
        let fd=try access.open();defer {close(fd)}
        var slots:[WorkMutationTarget]=[]
        for file in value.files {
            let parent=try WorkMutationFiles.parent(fd,path:file.path,device:access.identity.device);defer {close(parent)}
            let before=try WorkMutationFiles.inspect(parent,(file.path as NSString).lastPathComponent)?.1
            guard file.isNew ? before==nil:before?.hash==file.hash else {throw SessionStoreError.invalid("Original changed or new destination already exists: "+file.path)}
            slots.append(WorkMutationTarget(id:file.id,path:file.path,baseHash:file.hash,candidateHash:UIWorkerContract.hash(Data(candidates[file.id]!.utf8)),parent:try WorkMutationFiles.directoryIdentity(parent),before:before,operation:file.isNew ? "create":candidates[file.id] != file.base ? "replace":"none"))
        }
        guard slots.contains(where:{$0.operation != "none"}) else {throw SessionStoreError.invalid("The saved candidate has no changed files.")}
        let plan=WorkMutationPlan(version:1,id:UUID(),projectID:project.id,attemptID:value.id,attemptRevision:value.revision,taskID:value.task.id,taskRevision:value.task.revision,scopeVersion:value.task.scopeVersion,manifestHash:value.manifestHash!,direction:"apply",applyID:nil,root:access.identity,targets:slots,related:[])
        let record=WorkMutation(plan:plan);try record.validate();try WorkMutationFiles.capacity(access.url);try WorkMutationFiles.capacity(root);try Task.checkCancellation()
        let checks=try await store.workChecks().filter {$0.attemptID==id}
        let review=WorkMutationReview(attempt:value,record:record,comparison:try value.diff(),checks:checks,access:access,application:nil,related:[]);pending=review;return review
    }
    public func prepareRollback(_ id:UUID,access:WorkProjectAccess) async throws -> WorkMutationReview {
        try available();pending=nil;active=true;defer {active=false}
        let rows=try await store.workMutations()
        guard try access.belongs(to:project),let app=rows.first(where:{$0.id==id}),app.plan.direction=="apply",app.preparedHash != nil,access.identity==app.plan.root else {throw SessionStoreError.invalid("Choose the same project folder and a sealed application to inspect rollback/recovery.")}
        let value=try await attempt(app.plan.attemptID)
        let related=rows.filter {$0.plan.applyID==app.id && $0.preparedHash != nil}.sorted {$0.id.uuidString<$1.id.uuidString}
        let slots=try WorkMutationFiles.rollbackTargets(access,application:app,related:related)
        let old=app.plan
        let plan=WorkMutationPlan(version:1,id:UUID(),projectID:project.id,attemptID:old.attemptID,attemptRevision:old.attemptRevision,taskID:old.taskID,taskRevision:old.taskRevision,scopeVersion:old.scopeVersion,manifestHash:old.manifestHash,direction:"rollback",applyID:app.id,root:old.root,targets:slots,related:related.map {WorkJournalReference(id:$0.id,hash:$0.preparedHash!)})
        let record=WorkMutation(plan:plan);try record.validate();try WorkMutationFiles.capacity(access.url);try WorkMutationFiles.capacity(root);try Task.checkCancellation()
        let review=WorkMutationReview(attempt:value,record:record,comparison:try value.diff(),checks:[],access:access,application:app,related:related);pending=review;return review
    }
    public func perform(_ supplied:WorkMutationReview) async throws -> WorkMutation {
        try available();guard let review=pending,review.id==supplied.id else {throw SessionStoreError.invalid("Apply/rollback approval is unavailable, revoked or consumed.")};pending=nil;active=true;defer {active=false}
        guard try review.access.belongs(to:project) else {throw SessionStoreError.invalid("The selected project folder changed. Choose and review it again.")}
        guard try await attempt(review.attempt.id)==review.attempt else {throw SessionStoreError.invalid("Candidate history changed; review again.")}
        if review.record.plan.direction=="apply" {try await current(review.attempt);try WorkBundleFiles.verify(root:root,attempt:review.attempt)}
        else {
            let records=try await store.workMutations()
            guard let application=review.application,records.contains(application),review.related.allSatisfy({records.contains($0)}),try WorkMutationFiles.rollbackTargets(review.access,application:application,related:review.related)==review.record.plan.targets else {throw SessionStoreError.invalid("Rollback/recovery observations changed. Inspect again.")}
        }
        try WorkMutationFiles.validateTargets(review.access,review.record.plan);try Task.checkCancellation()
        var record:WorkMutation
        do {record=try await store.saveWorkMutation(review.record)}
        catch {throw SessionStoreError.invalid("Application was not started; no project files were published. An unstarted record may exist after an uncertain commit; refresh history. "+error.localizedDescription)}
        var lease:WorkMutationLease
        do {try WorkMutationFiles.capacity(root);try WorkMutationFiles.capacity(review.access.url);lease=try WorkMutationFiles.begin(review.access,plan:record.plan)
            record.preparedHash=try driver.prepare(review,record:record,lease:lease)
        } catch {record.state=Task.isCancelled ? "cancelled":"failed";record.message=String(error.localizedDescription.prefix(1536));record.updatedAt=Date();return try await persist(record)}
        defer {withExtendedLifetime(lease) {}}
        record.state="mutating";record.updatedAt=Date()
        // If this checkpoint fails, retain it and dispatch no file effects. A
        // persistence-only retry never continues execution.
        record=try await checkpoint(record)
        let outcome=driver.execute(review,record:record,lease:lease)
        record.completed=outcome.completed;record.receiptHash=outcome.receiptHash;record.updatedAt=Date()
        if let error=outcome.error {record.state=outcome.cancelled ? "cancelled":"failed";record.message=String(error.prefix(1536))}
        else {record.state=record.plan.direction=="apply" ? "applied":"rolledBack";record.message=record.state=="applied" ? "Selected changes applied and verified. Backups retained. No generated code ran; runtime and owner acceptance remain separate.":"Recorded original bytes restored; created files moved into retained rollback storage. Backups remain. No code ran."}
        return try await persist(record)
    }
    public func verify(_ id:UUID,access:WorkProjectAccess) async throws -> String {
        try available();active=true;defer {active=false}
        guard try access.belongs(to:project),let record=try await store.workMutations().first(where:{$0.id==id}),["applied","rolledBack"].contains(record.state) else {throw SessionStoreError.invalid("Choose completed application or rollback evidence for this project folder.")}
        try WorkMutationFiles.verify(access,record:record)
        return "Current file bytes, identities and supported metadata match this exact "+record.plan.direction+" result. Backups verify. Runtime and owner acceptance remain separate."
    }
}
