import SwiftUI
import BeanieKitCore

struct WorkMutationCard:View {
    @ObservedObject var worker:MultiFileLibrary
    let record:WorkMutation
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text((record.plan.direction=="apply" ? "Project application":"Project rollback")+" · "+record.state).font(WorkshopType.heading).accessibilityIdentifier("multi.mutationState."+record.id.uuidString)
            if ["preparing","mutating"].contains(record.state) {Text("Unfinished or active elsewhere. Reopening does not resume it. Choose rollback / recovery below to inspect its recorded paths with fresh folder access.").foregroundStyle(WorkshopTheme.brass)}
            Text(record.message).font(WorkshopType.caption).textSelection(.enabled)
            Text("Backups: "+worker.project.folder+"/"+record.plan.folder).font(WorkshopType.mono).textSelection(.enabled)
            if !["applied","rolledBack"].contains(record.state) {Text("Recorded finished steps: \(record.completed.count). This count does not establish current file effects; interruption can leave a path temporarily absent. Inspect recovery before continuing.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.brass)}
            HStack {
                if record.plan.direction=="apply",record.preparedHash != nil {Button("Review rollback / recovery…") {worker.reviewRollback(record.id)}.disabled(worker.workPending || worker.hasEdits).accessibilityIdentifier("multi.rollback."+record.id.uuidString)}
                if ["applied","rolledBack"].contains(record.state) {Button("Check current files and backups…") {worker.inspectMutation(record.id)}.disabled(worker.workPending).accessibilityIdentifier("multi.verifyMutation."+record.id.uuidString)}
            }
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(WorkshopTheme.canvas)
    }
}
struct WorkMutationReviewContents:View {
    @ObservedObject var worker:MultiFileLibrary
    let review:WorkMutationReview
    private var apply:Bool {review.record.plan.direction=="apply"}
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text(apply ? "This changes the selected project's actual source files. All original backups must verify first.":"This restores recorded original bytes. Newly created files move into retained rollback storage. Every path must still match its reviewed state.").font(WorkshopType.heading)
            Text("Project: "+worker.project.name+"\nFolder: "+worker.project.folder).font(WorkshopType.caption).textSelection(.enabled).accessibilityIdentifier("multi.mutationDestination")
            Text("Backup folder: "+worker.project.folder+"/"+review.record.plan.folder).font(WorkshopType.mono).textSelection(.enabled)
            ForEach(review.record.plan.targets) {slot in
                Text(operation(slot.operation)+" · "+slot.path).font(WorkshopType.heading).accessibilityIdentifier("multi.mutationTarget."+slot.id)
            }
            Text("Close editors and other writers first. Files are changed one at a time, with a brief missing-path interval. This is not an atomic change to the whole project. Stop or failure may leave partial changes; all backups and displaced versions remain. Recovery always needs a fresh review, and conflicts stop it.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.brass).accessibilityIdentifier("multi.mutationLimits")
            if apply {
                Text(review.checks.isEmpty ? "No saved build/check evidence. This approval does not establish that the project builds or works.":"Saved checks (not runtime or owner acceptance):").font(WorkshopType.caption)
                ForEach(review.checks) {check in Text(check.plugin.title+" · "+check.state).font(WorkshopType.caption)}
            } else {Text("Rollback uses the recorded application even if task criteria changed later. Later edits, replaced paths or damaged backups cause refusal. No code runs.").font(WorkshopType.caption)}
            DisclosureGroup("Supported files and recovery limits") {
                Text("Local APFS only. Existing destination parent folders, owned writable regular single-link files, no special flags or custom ACLs. Existing permissions/group and up to16KiB of extended attributes are preserved; new files are private. Backups stay in the project's reserved .beaniekit-work folder. No folder cleanup, source deletion, dependency installation or generated-code launch. Pause tools that watch or write these paths; uncooperative concurrent renames and power-loss behavior are not guaranteed.").font(WorkshopType.caption)
            }
            DisclosureGroup("Exact change comparison") {
                Text(apply ? "The candidate side will be published.":"Rollback restores the ORIGINAL side for recorded replacements and retires recorded new files. Leave-unchanged paths are not written.").font(WorkshopType.caption)
                Text(verbatim:review.comparison).font(WorkshopType.mono).textSelection(.enabled).accessibilityIdentifier("multi.mutationComparison")
            }
            DisclosureGroup("Recorded identities and hashes") {
                Text("Task \(review.record.plan.taskID) · revision \(review.record.plan.taskRevision) · criteria \(review.record.plan.scopeVersion)\nCandidate \(review.record.plan.manifestHash)").font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true)
                ForEach(review.record.plan.targets) {slot in Text(slot.path+"\nOriginal "+slot.baseHash+"\nCandidate "+slot.candidateHash).font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true)}
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private func operation(_ value:String)->String {switch value {case "replace":"Replace with approved candidate";case "create":"Create reviewed new file";case "restore":"Restore verified original";case "retire":"Move created file into rollback storage";default:"Leave unchanged"}}
}
