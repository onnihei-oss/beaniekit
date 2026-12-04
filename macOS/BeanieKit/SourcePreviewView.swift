import SwiftUI
import BeanieKitCore

struct SourcePreviewSection: View {
    let job: SourcePatchJob
    @ObservedObject var worker: SourcePatchLibrary
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Text("Standalone SwiftUI build").font(WorkshopType.heading)
            Text("Use the name of a self-contained View with a no-argument initializer. No project packages, dependencies or custom compiler commands. External compiler plugins are not enabled.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
            TextField("View type, for example CandidateView", text: $worker.previewViewType).workshopField().disabled(worker.workPending).accessibilityIdentifier("sourceBuild.viewType." + job.id.uuidString)
            Button("Review source compilation…") { worker.reviewPreview(job.id) }.disabled(worker.workPending).accessibilityIdentifier("sourceBuild.review." + job.id.uuidString)
            ForEach(worker.previewBuilds.filter { $0.source.id == job.id }) { attempt in
                VStack(alignment: .leading, spacing: 8) {
                    Text(title(attempt.state)).font(WorkshopType.heading).accessibilityIdentifier("sourceBuild.state." + attempt.id.uuidString)
                    Text(attempt.message).font(WorkshopType.caption).textSelection(.enabled).accessibilityIdentifier("sourceBuild.message." + attempt.id.uuidString)
                    Text("View: " + attempt.viewType + " · build " + attempt.id.uuidString.prefix(8)).font(WorkshopType.caption)
                    if attempt.state == "built" {
                        Button("Verify build files") { worker.verifyPreview(attempt.id) }.disabled(worker.workPending).accessibilityIdentifier("sourceBuild.verify." + attempt.id.uuidString)
                        Text("Compiled · not launched · not applied").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.brass)
                    }
                }.padding(12).background(WorkshopTheme.canvas)
            }
            Text("Runtime preview is unavailable until its separate execution boundary is verified. A compiled app alone does not prove safety, correct UI or working behavior.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("sourceBuild.runUnavailable")
        }
    }
    private func title(_ state: String) -> String {
        switch state { case "building": return "Compiling…"; case "built": return "Preview compiled"; case "cancelled": return "Compilation cancelled"; case "interrupted": return "Compilation interrupted"; default: return "Compilation stopped" }
    }
}
struct SourcePreviewApproval: View {
    let review: SourcePreviewReview
    @ObservedObject var worker: SourcePatchLibrary
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WorkshopEyebrow(text: "SOURCE WORKER / NATIVE COMPILATION")
            ButlerActivityStrip(context: "sourceBuild")
            Text("Compile this exact SwiftUI source?").font(WorkshopType.title)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("View: " + review.attempt.viewType + " · one compile · 120 seconds").font(WorkshopType.heading)
                    Text("Installed Xcode only, direct fixed Swift compiler and SDK. Deny-default compiler sandbox: read system/Xcode and this attempt, write only private compiler cache/temp/output. Fixed compiler helpers, no network, package scripts, downloaded dependencies or arbitrary plugin executables. 1 GB monitored process-group footprint, 60 CPU seconds per child, 64 MB file limit, bounded diagnostics. Local ad-hoc App Sandbox signature; no signing identity, keychain or network lookup.").font(WorkshopType.caption)
                    Text("Proposed source").font(WorkshopType.heading)
                    Text(verbatim: review.candidate).font(WorkshopType.mono).textSelection(.enabled).accessibilityIdentifier("sourceBuild.reviewCode")
                    Text("Trusted native harness").font(WorkshopType.heading)
                    Text(verbatim: review.harness).font(WorkshopType.mono).textSelection(.enabled).accessibilityIdentifier("sourceBuild.reviewHarness")
                    Text("Source diff").font(WorkshopType.heading)
                    Text(verbatim: review.patch).font(WorkshopType.mono).textSelection(.enabled)
                    Text("Private compiler temporary files: /private/tmp/beaniekit-source-build-" + review.attempt.id.uuidString + "/tmp · retained after this attempt").font(WorkshopType.mono)
                    Text("Output: " + review.attempt.folder).font(WorkshopType.mono)
                    ForEach(review.attempt.sources.keys.sorted(), id: \.self) { name in Text(name + "\nSHA-256 " + review.attempt.sources[name]!).font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
                    Text("This approval compiles and locally signs only. It never launches the generated app, applies source or installs anything. Failures/cancellation consume approval. Partial files remain; no automatic retry. Reopening restores evidence only. Runtime execution requires a separately verified boundary and fresh approval.").font(WorkshopType.caption)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Cancel") { worker.invalidate() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("sourceBuild.cancelApproval")
                Spacer()
                Button("Approve one isolated compilation") { worker.approvePreview(review) }.workshopPrimary().accessibilityIdentifier("sourceBuild.approve")
            }
        }.padding(24).frame(width: 780, height: 680)
    }
}
