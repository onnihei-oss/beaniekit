import SwiftUI
import AppKit
import BeanieKitCore

enum MultiWorkApproval: Identifiable {
    case generate(WorkRunReview),stage(WorkStageReview),check(WorkCheckReview),mutation(WorkMutationReview)
    var id:UUID {switch self {case .generate(let x):x.id;case .stage(let x):x.id;case .check(let x):x.id;case .mutation(let x):x.id}}
}
struct WorkResultDraft:Identifiable {
    let id=UUID()
    let snapshot:WorkResultSnapshot
    let comparison:String
    let epoch:UUID
    let generation:Int
}
@MainActor final class MultiFileLibrary:ObservableObject {
    let root:URL,project:WorkspaceProject
    private let store:RoundtableStore
    private let service:MultiFileService
    private let mutationService:WorkMutationService
    private let decisionStore:any DecisionWorkSaving
    private let resultStore:any WorkResultSaving
    private var acceptedResultReview:WorkResultAssessment?
    @Published private(set) var resultReview:WorkResultDraft?
    @Published private(set) var results:[WorkResultAssessment]=[]
    private var acceptedDecisionTask:DecisionWorkIntent?
    @Published private(set) var decisionReview:DecisionTaskReview?
    @Published private(set) var decisionTaskNavigation:UUID?
    private var decisionNavigationContext:(epoch:UUID,generation:Int,task:UUID,review:DecisionTaskReview)?
    @Published private(set) var title="" {didSet {if oldValue != title {invalidate()}}}
    @Published private(set) var outcome="" {didSet {if oldValue != outcome {invalidate()}}}
    @Published private(set) var acceptance="" {didSet {if oldValue != acceptance {invalidate()}}}
    @Published private(set) var selectedTask:ProjectWork?
    @Published private(set) var tasks:[ProjectWork]=[]
    @Published private(set) var attempts:[WorkAttempt]=[]
    @Published private(set) var checks:[WorkCheck]=[]
    @Published private(set) var mutations:[WorkMutation]=[]
    @Published private(set) var capabilities:WorkCapabilities
    @Published private(set) var toolDraft:WorkCapabilities
    @Published private(set) var selections:[WorkSelection]=[]
    @Published private(set) var pending:MultiWorkApproval?
    @Published private(set) var busy=false
    @Published private(set) var approvedWork=false
    @Published private(set) var selecting=false
    @Published private(set) var unsaved=false
    @Published private(set) var error=""
    @Published private(set) var notice=""
    @Published private(set) var logs:[UUID:String]=[:]
    @Published private(set) var butlerResult:ButlerSignal?
    private(set) var contextActive=true
    private(set) var epoch=UUID()
    private var generation=0
    private var task:Task<Void,Never>?
    private var localSave=false
    private var unsavedTools:WorkCapabilities?
    private var picker:NSOpenPanel?
    private var selectionID:UUID?
    private let initialTitle:String,initialOutcome:String
    var workPending:Bool {busy || selecting || unsaved}
    var hasTaskEdits:Bool {title != (selectedTask?.title ?? initialTitle) || outcome != (selectedTask?.outcome ?? initialOutcome) || acceptance != (selectedTask?.acceptance ?? "")}
    var hasToolEdits:Bool {toolDraft != capabilities}
    var hasEdits:Bool {hasTaskEdits || hasToolEdits || (decisionReview != nil && acceptedDecisionTask==nil) || (resultReview != nil && acceptedResultReview==nil)}
    var hasAcceptedDecisionTask:Bool {acceptedDecisionTask != nil}
    var hasAcceptedResultReview:Bool {acceptedResultReview != nil}
    init(root:URL,project:WorkspaceProject,service:MultiFileService?=nil,mutationService:WorkMutationService?=nil,decisionStore:(any DecisionWorkSaving)?=nil,resultStore:(any WorkResultSaving)?=nil) {
        self.root=root;self.project=project;let localStore=RoundtableStore(root:root,projectID:project.id);store=localStore;self.decisionStore=decisionStore ?? localStore
        self.resultStore=resultStore ?? localStore
        self.service=service ?? MultiFileService(root:root,project:project)
        self.mutationService=mutationService ?? WorkMutationService(root:root,project:project)
        let initialTools=WorkCapabilities(projectID:project.id);capabilities=initialTools;toolDraft=initialTools;initialTitle=project.name+" · Next task";initialOutcome=project.goal
        title=initialTitle;outcome=initialOutcome
    }
    func report(_ text:String) {error=text}
    func editTitle(_ value:String,epoch token:UUID) {guard contextActive,epoch==token,!workPending else {return};title=value}
    func editOutcome(_ value:String,epoch token:UUID) {guard contextActive,epoch==token,!workPending else {return};outcome=value}
    func editAcceptance(_ value:String,epoch token:UUID) {guard contextActive,epoch==token,!workPending else {return};acceptance=value}
    func editTools(epoch token:UUID,_ change:(inout WorkCapabilities)->Void) {
        guard contextActive,epoch==token,!workPending else {return};invalidate();change(&toolDraft)
    }
    func discardToolEdits() {guard contextActive,!workPending else {return};invalidate();toolDraft=capabilities}
    private func adoptTools(_ value:WorkCapabilities) {capabilities=value;toolDraft=value}
    var hasUnsavedToolSave:Bool {unsavedTools != nil}
    func discardToolSave() {
        guard !busy,unsavedTools != nil else {return};unsavedTools=nil;toolDraft=capabilities;error=""
        Task {await updateUnsaved()}
    }
    func revealCandidate(_ attempt:WorkAttempt) {
        guard contextActive,!workPending,attempts.contains(attempt) else {return}
        do {try WorkBundleFiles.verify(root:root,attempt:attempt);NSWorkspace.shared.activateFileViewerSelecting([root.appendingPathComponent(attempt.folder+"/candidate")])}
        catch {self.error=error.localizedDescription}
    }
    func suspendContext() {contextActive=false}
    func resumeContext() {contextActive=true}
    func activateContext() {epoch=UUID();contextActive=true}
    func retireContext() async {
        guard !workPending,!hasEdits else {return}
        let id=pending?.id;contextActive=false;epoch=UUID();invalidate();selections=[]
        if let id {await service.revoke(id);await mutationService.revoke(id)}
    }
    func invalidate() {
        generation+=1;let id=pending?.id;pending=nil
        if let id {Task {await service.revoke(id);await mutationService.revoke(id)}}
    }
    func dismiss(_ id:UUID) {if pending?.id==id {invalidate()}}
    private func sync() async {
        do {let values=try await service.history();attempts=values.attempts;checks=values.checks;mutations=try await mutationService.history();results=try await store.workResults();tasks=try await store.projectWorks(project.profile.id);let dirty=hasToolEdits;capabilities=try await store.workCapabilities();if !dirty {toolDraft=capabilities}}
        catch {self.error=error.localizedDescription}
        await updateUnsaved()
    }
    private func updateUnsaved() async {
        let proposals=await service.hasUnsavedResults(),changes=await mutationService.hasUnsavedResults()
        unsaved=proposals || changes || unsavedTools != nil || acceptedDecisionTask != nil || acceptedResultReview != nil
    }
    func load() async {
        guard contextActive,!busy else {return};busy=true;defer {busy=false};await sync()
    }
    func openTask(_ id:UUID?) {
        guard contextActive,!workPending,!hasTaskEdits else {error="Save or discard task edits before opening another task.";return}
        invalidate();selectedTask=tasks.first {$0.id==id}
        title=selectedTask?.title ?? initialTitle;outcome=selectedTask?.outcome ?? initialOutcome;acceptance=selectedTask?.acceptance ?? "";error=""
    }
    func discardTaskEdits() {
        guard contextActive,!workPending else {return};invalidate()
        title=selectedTask?.title ?? initialTitle;outcome=selectedTask?.outcome ?? initialOutcome;acceptance=selectedTask?.acceptance ?? ""
    }
    func saveTask() {
        guard contextActive,!workPending else {return};invalidate();busy=true;error=""
        var draft=selectedTask ?? ProjectWork(profileID:project.profile.id);draft.title=title;draft.outcome=outcome;draft.acceptance=acceptance
        localSave=true
        task=Task {
            defer {localSave=false;busy=false;task=nil}
            do {let saved=try await store.saveProjectWork(draft);selectedTask=saved;notice="Task saved locally. Source/model/build actions still need separate review.";await sync()}
            catch {self.error=error.localizedDescription}
        }
    }
    func select(_ values:[WorkSelection],epoch token:UUID) throws {
        guard contextActive,epoch==token,!workPending,values.allSatisfy({$0.projectID==project.id}) else {throw SessionStoreError.invalid("File selection belongs to an inactive or different project.")}
        try MultiFileContract.validate(values.map(\.file));invalidate();selections=values;error=""
    }
    func clearFiles() {guard contextActive,!workPending else {return};invalidate();selections=[]}
    func addNewPath(_ path:String) {
        guard contextActive,!workPending,selections.count<8 else {return};invalidate()
        do {let selection=try WorkSelection(project:project,newPath:path,id:"f"+String(selections.count+1));try MultiFileContract.validate((selections+[selection]).map(\.file));selections.append(selection);error=""}
        catch {self.error=error.localizedDescription}
    }
    func chooseFiles() {
        guard contextActive,!workPending else {return};invalidate()
        let panel=NSOpenPanel();panel.canChooseFiles=true;panel.canChooseDirectories=false;panel.allowsMultipleSelection=true;panel.resolvesAliases=false
        panel.directoryURL=URL(fileURLWithPath:project.folder);panel.message="Choose up to8 source files in this project. Their relative paths and full text are shown before any model run. No folder scan."
        let selectionToken=UUID();selectionID=selectionToken
        selecting=true;picker=panel;let token=epoch
        panel.begin {response in
            guard self.picker === panel else {return};self.picker=nil
            guard self.contextActive,self.epoch==token,response == .OK else {if self.selectionID==selectionToken {self.selecting=false;self.selectionID=nil};return}
            let urls=panel.urls
            self.task=Task {
                defer {if self.selectionID==selectionToken {self.selecting=false;self.selectionID=nil;self.task=nil}}
                do {
                    guard (1...8).contains(urls.count) else {throw SessionStoreError.invalid("Choose1–8 files.")}
                    let project=self.project
                    let values=try await Task.detached {try urls.enumerated().map {try WorkSelection(project:project,url:$0.element,id:"f"+String($0.offset+1))}}.value
                    try Task.checkCancellation();try MultiFileContract.validate(values.map(\.file))
                    guard self.contextActive,self.epoch==token else {return};self.selecting=false;try self.select(values,epoch:token)
                } catch {if !Task.isCancelled {self.error=error.localizedDescription}}
            }
        }
    }
    private func prepare(_ operation:@escaping @MainActor () async throws -> MultiWorkApproval) {
        guard contextActive,!workPending,!hasEdits else {error="Save or discard task and Toolbox edits, then finish current work before preparing a review.";return}
        invalidate();busy=true;error="";let expected=generation,token=epoch
        task=Task {
            defer {busy=false;task=nil}
            do {let review=try await operation();if !Task.isCancelled,contextActive,epoch==token,generation==expected {pending=review} else {await service.revoke(review.id);await mutationService.revoke(review.id)}}
            catch {self.error=error.localizedDescription}
        }
    }
    func reviewRun(model:TeamModel,executable:String,skillIDs:[String]) {
        guard let selectedTask else {error="Save or open a task first.";return}
        prepare { .generate(try await self.service.prepare(task:selectedTask,selections:self.selections,skillIDs:skillIDs,model:model,executable:executable)) }
    }
    func reviewStage(_ id:UUID) {prepare {.stage(try await self.service.prepareStage(id,selections:self.selections))}}
    func reviewCheck(_ id:UUID,plugin:WorkPlugin) {prepare {.check(try await self.service.prepareCheck(id,plugin:plugin))}}
    private func chooseDestination(_ action:@escaping @MainActor(URL)->Void) {
        guard contextActive,!workPending else {return};invalidate()
        let panel=NSOpenPanel();panel.canChooseFiles=false;panel.canChooseDirectories=true;panel.allowsMultipleSelection=false;panel.resolvesAliases=false
        panel.directoryURL=URL(fileURLWithPath:project.folder)
        panel.message="Choose this selected project's exact folder. Only recorded source paths and Work backup journals will be inspected. Any file changes need a separate review."
        selecting=true;picker=panel;let token=epoch,selectionToken=UUID();selectionID=selectionToken
        panel.begin {response in
            guard self.picker === panel else {return};self.picker=nil
            guard self.selectionID==selectionToken else {return};self.selecting=false;self.selectionID=nil
            guard response == .OK,self.contextActive,self.epoch==token,let url=panel.url else {return};action(url)
        }
    }
    func reviewApply(_ id:UUID) {chooseDestination {url in self.prepare {
        let project=self.project,access=try await Task.detached {try WorkProjectAccess(project:project,url:url)}.value
        return .mutation(try await self.mutationService.prepareApply(id,access:access))
    }}}
    // Also accepts a fresh in-memory capability from an existing native folder
    // selection. It is never decoded from saved history or created by a model.
    func reviewApply(_ id:UUID,access:WorkProjectAccess) {prepare {
        .mutation(try await self.mutationService.prepareApply(id,access:access))
    }}
    func reviewRollback(_ id:UUID) {chooseDestination {url in self.prepare {
        let project=self.project,access=try await Task.detached {try WorkProjectAccess(project:project,url:url)}.value
        return .mutation(try await self.mutationService.prepareRollback(id,access:access))
    }}}
    func inspectMutation(_ id:UUID) {chooseDestination {url in
        self.busy=true;self.error=""
        self.task=Task {defer {self.busy=false;self.task=nil}
            do {let project=self.project,access=try await Task.detached {try WorkProjectAccess(project:project,url:url)}.value;try Task.checkCancellation();self.notice=try await self.mutationService.verify(id,access:access)}
            catch {self.error=error.localizedDescription}
        }
    }}
    func approve(_ shown:MultiWorkApproval) {
        guard contextActive,!workPending,pending?.id==shown.id else {return}
        pending=nil;busy=true;approvedWork=true;butlerResult=nil;error="";notice=""
        task=Task {
            defer {approvedWork=false;busy=false;task=nil}
            do {
                switch shown {
                case .generate(let value):let result=try await service.generate(value);butlerResult = .init(result.state=="proposed" ? .success:.error,"Multi-file task · "+result.state,event:result.id.uuidString+result.state)
                case .stage(let value):let result=try await service.stage(value);butlerResult = .init(result.state=="staged" ? .success:.error,"Multi-file candidate · "+result.state,event:result.id.uuidString+result.state)
                case .check(let value):let result=try await service.check(value);butlerResult = .init(["built","reviewed"].contains(result.state) ? .success:.error,"Task check · "+result.state,event:result.id.uuidString+result.state)
                case .mutation(let value):let result=try await mutationService.perform(value);butlerResult = .init(["applied","rolledBack"].contains(result.state) ? .success:.error,"Project "+result.plan.direction+" · "+result.state,event:result.id.uuidString+result.state)
                }
            } catch {self.error=error.localizedDescription}
            await sync()
        }
    }
    func reviewDecisionTask(_ id:UUID,source:RoundtableLibrary) {
        guard contextActive,!workPending,!hasEdits,source.ownsProject(root:root,id:project.id) else {error="Finish or discard current Work edits and select the same named project before creating a decision task.";return}
        // Reserve destination before the first await. Preparation/cancellation
        // does not replace its existing task, selected files or pending review.
        let snapshot=source.draft,token=epoch,expected=generation
        busy=true;error=""
        task=Task {defer {busy=false;task=nil}
            do {
                let origin=try await source.decisionSourceForWork(id,replacing:snapshot,root:root,projectID:project.id)
                let intent=try DecisionWorkIntent(projectID:project.id,source:origin);try Task.checkCancellation()
                guard contextActive,epoch==token,generation==expected,!hasTaskEdits,!hasToolEdits else {throw SessionStoreError.invalid("The Work destination changed. Reopen the decision task review; drafts were kept.")}
                decisionReview=DecisionTaskReview(epoch:token,generation:expected,intent:intent,snapshot:snapshot,source:source)
            } catch {if !Task.isCancelled {self.error=error.localizedDescription}}
        }
    }
    func dismissDecisionReview() {guard !busy,acceptedDecisionTask==nil else {return};decisionReview=nil;error=""}
    func createDecisionTask(_ intent:DecisionWorkIntent,review:DecisionTaskReview) {
        guard contextActive,!workPending,!hasTaskEdits,!hasToolEdits,decisionReview?.id==review.id,epoch==review.epoch,generation==review.generation,
              intent.projectID==project.id,intent.hasSameOriginAndIdentity(as:review.intent) else {error="This task review or destination is stale. Cancel and prepare it again; nothing was created.";return}
        do {
            try intent.validate()
            let reservation=try review.source.reserveDecisionWorkSave(review.snapshot,root:root,projectID:project.id)
            acceptedDecisionTask=intent;unsaved=true;busy=true;localSave=true;error=""
            task=Task {
                defer {review.source.releaseDecisionWorkSave(reservation);localSave=false;busy=false;task=nil}
                await persistDecisionTask(intent,review:review)
            }
        } catch {self.error=error.localizedDescription}
    }
    private func persistDecisionTask(_ intent:DecisionWorkIntent,review:DecisionTaskReview) async {
        do {
            let saved=try await decisionStore.createDecisionWork(intent)
            let destinationCurrent=contextActive && epoch==review.epoch && generation==review.generation
            // A committed task is success even if unrelated history refresh or
            // navigation becomes unavailable. Never recreate its UUID to retry.
            acceptedDecisionTask=nil;decisionReview=nil
            var adoption:(UUID,Int)?
            if destinationCurrent {
                let old=pending?.id;pending=nil;epoch=UUID();invalidate();selections=[]
                selectedTask=saved;title=saved.title;outcome=saved.outcome;acceptance=saved.acceptance
                adoption=(epoch,generation)
                if let old {await service.revoke(old);await mutationService.revoke(old)}
            }
            tasks.removeAll {$0.id==saved.id};tasks.insert(saved,at:0)
            notice="Decision task saved locally. Choose files and review a fresh model run in Work."
            error="";await sync()
            if let adoption,contextActive,epoch==adoption.0,generation==adoption.1,selectedTask==saved,
               review.source.contextActive,review.source.ownsProject(root:root,id:project.id),review.source.draft==review.snapshot,!review.source.hasUnsavedChanges {
                decisionNavigationContext=(epoch,generation,saved.id,review);decisionTaskNavigation=UUID()
            } else {notice="Task saved in its original project; navigation stopped because the context changed. Open saved tasks in Work to inspect it."}
        } catch {self.error="Task save could not be acknowledged. Retry saves this exact frozen task only; it never runs an agent or duplicates the task. "+error.localizedDescription;await updateUnsaved()}
    }
    func canNavigateDecisionTask(_ event:UUID)->Bool {
        guard event==decisionTaskNavigation,let state=decisionNavigationContext,contextActive,epoch==state.epoch,generation==state.generation,selectedTask?.id==state.task else {return false}
        let source=state.review.source
        return source.contextActive && source.ownsProject(root:root,id:project.id) && source.draft==state.review.snapshot && !source.hasUnsavedChanges
    }
    func discardDecisionTask() {
        guard !busy,acceptedDecisionTask != nil else {return}
        acceptedDecisionTask=nil;decisionReview=nil;error="";busy=true;localSave=true
        task=Task {defer {localSave=false;busy=false;task=nil};await sync()}
    }
    func saveCapabilities(_ value:WorkCapabilities) {
        guard contextActive,!workPending else {return};invalidate();toolDraft=value;busy=true;error=""
        localSave=true
        task=Task {defer {localSave=false;busy=false;task=nil};do {adoptTools(try await store.saveWorkCapabilities(value));unsavedTools=nil;await updateUnsaved();notice="Project skills, behavior and local checks saved. No provider/global settings changed."} catch {unsavedTools=value;unsaved=true;self.error="Project tool save failed; retry Save task result or explicitly discard the unsaved tool save. "+error.localizedDescription}}
    }
    func saveResult() {
        guard contextActive,!busy else {return};busy=true
        localSave=true
        task=Task {defer {localSave=false;busy=false;task=nil};do {if let value=acceptedResultReview {await persistResultReview(value);return};if let intent=acceptedDecisionTask,let review=decisionReview {await persistDecisionTask(intent,review:review);return};if let value=unsavedTools {adoptTools(try await store.saveWorkCapabilities(value));unsavedTools=nil};try await service.retryPersistence();try await mutationService.retryPersistence();error=""} catch {self.error=error.localizedDescription};await sync()}
    }
    func inspect(_ check:WorkCheck) {
        guard contextActive,!workPending else {return};busy=true
        task=Task {defer {busy=false;task=nil};do {
            logs[check.id]=try WorkCheckFiles.log(root:root,id:check.id)
            if ["built","reviewed"].contains(check.state) {notice=try await service.verify(check.id)}
        } catch {self.error=error.localizedDescription}}
    }
    func reviewResult(_ id:UUID) {
        guard contextActive,!workPending,!hasEdits,let attempt=attempts.first(where:{$0.id==id}),
              selectedTask?.id==attempt.task.id else {error="Open the candidate's saved task and save or discard current edits before result review.";return}
        invalidate();busy=true;error="";let token=epoch,expected=generation
        task=Task {defer {busy=false;task=nil}
            do {
                let snapshot=try await store.workResultSnapshot(id)
                // Only app-owned candidate bytes are read. Never inspect the selected project.
                let root=self.root
                try await Task.detached {try WorkBundleFiles.verify(root:root,attempt:attempt)}.value
                try Task.checkCancellation()
                guard contextActive,epoch==token,generation==expected,!hasTaskEdits,!hasToolEdits,
                      selectedTask.flatMap({try? ProjectSourceWork($0)})==snapshot.task,
                      attempt.revision==snapshot.attemptRevision,attempt.manifestHash==snapshot.manifestHash else {
                    throw SessionStoreError.invalid("The result review context changed. Open it again; current work was kept.")
                }
                resultReview=WorkResultDraft(snapshot:snapshot,comparison:try attempt.diff(),epoch:token,generation:expected)
            } catch {if !Task.isCancelled {self.error=error.localizedDescription}}
        }
    }
    func dismissResultReview(_ id:UUID) {
        guard !busy,acceptedResultReview==nil,resultReview?.id==id else {return};resultReview=nil;error=""
    }
    func recordResult(_ value:WorkResultAssessment,review:WorkResultDraft) {
        guard contextActive,!workPending,!hasTaskEdits,!hasToolEdits,resultReview?.id==review.id,
              epoch==review.epoch,selectedTask.flatMap({try? ProjectSourceWork($0)})==review.snapshot.task,
              value.snapshot==review.snapshot,value.revision==0 else {
            error="This result review is stale. Cancel and prepare it again.";return
        }
        do {try value.validate()} catch {self.error=error.localizedDescription;return}
        acceptedResultReview=value;unsaved=true;busy=true;localSave=true;error=""
        task=Task {defer {localSave=false;busy=false;task=nil};await persistResultReview(value)}
    }
    private func persistResultReview(_ value:WorkResultAssessment) async {
        do {
            let saved=try await resultStore.saveWorkResult(value)
            acceptedResultReview=nil;resultReview=nil;results.removeAll {$0.id==saved.id};results.insert(saved,at:0)
            notice="Owner review saved locally. No model, build, file action or run approval was created.";error=""
            await sync()
        } catch {self.error="Owner review save could not be acknowledged. Save task result retries this exact review only. "+error.localizedDescription;await updateUnsaved()}
    }
    func discardResultSave() {
        guard !busy,acceptedResultReview != nil else {return};acceptedResultReview=nil;resultReview=nil;error="";busy=true;localSave=true
        task=Task {defer {busy=false;localSave=false;task=nil};await sync()}
    }
    func resultIsCurrent(_ value:WorkResultAssessment)->Bool {
        guard let attempt=attempts.first(where:{$0.id==value.snapshot.attemptID}),
              tasks.first(where:{$0.id==attempt.task.id}).flatMap({try? ProjectSourceWork($0)})==value.snapshot.task,
              let snapshot=try? WorkResultSnapshot.capture(attempt,checks:checks,mutations:mutations) else {return false}
        return snapshot==value.snapshot
    }
    func cancel() {decisionTaskNavigation=nil;decisionNavigationContext=nil;if !localSave {task?.cancel()};if acceptedDecisionTask==nil {decisionReview=nil};if acceptedResultReview==nil {resultReview=nil};picker?.cancel(nil);picker=nil;selecting=false;selectionID=nil;epoch=UUID();invalidate()}
    func wait() async {await task?.value}
}

