import SwiftUI
import BeanieKitCore

struct UILocalBuildRow: View {
    let attempt: UIAppearanceBuild
    @ObservedObject var worker: UIImplementationLibrary
    private var persistenceText: String {
        if worker.localBuildSaveFailed { return "Unsaved result retained in memory · save before quitting" }
        if attempt.state == "built" { return "Saved evidence · files checked again when opened · visual acceptance pending" }
        if attempt.state == "awaitingBuild" { return "Saved evidence · patch only · compilation needs separate approval" }
        return "Saved outcome · no verified preview available for this attempt"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("YOUR LOCAL BUILD / " + attempt.id.uuidString.prefix(8)).font(WorkshopType.heading)
                Spacer()
                Text(attempt.state).font(WorkshopType.caption).accessibilityIdentifier("localBuild.state." + attempt.id.uuidString)
            }
            Text(attempt.message).font(WorkshopType.caption).accessibilityIdentifier("localBuild.message." + attempt.id.uuidString)
            Text("Edited by you · no model run · renderer \(attempt.rendererVersion) · parent history kept separately").font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary)
            if attempt.state == "awaitingBuild" {
                Button("Review patch and build…") { worker.reviewLocalBuild(attempt.id, stage: false) }
                    .accessibilityIdentifier("localBuild.build." + attempt.id.uuidString).disabled(worker.workPending)
            }
            if attempt.state == "built" {
                Button("Check files and open standalone preview") { worker.openLocalStandalone(attempt.id) }
                    .accessibilityIdentifier("localBuild.open." + attempt.id.uuidString).disabled(worker.workPending)
            }
            if worker.openedLocalBuildID == attempt.id {
                Text("Standalone preview opened · exact selected app path confirmed")
                    .font(WorkshopType.caption).foregroundStyle(WorkshopTheme.teal).accessibilityIdentifier("localBuild.opened." + attempt.id.uuidString)
            }
            Text(persistenceText)
                .font(WorkshopType.micro).foregroundStyle(WorkshopTheme.brass).accessibilityIdentifier("localBuild.persistence." + attempt.id.uuidString)
        }.padding(14).background(WorkshopTheme.canvas)
    }
}

struct UILocalBuildApproval: View {
    let plan: UIAppearanceBuildReview
    @ObservedObject var worker: UIImplementationLibrary
    private var staging: Bool { plan.kind == "stage" }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WorkshopEyebrow(text: "YOUR LOCAL EDITS / " + (staging ? "CREATE PATCH" : "NATIVE BUILD"))
            Text(staging ? "Turn your edits into a patch?" : "Build this exact local patch?").font(WorkshopType.title)
            Text("No model call. Your original candidate and saved variant stay intact.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.teal)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(plan.attempt.variant.style.headline).font(WorkshopType.heading)
                    Text(plan.attempt.variant.style.subtitle)
                    let style = plan.attempt.variant.style
                    Text("\(style.layout) · \(style.density) spacing · \(style.accent) · Harri \(style.butlerSize) px").font(WorkshopType.caption)
                    Text("Saved variant " + plan.attempt.variant.id.uuidString + "\nHistorical parent " + plan.attempt.variant.parent.id.uuidString + " · renderer \(plan.attempt.variant.parent.rendererVersion)")
                        .font(WorkshopType.micro).textSelection(.enabled)
                    Text("This attempt uses the reviewed renderer \(plan.attempt.rendererVersion) and artwork below. It is a new build of your edited style, not a rebuild of the parent's historical artifacts.").font(WorkshopType.caption)
                    if staging {
                        Text("Create an exclusive folder containing one literal SwiftUI appearance patch and trusted renderer snapshots. This step does not compile or launch anything. You review the resulting patch separately before compilation.").accessibilityIdentifier("localBuild.scope")
                    } else {
                        Text("Compile \(plan.attempt.rendererVersion==6 ? "eight":plan.attempt.rendererVersion==5 ? "seven":plan.attempt.rendererVersion==4 ? "six":"five") trusted local sources with installed Xcode. 120s outer deadline; private build cache. No dependencies, model-written commands, source apply or installation. Opening the standalone app is a separate button after success.").accessibilityIdentifier("localBuild.scope")
                        Text(verbatim: plan.patch).font(WorkshopType.mono).textSelection(.enabled).accessibilityIdentifier("localBuild.patch")
                        Text("Manifest SHA-256 " + (plan.attempt.manifestHash ?? "missing")).font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    Text("Output: " + plan.attempt.folder).font(WorkshopType.caption).textSelection(.enabled)
                    ForEach(plan.attempt.sources.keys.sorted(), id: \.self) { name in
                        Text(name + "\nSHA-256 " + plan.attempt.sources[name]!).font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    Text("One-use approval, including failure or cancellation. Partial output remains. Each explicit new attempt has its own folder; limit 4 per variant and 64 per workspace. Reopening restores evidence only.").font(WorkshopType.caption)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.accessibilityIdentifier("localBuild.reviewContents")
            HStack {
                Button("Cancel") { worker.invalidate() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("localBuild.cancel")
                Spacer()
                Button(staging ? "Create isolated local patch" : "Approve isolated local build") { worker.approveLocalBuild(plan) }
                    .workshopPrimary().accessibilityIdentifier("localBuild.approve")
            }
        }.padding(22).frame(width: 780, height: 650)
    }
}
