import SwiftUI
import BeanieKitCore

struct GuardianRestorePanel: View {
    @ObservedObject var library: GuardianPlanLibrary
    let copy: GuardianCopyJob
    @State private var verify: GuardianRestoreJob?
    private var reviewBinding: Binding<GuardianRestoreJob?> {
        Binding(get: { library.restoreReview?.copyID == copy.id ? library.restoreReview : nil }, set: { if $0 == nil { library.cancelRestoreReview() } })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if copy.state == .verified {
                Divider()
                Text("Restore from this local copy").font(WorkshopType.heading)
                TextField("Choose an existing, separate recovery folder", text: $library.recoveryTarget)
                    .workshopField().disabled(library.busy).accessibilityIdentifier("restores.target")
                Button("Choose recovery folder…") { if let folder = chooseDirectory() { library.recoveryTarget = folder } }.disabled(library.busy)
                Text("Preparation reads the saved copy and its receipt, without reading originals or creating recovery files. Review and approval come next. Same small-batch limits apply.").font(WorkshopType.caption)
                Button("Check copy and prepare restore review (read only)") { library.prepareRestore(copyID: copy.id) }
                    .disabled(!library.canPrepareRestore(copy)).accessibilityIdentifier("restores.prepare")
                Text("One restore attempt per copy. A failed partial restore cannot be restarted or repaired here; only existing complete bytes can be verified. Another restore needs a new copied plan.").font(WorkshopType.caption)
            }
            ForEach(library.restores.filter { $0.copyID == copy.id }) { job in
                GroupBox("Restore \(job.shortID)") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Restore state: \(job.state.rawValue)").font(WorkshopType.heading).accessibilityIdentifier("restores.state")
                        Text(job.outputPath).textSelection(.enabled)
                        Text("\(job.evidence.count) restored file hashes recorded · removal-eligible bytes: 0").accessibilityIdentifier("restores.evidence")
                        if !job.issue.isEmpty { Text(job.issue).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("restores.issue") }
                        Text(job.state == .verified ? "Restored bytes matched the saved copy and frozen SHA-256 values without original-file access. This local test grants no removal permission or server-backup guarantee." : "Restored or interrupted bytes are not verified. Existing files remain; nothing is automatically restarted.")
                        if job.canVerify {
                            Button("Verify existing restore…") { verify = job }.disabled(library.busy || library.saveFailed).accessibilityIdentifier("restores.verify")
                        }
                        ForEach(job.evidence, id: \.relativePath) { item in
                            Text("\(item.relativePath) · \(item.bytes) bytes · SHA-256 \(item.sha256)").font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                    }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
                }.accessibilityIdentifier("restores.result")
            }
        }
        .sheet(item: reviewBinding, onDismiss: { library.cancelRestoreReview() }) { job in
            VStack(alignment: .leading, spacing: 14) {
                Text("Approve one restore and verification").font(WorkshopType.title)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Read from verified local copy: \(job.details?.source.path ?? "Unavailable")")
                        Text("New recovery subfolder: \(job.outputPath)").textSelection(.enabled).accessibilityIdentifier("restores.approvalTarget")
                        Text("\(job.details?.source.files.count ?? 0) files · \(job.details?.source.files.reduce(Int64(0), { $0 + $1.bytes }) ?? 0) bytes · 45 seconds per phase")
                        Text("Reads this copy, restores into this new subfolder, then independently reads and SHA-256 checks the restored files. Originals are not read. Changed evidence or unsafe paths stop the attempt. Existing files are never overwritten. Partial files remain after failure or cancellation.")
                        ForEach(job.details?.source.files ?? [], id: \.relativePath) { item in
                            Text("\(item.relativePath) · \(item.bytes) bytes\nExpected SHA-256: \(item.sha256)").font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true)
                        }
                        Text("Approval SHA-256: \(job.specHash)").font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true)
                        Text("One attempt only. No automatic retry, repair, removal or server call. A verified local restore does not establish independent backups, retention or permission to remove originals.")
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack {
                    Button("Cancel") { library.cancelRestoreReview() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("restores.cancelApproval")
                    Spacer()
                    Button("Approve one restore and verify") { library.approveRestore(job) }.disabled(library.busy).accessibilityIdentifier("restores.approve")
                }
            }.padding(24).frame(width: 670, height: 600)
        }
        .sheet(item: $verify) { job in
            VStack(alignment: .leading, spacing: 14) {
                Text("Verify existing restore · read only").font(WorkshopType.title)
                Text("Copy: \(job.details?.source.path ?? "Unavailable")\nRecovery: \(job.outputPath)")
                Text("Reads copied and restored bytes against the frozen hashes and receipts. Does not read originals, create files, repair or restart a restore. Incomplete or changed evidence cannot pass.")
                HStack {
                    Button("Cancel") { verify = nil }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Verify existing restored bytes") { verify = nil; library.verifyRestore(id: job.id, revision: job.revision) }.accessibilityIdentifier("restores.confirmVerify")
                }
            }.padding(24).frame(width: 620)
        }
        .onDisappear { library.cancelRestoreReview() }
    }
}
