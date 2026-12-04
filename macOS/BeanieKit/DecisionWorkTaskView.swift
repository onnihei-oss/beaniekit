import SwiftUI
import BeanieKitCore

struct DecisionTaskReview:Identifiable {
    let id=UUID(),epoch:UUID,generation:Int
    let intent:DecisionWorkIntent,snapshot:RoundtableSession
    let source:RoundtableLibrary
}
struct DecisionWorkTaskButton:View {
    @ObservedObject var worker:MultiFileLibrary
    @ObservedObject var library:RoundtableLibrary
    let decisionID:UUID,previewRunning:Bool
    var body:some View {
        Button("Create Work task…") {worker.reviewDecisionTask(decisionID,source:library)}
            .disabled(library.busy || library.liveWorkPending || library.liveRunning || previewRunning || !library.isSaved || library.hasUnsavedChanges || worker.workPending || worker.hasEdits)
            .accessibilityIdentifier("decisionWork.create."+decisionID.uuidString)
    }
}
struct DecisionWorkTaskStatus:View {
    @ObservedObject var worker:MultiFileLibrary
    var body:some View {
        if !worker.error.isEmpty {Text("Work: "+worker.error).font(WorkshopType.caption).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("decisionWork.preparationError")}
    }
}
/// One presentation belongs to the cached project controller across navigation.
struct DecisionWorkPresentation:View {
    @ObservedObject var worker:MultiFileLibrary
    let openWork:()->Void
    var body:some View {
        Color.clear.frame(width:0,height:0)
            .sheet(item:Binding(get:{worker.decisionReview},set:{if $0==nil {worker.dismissDecisionReview()}})) {review in DecisionWorkTaskSheet(worker:worker,review:review)}
            .onChange(of:worker.decisionTaskNavigation) {_,value in if let value,worker.canNavigateDecisionTask(value) {openWork()}}
    }
}
private struct DecisionWorkTaskSheet:View {
    @ObservedObject var worker:MultiFileLibrary
    let review:DecisionTaskReview
    @State private var title=""
    @State private var outcome=""
    @State private var acceptance=""
    @State private var discard=false
    private var candidate:DecisionWorkIntent {review.intent.editing(title:title,outcome:outcome,acceptance:acceptance)}
    private var validation:String? {do {try candidate.validate();return nil} catch {return error.localizedDescription}}
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Create a task in Work").font(WorkshopType.title)
            Text("Project: "+worker.project.name).font(WorkshopType.heading).accessibilityIdentifier("decisionWork.project")
            Text("Save one new local task from this confirmed decision. This starts no agent, reads no project files and transfers no run, build or apply approval.").font(WorkshopType.caption)
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    TextField("Task title",text:$title).workshopField().accessibilityIdentifier("decisionWork.title")
                    field("Intended outcome",value:$outcome,id:"decisionWork.outcome")
                    field("Acceptance checks to perform",value:$acceptance,id:"decisionWork.acceptance")
                    Text("The original decision is retained in full below. Write the criteria you want an agent to work on; no origin text is silently copied into these fields.").font(WorkshopType.caption)
                    Text("Original decision and provenance · local historical snapshot").font(WorkshopType.heading)
                    Text(review.intent.task.source?.context ?? "").font(WorkshopType.caption).textSelection(.enabled).accessibilityIdentifier("decisionWork.origin")
                    Text("Private session notes, other decisions and model replies are excluded. This origin stays local; later model requests show and send task criteria and explicitly selected files/skills. They do not automatically include this origin.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.brass).accessibilityIdentifier("decisionWork.exclusions")
                }.frame(maxWidth:.infinity,alignment:.leading).disabled(worker.busy || worker.hasAcceptedDecisionTask)
            }.accessibilityIdentifier("decisionWork.contents")
            if let validation,!worker.hasAcceptedDecisionTask {Text(validation).font(WorkshopType.caption).foregroundStyle(WorkshopTheme.brass).accessibilityIdentifier("decisionWork.validation")}
            if !worker.error.isEmpty {Text(worker.error).font(WorkshopType.caption).foregroundStyle(BKColor.state(.failed)).textSelection(.enabled).accessibilityIdentifier("decisionWork.error")}
            HStack {
                Button(worker.hasAcceptedDecisionTask ? "Discard unsaved task request…":"Cancel") {if worker.hasAcceptedDecisionTask {discard=true} else {worker.dismissDecisionReview()}}
                    .disabled(worker.busy).keyboardShortcut(.cancelAction).accessibilityIdentifier("decisionWork.cancel")
                Spacer()
                if worker.busy {WorkshopSpinner()}
                Button(worker.hasAcceptedDecisionTask ? "Retry saving this exact task":"Save task and open Work") {
                    if worker.hasAcceptedDecisionTask {worker.saveResult()} else {worker.createDecisionTask(candidate,review:review)}
                }.workshopPrimary().disabled(worker.busy || (!worker.hasAcceptedDecisionTask && validation != nil)).accessibilityIdentifier("decisionWork.save")
            }
        }.padding(24).frame(width:760,height:680).interactiveDismissDisabled(worker.busy || worker.hasAcceptedDecisionTask)
            .confirmationDialog("Discard only the retained task request?",isPresented:$discard) {
                Button("Discard request",role:.destructive) {worker.discardDecisionTask()}.accessibilityIdentifier("decisionWork.discard")
                Button("Keep request",role:.cancel) {}
            } message:{Text("A task may already have saved if the database acknowledgement failed. This will not delete a saved task or change source files. Open saved tasks in Work to inspect it.")}
    }
    private func field(_ label:String,value:Binding<String>,id:String)->some View {
        VStack(alignment:.leading,spacing:4) {Text(label).font(WorkshopType.heading);TextEditor(text:value).frame(height:75).accessibilityIdentifier(id)}
    }
}