struct MultiWorkFeed:View {
    @ObservedObject var worker:MultiFileLibrary
    @EnvironmentObject private var reactor:ButlerReactor
    var signal:ButlerSignal {
        if worker.pending != nil {return .init(.waiting,"Multi-file task · exact review")}
        if worker.busy {return .init(worker.approvedWork ? .working:.checking,"Multi-file task")}
        if !worker.error.isEmpty {return .init(.error,"Multi-file task · inspect result",event:worker.error)}
        return worker.butlerResult ?? .idle
    }
    private var resultBinding:Binding<WorkResultDraft?> {
        let shown=worker.resultReview
        return Binding(get:{shown},set:{if $0==nil,let shown {worker.dismissResultReview(shown.id)}})
    }
    var body:some View {Color.clear.frame(width:0,height:0).accessibilityHidden(true).butlerSignal("multiWork",signal)
        .sheet(item:resultBinding) {WorkResultReviewView(worker:worker,review:$0)}
        .onReceive(worker.$approvedWork) {if $0 {reactor.update(source:"multiWork",signal:.init(.working,"Multi-file task · approved action"))}}}
}

struct MultiWorkGlobalStop:View {
    @ObservedObject var worker:MultiFileLibrary
    var body:some View {if worker.approvedWork {Button("Stop task") {worker.cancel()}.tint(BKColor.state(.failed)).accessibilityIdentifier("multi.globalStop")}}
}
