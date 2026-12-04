import SwiftUI
import BeanieKitCore

struct MultiFileWorkView:View {
    @ObservedObject var worker:MultiFileLibrary
    @State private var modelID=""
    @State private var executable=""
    @State private var newPath=""
    @State private var catalog=TeamCatalog(models:[],note:"Check existing subscription models before preparing a run.")
    @State private var skillIDs:Set<String>=[]
    @State private var loadingModels=false
    @State private var showDecisionOrigin=false
    @Environment(\.bkOpenScreen) private var openScreen
    private var models:[TeamModel] {catalog.models.filter {$0.provider != .ollama}}
    private var selectedModel:TeamModel? {models.first {$0.choiceID==modelID}}
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                GroupBox("01 / Your saved task") {
                    VStack(alignment:.leading,spacing:10) {
                        HStack {
                            Menu("Open saved task…") {ForEach(worker.tasks) {task in Button(task.title) {worker.openTask(task.id)}}}.accessibilityIdentifier("multi.openTask")
                            Button("New task") {worker.openTask(nil)}.accessibilityIdentifier("multi.newTask")
                        }
                        TextField("Task title",text:titleBinding).autocorrectionDisabled(true).workshopField().accessibilityIdentifier("multi.title")
                        Text("Intended outcome").font(WorkshopType.caption)
                        TextEditor(text:outcomeBinding).frame(height:65).accessibilityIdentifier("multi.outcome")
                        Text("Acceptance checks").font(WorkshopType.caption)
                        TextEditor(text:acceptanceBinding).frame(height:75).accessibilityIdentifier("multi.acceptance")
                        HStack {
                            Button("Save task") {worker.saveTask()}.accessibilityIdentifier("multi.saveTask")
                            if worker.hasTaskEdits {Button("Discard task edits") {worker.discardTaskEdits()}.accessibilityIdentifier("multi.discardTask")}
                            if let task=worker.selectedTask {Text("Saved criteria \(task.scopeVersion) · revision \(task.revision)").font(WorkshopType.caption).accessibilityIdentifier("multi.taskSaved")}
                        }
                        if let source=worker.selectedTask?.source {
                            Button(showDecisionOrigin ? "Hide original Roundtable decision":"Review original Roundtable decision…") {showDecisionOrigin.toggle()}.accessibilityIdentifier("multi.originDisclosure")
                            if showDecisionOrigin {
                                Text(source.context).font(WorkshopType.caption).textSelection(.enabled).accessibilityIdentifier("multi.decisionOrigin")
                                Text("Historical local origin. Model requests include task criteria and explicitly selected files/skills; this origin is not automatically sent.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.brass)
                            }
                        }
                        Text("Save before running. Every attempt retains these exact criteria; changed criteria leave earlier evidence historical.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                    }.padding(8).disabled(worker.workPending)
                }
                GroupBox("02 / Files and instructions") {
                    VStack(alignment:.leading,spacing:12) {
                        HStack {
                            Button("Choose project files…") {worker.chooseFiles()}.accessibilityIdentifier("multi.choose")
                            Button("Clear selected files") {worker.clearFiles()}.disabled(worker.selections.isEmpty)
                        }
                        ForEach(worker.selections,id:\.file.id) {selection in
                            Text("\(selection.file.id) · \(selection.file.path) · \(selection.file.isNew ? "NEW" : String(selection.file.base.utf8.count)+" bytes")").font(WorkshopType.mono).accessibilityIdentifier("multi.file."+selection.file.id)
                        }
                        HStack {
                            TextField("Optional new path, e.g. Sources/Helper.swift",text:$newPath).autocorrectionDisabled(true).workshopField().accessibilityIdentifier("multi.newPath")
                            Button("Declare new file") {worker.addNewPath(newPath);newPath=""}.disabled(newPath.isEmpty || worker.selections.count>=8).accessibilityIdentifier("multi.addNew")
                        }
                        Text("1–8 explicitly chosen or declared files ·16KB/file ·32KB total. No folder scan. Relative paths and full text are included in the review; absolute folder metadata is excluded. Existing files remain untouched.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                        if worker.capabilities.revision==0 {
                            HStack {
                                Text("Set up this project's skills and local plugins in Toolbox first.").foregroundStyle(WorkshopTheme.brass).accessibilityIdentifier("multi.setupNeeded")
                                Button("Open Toolbox") {openScreen(.toolbox)}.accessibilityIdentifier("multi.openToolbox")
                            }
                        }
                        ForEach(worker.capabilities.skills) {skill in
                            Toggle(skill.title,isOn:Binding(get:{skillIDs.contains(skill.id)},set:{on in worker.invalidate();if on {skillIDs.insert(skill.id)} else {skillIDs.remove(skill.id)}})).disabled(!skillIDs.contains(skill.id) && skillIDs.count>=2).accessibilityIdentifier("multi.skill."+skill.id)
                        }
                        Text("Choose up to two skills,8KB combined. The approval shows their exact instructions and hashes. Skills do not grant tools or execution permission.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                        Button(loadingModels ? "Checking…":"Check worker models") {
                            worker.invalidate();loadingModels=true
                            Task {let value=await TeamCatalog.load();guard !Task.isCancelled else {return};catalog=value;modelID=models.first?.choiceID ?? "";loadingModels=false}
                        }.disabled(loadingModels).accessibilityIdentifier("multi.models")
                        Text(catalog.note).font(WorkshopType.caption)
                        if !models.isEmpty {
                            Picker("Worker model",selection:$modelID) {ForEach(models) {Text($0.provider.title+" · "+$0.model).tag($0.choiceID)}}.accessibilityIdentifier("multi.model")
                            TextField("Existing subscription CLI",text:$executable).workshopField().accessibilityIdentifier("multi.executable")
                        }
                        Button("Review multi-file model run…") {if let model=selectedModel {worker.reviewRun(model:model,executable:executable,skillIDs:skillIDs.sorted())}}
                            .workshopPrimary().disabled(worker.hasEdits || worker.selectedTask==nil || worker.selections.isEmpty || selectedModel==nil || worker.capabilities.revision==0).accessibilityIdentifier("multi.reviewRun")
                        Text("One subscription-login call ·60 seconds ·4000-byte reply ·200,000 reported-token admission threshold. A running call may exceed the threshold. Unknown/capped usage fails closed; no automatic retry, API-key route or purchase. Local source generation is not enabled.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                    }.padding(8).disabled(worker.workPending)
                }
                if worker.hasToolEdits {Text("Save or discard your project tools in Toolbox before preparing a run, copy or check.").foregroundStyle(WorkshopTheme.brass)}
                if worker.workPending {HStack {WorkshopSpinner();Text(worker.approvedWork ? "Approved task action in progress":"Reading or saving local evidence");Button("Stop task") {worker.cancel()}.accessibilityIdentifier("multi.stop")}}
                if worker.unsaved {Button("Save task result") {worker.saveResult()}.disabled(worker.busy).accessibilityIdentifier("multi.retrySave")}
                if !worker.error.isEmpty {Text(worker.error).foregroundStyle(BKColor.state(.failed)).textSelection(.enabled).accessibilityIdentifier("multi.error")}
                if !worker.notice.isEmpty {Text(worker.notice).foregroundStyle(WorkshopTheme.teal).textSelection(.enabled).accessibilityIdentifier("multi.notice")}
                Text("03 / Task → change → build history").font(WorkshopType.heading)
                ForEach(worker.attempts.filter {worker.selectedTask==nil || $0.task.id==worker.selectedTask?.id}) {attempt in MultiWorkAttemptCard(worker:worker,attempt:attempt)}
                Button("Reload task history and tools") {Task {await worker.load()}}.disabled(worker.workPending).accessibilityIdentifier("multi.reload")
                Text("Compilation applies only to the selected snapshot and supported local adapter. Runtime behavior and owner acceptance remain separate. Applying or rolling back needs its own exact review and fresh project-folder selection. Running generated code, repository scripts and dependency installation remain unavailable.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
            }.bkPageContent().frame(maxWidth:.infinity,alignment:.leading)
        }.accessibilityIdentifier("multi.contents").task {await worker.load()}
            .onChange(of:modelID) {worker.invalidate();if let model=selectedModel {let paths=LiveExecutables.discover();executable=model.provider == .codex ? paths.codex:paths.claude}}
            .onChange(of:executable) {worker.invalidate()}
            .onChange(of:worker.selectedTask?.id) {showDecisionOrigin=false}
            .onDisappear {worker.invalidate()}
            .sheet(item:approvalBinding) {MultiWorkApprovalView(worker:worker,review:$0)}
    }
    private var titleBinding:Binding<String> {let token=worker.epoch;return Binding(get:{worker.title},set:{worker.editTitle($0,epoch:token)})}
    private var outcomeBinding:Binding<String> {let token=worker.epoch;return Binding(get:{worker.outcome},set:{worker.editOutcome($0,epoch:token)})}
    private var acceptanceBinding:Binding<String> {let token=worker.epoch;return Binding(get:{worker.acceptance},set:{worker.editAcceptance($0,epoch:token)})}
    private var approvalBinding:Binding<MultiWorkApproval?> {
        let shown=worker.pending
        return Binding(get:{shown},set:{if $0==nil,let shown {worker.dismiss(shown.id)}})
    }

}
private struct MultiWorkAttemptCard:View {
    @ObservedObject var worker:MultiFileLibrary
    let attempt:WorkAttempt
    @State private var plugin=WorkPlugin.swiftLibrary
    private var historical:Bool {worker.tasks.first(where:{$0.id==attempt.task.id}).map {$0.scopeVersion != attempt.task.scopeVersion || $0.revision != attempt.task.revision} ?? true}
    var body:some View {
        GroupBox(attempt.task.title) {
            VStack(alignment:.leading,spacing:12) {
                Text(attempt.state).font(WorkshopType.heading).accessibilityIdentifier("multi.state."+attempt.id.uuidString)
                Text("Criteria \(attempt.task.scopeVersion) · task revision \(attempt.task.revision) · \(attempt.files.count) file slots · \(attempt.model.provider.title) / \(attempt.model.model)").font(WorkshopType.caption)
                Text("Reported model: \(attempt.reportedModel ?? "unknown") · \(attempt.tokens.map(String.init) ?? "unknown") reported tokens").font(WorkshopType.caption)
                if historical {Text("Historical criteria/revision · start a fresh attempt for current work").foregroundStyle(WorkshopTheme.brass).accessibilityIdentifier("multi.historical."+attempt.id.uuidString)}
                Text(attempt.message).font(WorkshopType.caption).textSelection(.enabled)
                if let comparison=try? attempt.diff() {
                    DisclosureGroup("Compare all original and candidate files") {Text(verbatim:comparison).font(WorkshopType.mono).textSelection(.enabled).accessibilityIdentifier("multi.diff."+attempt.id.uuidString)}.accessibilityIdentifier("multi.expand."+attempt.id.uuidString)
                }
                if attempt.state=="proposed" {Button("Review isolated candidate…") {worker.reviewStage(attempt.id)}.disabled(worker.workPending || historical || worker.hasEdits).accessibilityIdentifier("multi.stage."+attempt.id.uuidString)}
                if attempt.state=="staged" {
                    Button("Review apply to selected project…") {worker.reviewApply(attempt.id)}.disabled(worker.workPending || historical || worker.hasEdits).accessibilityIdentifier("multi.apply."+attempt.id.uuidString)
                    Button("Show isolated candidate in Finder") {worker.revealCandidate(attempt)}.disabled(worker.workPending)
                    if worker.capabilities.plugins.isEmpty {Text("Enable a supported local check in Toolbox.").foregroundStyle(WorkshopTheme.brass)}
                    else {
                        Picker("Check plugin",selection:$plugin) {ForEach(worker.capabilities.plugins) {Text($0.title).tag($0)}}.accessibilityIdentifier("multi.plugin."+attempt.id.uuidString)
                        Button("Review build / check…") {worker.reviewCheck(attempt.id,plugin:plugin)}.disabled(worker.workPending || historical || worker.hasEdits || !worker.capabilities.plugins.contains(plugin)).accessibilityIdentifier("multi.check."+attempt.id.uuidString)
                    }
                }
                ForEach(worker.checks.filter {$0.attemptID==attempt.id}) {check in
                    VStack(alignment:.leading,spacing:8) {
                        Text(check.plugin.title+" · "+check.state).font(WorkshopType.heading).accessibilityIdentifier("multi.checkState."+check.id.uuidString)
                        Text(check.message).font(WorkshopType.caption)
                        Text("Task \(check.taskID.uuidString.prefix(8)) · criteria \(check.scopeVersion) · candidate \(check.manifestHash.prefix(12))").font(WorkshopType.mono)
                        Button("Inspect check evidence") {worker.inspect(check)}.disabled(worker.workPending).accessibilityIdentifier("multi.inspect."+check.id.uuidString)
                        if let log=worker.logs[check.id] {Text(verbatim:log.isEmpty ? "Compiler completed with no diagnostics.":log).font(WorkshopType.mono).textSelection(.enabled).accessibilityIdentifier("multi.log."+check.id.uuidString)}
                    }.padding(10).background(WorkshopTheme.canvas)
                }
                ForEach(worker.mutations.filter {$0.plan.attemptID==attempt.id}) {record in WorkMutationCard(worker:worker,record:record)}
                if attempt.state=="staged" {
                    Button("Review result against acceptance checks…") {worker.reviewResult(attempt.id)}
                        .disabled(worker.workPending || historical || worker.hasEdits || worker.selectedTask?.id != attempt.task.id).accessibilityIdentifier("result.review."+attempt.id.uuidString)
                }
                WorkResultHistoryView(worker:worker,attemptID:attempt.id)
            }.padding(8).frame(maxWidth:.infinity,alignment:.leading)
        }.onAppear {plugin=worker.capabilities.plugins.first ?? .swiftLibrary}
    }
}
private struct MultiWorkApprovalView:View {
    @ObservedObject var worker:MultiFileLibrary
    let review:MultiWorkApproval
    private var title:String {switch review {case .generate:"Approve one multi-file proposal";case .stage:"Approve one isolated candidate copy";case .check:"Approve one local build / check";case .mutation(let value):value.record.plan.direction=="apply" ? "Apply changes to your project":"Roll back / recover project changes"}}
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text(title).font(WorkshopType.title)
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    switch review {
                    case .generate(let value):
                        Text("\(value.attempt.model.provider.title) · \(value.attempt.model.model) · one call ·60s ·4000-byte reply ·200,000 reported-token admission threshold").font(WorkshopType.heading)
                        Text("Existing CLI: "+value.executable).font(WorkshopType.mono)
                        Text("Relative paths, full selected source and exact task/skills below are shared with this model and retained locally. No unselected files or automatic absolute-folder metadata. Skill text grants no tools. No retry/API fallback.").font(WorkshopType.caption)
                        Text(verbatim:value.prompt).font(WorkshopType.mono).textSelection(.enabled).accessibilityIdentifier("multi.reviewPrompt")
                    case .stage(let value):
                        Text("Save originals, the complete candidate snapshot, comparison and hashes under a new app-owned task folder. Existing project files remain unchanged. No compile, run, apply or installation.")
                        Text("Destination: "+worker.root.appendingPathComponent(value.attempt.folder).path).font(WorkshopType.mono).textSelection(.enabled)
                        Text(verbatim:value.comparison).font(WorkshopType.mono).textSelection(.enabled).accessibilityIdentifier("multi.reviewDiff")
                    case .mutation(let value):WorkMutationReviewContents(worker:worker,review:value)
                    case .check(let value):
                        Text(value.check.plugin.title).font(WorkshopType.heading)
                        Text(value.check.plugin.detail)
                        Text("120 seconds; compiler group1GiB;64MiB/file;384MiB aggregate disk budget sampled every200ms with free-space checks. Sampling can overshoot; no hard disk quota is claimed. Network and arbitrary child executables denied. No project scripts, dependency downloads or generated-code launch.").font(WorkshopType.caption).accessibilityIdentifier("multi.reviewLimits")
                        Text("Task: \(value.attempt.task.title) · criteria \(value.check.scopeVersion)\nCandidate manifest: \(value.check.manifestHash)\nDestination: \(worker.root.path)/local-data/work-checks/\(value.check.id.uuidString)").font(WorkshopType.mono).textSelection(.enabled)
                        ForEach(value.attempt.files) {file in Text(file.path+" · base SHA256 "+file.hash).font(WorkshopType.mono)}
                        ForEach(value.check.sources.keys.sorted(),id:\.self) {name in Text(name+" · "+value.check.sources[name]!).font(WorkshopType.mono)}
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.accessibilityIdentifier("multi.reviewContents")
            Text("One-use approval for this exact task and inputs. Cancel, input changes or project switching revoke it. Reopening never restores approval.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
            HStack {Button("Cancel") {worker.dismiss(review.id)}.keyboardShortcut(.cancelAction).accessibilityIdentifier("multi.cancelApproval");Spacer();Button("Approve this action") {worker.approve(review)}.workshopPrimary().accessibilityIdentifier("multi.approve")}
        }.padding(24).frame(width:800,height:650)
    }
}
