import SwiftUI
import BeanieKitCore

struct WorkResultReviewView:View {
    @ObservedObject var worker:MultiFileLibrary
    let review:WorkResultDraft
    @State private var verdict=WorkResultVerdict.needsChanges
    @State private var performed=""
    @State private var reason=""
    @State private var unresolved=""
    @State private var nextStep=""
    private var valid:Bool {(try? assessment()) != nil}
    private func assessment() throws -> WorkResultAssessment {
        try WorkResultAssessment(snapshot:review.snapshot,verdict:verdict,performed:performed,reason:reason,unresolved:unresolved,nextStep:nextStep)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Review this project's result").font(WorkshopType.title)
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    Text(review.snapshot.task.title).font(WorkshopType.heading)
                    Text("Outcome\n"+review.snapshot.task.outcome).textSelection(.enabled)
                    Text("Acceptance checks\n"+review.snapshot.task.acceptance).textSelection(.enabled).accessibilityIdentifier("result.criteria")
                    Text("Candidate \(review.snapshot.attemptID.uuidString) · criteria \(review.snapshot.task.scopeVersion) · task revision \(review.snapshot.task.revision)\nManifest SHA256: \(review.snapshot.manifestHash)").font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Text("Saved check and apply/rollback records below are historical evidence. This review does not read current project files, run the app, verify runtime behavior or grant any model/tool permission. Compilation alone is not acceptance.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.brass).accessibilityIdentifier("result.boundary")
                    if review.snapshot.checks.isEmpty {Text("No saved local checks for this candidate.").font(WorkshopType.caption)}
                    ForEach(review.snapshot.checks) {Text($0.summary).font(WorkshopType.caption).textSelection(.enabled)}
                    if review.snapshot.mutations.isEmpty {Text("No saved apply/rollback actions for this candidate.").font(WorkshopType.caption)}
                    ForEach(review.snapshot.mutations) {Text($0.summary).font(WorkshopType.caption).textSelection(.enabled)}
                    DisclosureGroup("Compare the saved original and candidate") {
                        Text(verbatim:review.comparison).font(WorkshopType.mono).textSelection(.enabled)
                    }
                    Group {
                        Picker("Your verdict",selection:$verdict) {ForEach(WorkResultVerdict.allCases) {Text($0.title).tag($0)}}.pickerStyle(.radioGroup).accessibilityIdentifier("result.verdict")
                        Text("What did you actually check? Required; include checks you did not run.").font(WorkshopType.caption)
                        TextEditor(text:$performed).frame(height:65).accessibilityIdentifier("result.performed")
                        Text("Why this verdict? Required.").font(WorkshopType.caption)
                        TextEditor(text:$reason).frame(height:65).accessibilityIdentifier("result.reason")
                        Text("Remaining issues / unverified behavior").font(WorkshopType.caption)
                        TextEditor(text:$unresolved).frame(height:65).accessibilityIdentifier("result.unresolved")
                        Text("Next step — required for Needs changes").font(WorkshopType.caption)
                        TextEditor(text:$nextStep).frame(height:65).accessibilityIdentifier("result.nextStep")
                    }.disabled(worker.busy || worker.hasAcceptedResultReview)
                    if !worker.error.isEmpty {Text(worker.error).foregroundStyle(BKColor.state(.failed)).textSelection(.enabled).accessibilityIdentifier("result.error")}
                    if worker.hasAcceptedResultReview && !worker.busy {
                        Text("The accepted review is frozen in memory. Retry only saves that exact record. Discarding this request never deletes a review that may already have committed.").font(WorkshopType.caption)
                        Button("Retry saving this review") {worker.saveResult()}.accessibilityIdentifier("result.retry")
                        Button("Discard unsaved review request") {worker.discardResultSave()}.accessibilityIdentifier("result.discard")
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.accessibilityIdentifier("result.contents")
            HStack {
                Button("Cancel") {worker.dismissResultReview(review.id)}.keyboardShortcut(.cancelAction).disabled(worker.busy || worker.hasAcceptedResultReview).accessibilityIdentifier("result.cancel")
                Spacer()
                Button(worker.busy ? "Saving…":"Save owner review") {
                    do {worker.recordResult(try assessment(),review:review)} catch {worker.report(error.localizedDescription)}
                }.workshopPrimary().disabled(!valid || worker.busy || worker.hasAcceptedResultReview).accessibilityIdentifier("result.save")
            }
        }.padding(24).frame(width:800,height:680)
    }
}

struct WorkResultHistoryView:View {
    @ObservedObject var worker:MultiFileLibrary
    let attemptID:UUID
    @State private var expanded:Set<UUID>=[]
    private var values:[WorkResultAssessment] {worker.results.filter {$0.snapshot.attemptID==attemptID}}
    var body:some View {
        ForEach(values) {value in
            VStack(alignment:.leading,spacing:8) {
                Text(value.verdict.title).font(WorkshopType.heading).accessibilityIdentifier("result.saved."+value.id.uuidString)
                Text(value.id==values.first?.id ? (worker.resultIsCurrent(value) ? "Matches saved criteria and evidence · current files/runtime not rechecked":"Historical review · saved criteria or evidence changed") : "Earlier owner review · retained unchanged").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.brass).accessibilityIdentifier("result.freshness."+value.id.uuidString)
                Text("Owner recorded \(value.recordedAt.formatted()) · criteria \(value.snapshot.task.scopeVersion) · task revision \(value.snapshot.task.revision)").font(WorkshopType.caption)
                Button(expanded.contains(value.id) ? "Hide saved owner review":"Read saved owner review") {
                    if !expanded.insert(value.id).inserted {expanded.remove(value.id)}
                }.accessibilityIdentifier("result.expand."+value.id.uuidString)
                if expanded.contains(value.id) {
                    VStack(alignment:.leading,spacing:8) {
                        Text("Reviewed outcome\n"+value.snapshot.task.outcome)
                        Text("Reviewed acceptance checks\n"+value.snapshot.task.acceptance)
                        Text("Checks performed\n"+value.performed)
                        Text("Reason\n"+value.reason)
                        Text("Remaining issues\n"+(value.unresolved.isEmpty ? "None recorded":value.unresolved))
                        Text("Next step\n"+(value.nextStep.isEmpty ? "None recorded":value.nextStep))
                        ForEach(value.snapshot.checks) {Text($0.summary)}
                        ForEach(value.snapshot.mutations) {Text($0.summary)}
                    }.font(WorkshopType.caption).textSelection(.enabled).accessibilityIdentifier("result.details."+value.id.uuidString)
                }
            }.padding(10).frame(maxWidth:.infinity,alignment:.leading).background(WorkshopTheme.canvas)
        }
    }
}
