import Foundation

public struct WorkRunReview: Identifiable,Sendable {
    public let id=UUID()
    public let attempt:WorkAttempt
    public let prompt:String
    public let executable:String
    let selections:[WorkSelection]
}
public struct WorkStageReview: Identifiable,Sendable {
    public let id=UUID()
    public let attempt:WorkAttempt
    public let comparison:String
    let selections:[WorkSelection]
}
public struct WorkCheckReview: Identifiable,Sendable {
    public let id=UUID()
    public let attempt:WorkAttempt
    public let check:WorkCheck
    let capabilities:WorkCapabilities
}
public protocol WorkGenerating: Sendable {
    func generate(_ review:WorkRunReview,deadline:ExecutionDeadline) async throws -> TeamTurnReply
}
public struct WorkModelClient: WorkGenerating {
    let root:URL
    public init(root:URL) {self.root=root}
    public func generate(_ review:WorkRunReview,deadline:ExecutionDeadline) async throws -> TeamTurnReply {
        try await TeamTurnClient(root:root).singleTurn(id:review.attempt.id,sessionID:review.attempt.task.id,model:review.attempt.model,prompt:review.prompt,
            claude:review.attempt.model.provider == .claude ? review.executable:"",codex:review.attempt.model.provider == .codex ? review.executable:"",timeout:60,deadline:deadline)
    }
}
public actor MultiFileService {
    private let root:URL
    private let project:WorkspaceProject
    private let store:RoundtableStore
    private let generator:any WorkGenerating
    private let checker:any WorkChecking
    private var generation:WorkRunReview?
    private var staging:WorkStageReview?
    private var checking:WorkCheckReview?
    private var active=false
    private var unsavedAttempt:WorkAttempt?
    private var unsavedCheck:WorkCheck?
    public init(root:URL,project:WorkspaceProject,generator:(any WorkGenerating)?=nil,checker:any WorkChecking=WorkBuildRunner()) {
        self.root=root;self.project=project;store=RoundtableStore(root:root,projectID:project.id);self.generator=generator ?? WorkModelClient(root:root);self.checker=checker
    }
    public func hasUnsavedResults()->Bool {unsavedAttempt != nil || unsavedCheck != nil}
    public func revoke(_ id:UUID) {if generation?.id==id {generation=nil};if staging?.id==id {staging=nil};if checking?.id==id {checking=nil}}
    private func clear() {generation=nil;staging=nil;checking=nil}
    private func available() throws {guard !active,unsavedAttempt==nil,unsavedCheck==nil else {throw SessionStoreError.invalid("Finish or save the current task result first.")}}
    private func currentTask(_ origin:ProjectSourceWork) async throws {
        guard let task=try await store.projectWork(origin.id),try ProjectSourceWork(task)==origin else {throw SessionStoreError.invalid("Saved task criteria or revision changed. Review a new attempt; earlier evidence stays historical.")}
    }
    private func currentSkills(_ attempt:WorkAttempt) async throws {
        let caps=try await store.workCapabilities()
        guard caps.revision==attempt.capabilitiesRevision,caps.behavior==attempt.behavior,attempt.skills.allSatisfy({caps.skills.contains($0)}) else {throw SessionStoreError.invalid("Project skills or behavior changed. Review the complete request again.")}
    }
    private func recheck(_ selections:[WorkSelection],files:[WorkFile]) throws {
        guard selections.map(\.file)==files,selections.allSatisfy({$0.belongs(to:project)}) else {throw SessionStoreError.invalid("Select the exact original file slots again, in their reviewed order.")}
        for selection in selections {try selection.recheck()}
    }
    private func persist(_ attempt:WorkAttempt) async throws -> WorkAttempt {
        do {let saved=try await store.saveWorkAttempt(attempt);unsavedAttempt=nil;return saved}
        catch {unsavedAttempt=attempt;throw SessionStoreError.invalid("Task result is unsaved in memory. Save result before quitting; saving will not repeat the model or file action.")}
    }
    private func persist(_ check:WorkCheck) async throws -> WorkCheck {
        do {let saved=try await store.saveWorkCheck(check);unsavedCheck=nil;return saved}
        catch {unsavedCheck=check;throw SessionStoreError.invalid("Build/check result is unsaved in memory. Save result before quitting; saving never reruns the check.")}
    }
    public func retryPersistence() async throws {
        guard !active else {return};active=true;defer {active=false}
        if let value=unsavedAttempt {_ = try await persist(value)}
        if let value=unsavedCheck {_ = try await persist(value)}
    }
    public func history() async throws -> (attempts:[WorkAttempt],checks:[WorkCheck]) {
        guard !active else {return (try await store.workAttempts(),try await store.workChecks())}
        active=true;defer {active=false}
        var attempts=try await store.workAttempts(),checks=try await store.workChecks()
        // Never replace a retained terminal result with recovery of its earlier checkpoint.
        if unsavedAttempt != nil || unsavedCheck != nil {
            if let value=unsavedAttempt {attempts.removeAll {$0.id==value.id};attempts.insert(value,at:0)}
            if let value=unsavedCheck {checks.removeAll {$0.id==value.id};checks.insert(value,at:0)}
            return (attempts,checks)
        }
        for index in attempts.indices where ["generating","staging"].contains(attempts[index].state) {
            var value=attempts[index];value.state="interrupted";value.message="Interrupted task does not resume automatically. Partial files are retained.";value.updatedAt=Date();attempts[index]=try await persist(value)
        }
        for index in checks.indices where checks[index].state=="checking" {
            var value=checks[index];value.state="interrupted";value.message="Interrupted build/check does not resume automatically. Partial evidence is retained.";value.updatedAt=Date();checks[index]=try await persist(value)
        }
        if let value=unsavedAttempt {attempts.removeAll {$0.id==value.id};attempts.insert(value,at:0)}
        if let value=unsavedCheck {checks.removeAll {$0.id==value.id};checks.insert(value,at:0)}
        return (attempts,checks)
    }
    public func prepare(task:ProjectWork,selections:[WorkSelection],skillIDs:[String],model:TeamModel,executable:String) async throws -> WorkRunReview {
        try available();clear();active=true;defer {active=false}
        guard executable.hasPrefix("/"),!executable.contains("\0"),FileManager.default.isExecutableFile(atPath:executable),skillIDs.count<=2,Set(skillIDs).count==skillIDs.count else {throw SessionStoreError.invalid("Choose an existing subscription CLI and at most two skills.")}
        let origin=try ProjectSourceWork(task);try await currentTask(origin)
        let caps=try await store.workCapabilities();guard caps.revision>0 else {throw SessionStoreError.invalid("Save project capabilities in Toolbox first.")}
        let skills=try skillIDs.map {id in guard let skill=caps.skills.first(where:{$0.id==id}) else {throw SessionStoreError.invalid("A selected skill is unavailable.")};return skill}
        let job=try WorkAttempt(projectID:project.id,task:origin,files:selections.map(\.file),skills:skills,behavior:caps.behavior,capabilitiesRevision:caps.revision,model:model)
        try recheck(selections,files:job.files);try Task.checkCancellation()
        let review=WorkRunReview(attempt:job,prompt:try MultiFileContract.prompt(job),executable:executable,selections:selections);generation=review;return review
    }
    public func generate(_ review:WorkRunReview) async throws -> WorkAttempt {
        try available();guard let exact=generation,exact.id==review.id else {throw SessionStoreError.invalid("Request approval is unavailable or consumed.")};clear();active=true;defer {active=false}
        try await currentTask(exact.attempt.task);try await currentSkills(exact.attempt);try recheck(exact.selections,files:exact.attempt.files);try Task.checkCancellation()
        var attempt=try await store.saveWorkAttempt(exact.attempt)
        do {
            let deadline=try ExecutionDeadline(seconds:60),wake=ContinuousClock.now + .seconds(60)
            let reply=try await withThrowingTaskGroup(of:TeamTurnReply.self) {group in
                group.addTask {try await self.generator.generate(exact,deadline:deadline)}
                group.addTask {try await Task.sleep(until:wake,clock:.continuous);throw SessionStoreError.invalid("Task model deadline reached.")}
                defer {group.cancelAll()};return try await group.next()!
            }
            try Task.checkCancellation()
            guard reply.text.utf8.count<=4000,(reply.reportedModel?.utf8.count ?? 0)<=256,reply.tokens.map({(0...4_000_000_000).contains($0)}) ?? true else {throw SessionStoreError.invalid("Task reply exceeded its bound.")}
            attempt.response=reply.text;attempt.tokens=reply.tokens;attempt.reportedModel=reply.reportedModel
            guard !reply.limited,!reply.deadlineExceeded,let tokens=reply.tokens,(0...200000).contains(tokens) else {throw SessionStoreError.invalid("Late/capped output or unknown/excess usage. No candidate admitted.")}
            _ = try deadline.remaining();try recheck(exact.selections,files:attempt.files);try await currentTask(attempt.task)
            _ = try MultiFileProposal.decode(reply.text,files:attempt.files);attempt.state="proposed";attempt.message="Compare the whole change. Saving an isolated candidate needs separate approval."
        } catch {attempt.state=Task.isCancelled ? "cancelled":"failed";attempt.message=String(error.localizedDescription.prefix(768))}
        attempt.updatedAt=Date();return try await persist(attempt)
    }
    public func prepareStage(_ id:UUID,selections:[WorkSelection]) async throws -> WorkStageReview {
        try available();clear();active=true;defer {active=false}
        guard let attempt=try await store.workAttempts().first(where:{$0.id==id}),attempt.state=="proposed" else {throw SessionStoreError.invalid("Select a proposed task change.")}
        try await currentTask(attempt.task);try recheck(selections,files:attempt.files);try Task.checkCancellation()
        let review=WorkStageReview(attempt:attempt,comparison:try attempt.diff(),selections:selections);staging=review;return review
    }
    public func stage(_ review:WorkStageReview) async throws -> WorkAttempt {
        try available();guard let exact=staging,exact.id==review.id else {throw SessionStoreError.invalid("Candidate approval is unavailable or consumed.")};clear();active=true;defer {active=false}
        guard try await store.workAttempts().contains(exact.attempt) else {throw SessionStoreError.invalid("Proposal changed. Review again.")}
        try await currentTask(exact.attempt.task);try recheck(exact.selections,files:exact.attempt.files);try Task.checkCancellation()
        var attempt=exact.attempt;attempt.state="staging";attempt=try await store.saveWorkAttempt(attempt)
        do {
            attempt.manifestHash=try WorkBundleFiles.stage(root:root,attempt:attempt)
            try recheck(exact.selections,files:attempt.files);try Task.checkCancellation();attempt.state="staged"
            attempt.message="Isolated candidate saved and verified. Original project files are unchanged. Choose a separately approved local check."
        } catch {attempt.manifestHash=nil;attempt.state=Task.isCancelled ? "cancelled":"failed";attempt.message=String(error.localizedDescription.prefix(768))}
        attempt.updatedAt=Date();return try await persist(attempt)
    }
    public func prepareCheck(_ id:UUID,plugin:WorkPlugin) async throws -> WorkCheckReview {
        try available();clear();active=true;defer {active=false}
        guard let attempt=try await store.workAttempts().first(where:{$0.id==id}) else {throw SessionStoreError.invalid("Saved task candidate unavailable.")}
        try await currentTask(attempt.task);let caps=try await store.workCapabilities()
        guard caps.plugins.contains(plugin) else {throw SessionStoreError.invalid("Enable this local plugin in Toolbox before reviewing a check.")}
        try WorkBundleFiles.verify(root:root,attempt:attempt);try Task.checkCancellation()
        let check=try WorkCheck(attempt:attempt,plugin:plugin,sources:WorkBuildContract.hashes(root:root))
        let review=WorkCheckReview(attempt:attempt,check:check,capabilities:caps);checking=review;return review
    }
    public func check(_ review:WorkCheckReview) async throws -> WorkCheck {
        try available();guard let exact=checking,exact.id==review.id else {throw SessionStoreError.invalid("Build/check approval is unavailable or consumed.")};clear();active=true;defer {active=false}
        guard try await store.workAttempts().contains(exact.attempt),try await store.workCapabilities()==exact.capabilities,try WorkBuildContract.hashes(root:root)==exact.check.sources else {throw SessionStoreError.invalid("Task, plugin configuration or helper changed. Review again.")}
        try await currentTask(exact.attempt.task);try WorkBundleFiles.verify(root:root,attempt:exact.attempt);try Task.checkCancellation()
        var check=try await store.saveWorkCheck(exact.check)
        do {
            let deadline=try ExecutionDeadline(seconds:120)
            check.receiptHash=try await checker.check(root:root,attempt:exact.attempt,record:check,deadline:deadline)
            try Task.checkCancellation();_ = try deadline.remaining()
            guard try WorkBuildContract.hashes(root:root)==check.sources else {throw SessionStoreError.invalid("Check helper changed before completion.")}
            check.state=[WorkPlugin.swiftLibrary,.cppLibrary].contains(check.plugin) ? "built":"reviewed"
            try WorkCheckFiles.verify(root:root,attempt:exact.attempt,record:check)
            check.message=check.state=="built" ? "Exact selected multi-file library compiled. Not launched/applied. Owner acceptance and runtime checks remain." : "Selected-source review recorded. Inspect findings; this is not runtime verification or owner acceptance."
        } catch {check.state=Task.isCancelled ? "cancelled":"failed";check.receiptHash=nil;check.message=String(error.localizedDescription.prefix(768))}
        check.updatedAt=Date();return try await persist(check)
    }
    public func verify(_ checkID:UUID) async throws -> String {
        try available();active=true;defer {active=false}
        guard let check=try await store.workChecks().first(where:{$0.id==checkID}),let attempt=try await store.workAttempts().first(where:{$0.id==check.attemptID}) else {throw SessionStoreError.invalid("Task check unavailable in this project.")}
        try WorkCheckFiles.verify(root:root,attempt:attempt,record:check)
        let current=(try? await store.projectWork(attempt.task.id)).flatMap {$0}.flatMap {try? ProjectSourceWork($0)}
        return current==attempt.task ? "Exact task, candidate and check bytes match. Owner acceptance remains separate." : "Historical evidence bytes match; task criteria/revision have changed. This is not current acceptance."
    }
}
