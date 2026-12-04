import SwiftUI
import BeanieKitCore

struct GuardianPlansView: View {
    @ObservedObject var library: GuardianPlanLibrary
    @State private var history = false
    @State private var review: GuardianArchivePlan?
    @State private var check: GuardianArchivePlan?
    @State private var copyReview: GuardianCopyJob?
    @State private var verifyReview: GuardianCopyJob?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Scan chosen folders, review exclusions and save an exact read-only snapshot.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Open saved plans…") { history = true }.accessibilityIdentifier("plans.history")
                    Text("\(library.plans.count) of 20 plans saved").font(WorkshopType.caption)
                    Spacer()
                    if library.busy { WorkshopSpinner(); Button("Cancel work") { library.cancel() }.accessibilityIdentifier("plans.cancelWork") }
                }
                GroupBox("Folders to inspect · explicit read-only access") {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("Source folder", text: $library.source).workshopField().accessibilityIdentifier("plans.source")
                        Button("Choose source…") { if let value = chooseDirectory() { library.source = value } }
                        Picker("Plan type", selection: $library.kind) {
                            Text("Captures · old videos").tag(GuardianPlanSnapshot.Kind.captures)
                            Text("Downloads · installers and archives").tag(GuardianPlanSnapshot.Kind.downloads)
                        }.accessibilityIdentifier("plans.kind")
                        TextField("Optional existing destination folder", text: $library.destination).workshopField().accessibilityIdentifier("plans.destination")
                        HStack {
                            Button("Choose destination…") { if let value = chooseDirectory() { library.destination = value } }
                            Button("Clear destination") { library.destination = "" }
                        }
                        Text("Scanning only inspects names and available capacity. Copying needs a separate exact approval. No folder is scanned on open.").font(WorkshopType.caption)
                    }.padding(8).disabled(library.busy)
                }
                Button("Scan selected folder (read only)") { library.scan() }
                    .workshopPrimary().disabled(!library.canScan).accessibilityIdentifier("plans.scan")
                if !library.error.isEmpty { Text(library.error).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("plans.error") }
                if !library.message.isEmpty { Text(library.message).font(WorkshopType.body).accessibilityIdentifier("plans.message") }
                if let value = library.draft {
                    snapshot(value)
                }
                Text("Removal disabled · removal-eligible bytes: 0 · reclaimed bytes: 0").font(WorkshopType.heading).accessibilityIdentifier("plans.noRemoval")
                Text("Saved previews grant no execution approval. Bounded local copy and restore each need separate review; server archive and removal remain unavailable.").font(WorkshopType.caption)
                Button("Reload saved plans") { Task { await library.load() } }.disabled(library.busy).accessibilityIdentifier("plans.reload")
            }.padding(BKLayout.pageInset)
        }.accessibilityIdentifier("plans.contents")
            .butlerSignal("guardian.savedReview", review != nil || check != nil || copyReview != nil || verifyReview != nil || library.restoreReview != nil ? .init(.waiting,"Guardian saved-plan review") : .idle)
            .sheet(isPresented: $history) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Saved archive plans").font(WorkshopType.title)
                    Text("Opening reads the local record only. Unsaved previews are replaced; saved plans remain.")
                    ScrollView {
                        if library.plans.isEmpty { Text("No saved plans yet.") }
                        ForEach(library.plans) { value in
                            VStack(alignment: .leading, spacing: 6) {
                                Text("\(value.shortID) · \(URL(fileURLWithPath: value.snapshot.source).lastPathComponent) · \(value.snapshot.candidateCount) candidates")
                                Button("Open plan \(value.shortID)") { library.open(value.id); history = false }
                                    .accessibilityIdentifier("plans.open.\(value.shortID)")
                            }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    Button("Close") { history = false }.keyboardShortcut(.cancelAction)
                }.padding(24).frame(width: 650, height: 450)
            }
            .sheet(item: $review) { value in
                VStack(alignment: .leading, spacing: 14) {
                    Text("Save this read-only plan").font(WorkshopType.title)
                    Text(value.snapshot.source).textSelection(.enabled)
                    Text("\(value.snapshot.candidateCount) candidates · \(value.snapshot.candidateBytes) proposed bytes · \(value.snapshot.entries.count) observations")
                    Text("Snapshot SHA-256: \(value.snapshotHash)").font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Text("Saves exactly the preview you reviewed. This does not approve reading folders again, copying, uploading or removal. New checks always need explicit action.")
                    HStack {
                        Button("Cancel") { review = nil }.keyboardShortcut(.cancelAction).accessibilityIdentifier("plans.cancelSave")
                        Spacer()
                        Button("Save preview only") { review = nil; library.savePreview(id: value.id, hash: value.snapshotHash) }
                            .accessibilityIdentifier("plans.confirmSave")
                    }
                }.padding(24).frame(width: 620)
            }
            .sheet(item: $check) { value in
                VStack(alignment: .leading, spacing: 14) {
                    Text("Recheck these saved folders").font(WorkshopType.title)
                    Text("Source: \(value.snapshot.source)")
                    Text("Destination: \(value.snapshot.destination.path.isEmpty ? "Not selected" : value.snapshot.destination.path)")
                    Text("Reads metadata again and saves a separate check result. The original snapshot stays unchanged. No content hashes, copy, removal or model calls.")
                    HStack {
                        Button("Cancel") { check = nil }.keyboardShortcut(.cancelAction).accessibilityIdentifier("plans.cancelCheck")
                        Spacer()
                        Button("Recheck metadata (read only)") { check = nil; library.recheck(id: value.id, revision: value.revision) }
                            .accessibilityIdentifier("plans.confirmCheck")
                    }
                }.padding(24).frame(width: 620)
            }
            .sheet(item: $copyReview, onDismiss: { library.cancelCopyReview() }) { job in
                VStack(alignment: .leading, spacing: 14) {
                    Text("Approve one local copy and verification").font(WorkshopType.title)
                    ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                    Text("Source: \(job.details?.source ?? "Unavailable")")
                    Text("New destination subfolder: \(job.outputPath)").textSelection(.enabled).accessibilityIdentifier("copies.approvalDestination")
                    Text("\(job.details?.files.count ?? 0) files · \(job.details?.files.reduce(Int64(0), { $0 + $1.bytes }) ?? 0) bytes · 45 seconds per phase")
                    Text("Reads these candidates, copies into this new subfolder, then independently reads and SHA-256 checks source and copy. Changed files, unsafe paths and conflicts stop the attempt. Nothing is overwritten. Partial files remain after failure or cancellation; no automatic retry.")
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(job.details?.files ?? [], id: \.relativePath) { file in
                                Text("\(file.relativePath) · \(file.bytes) bytes\nFrozen identity: \(file.identity.map(String.init).joined(separator: ", "))").font(WorkshopType.mono)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 150)
                    Text("Approval SHA-256: \(job.specHash)").font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true)
                    Text("Originals remain. File inactivity, server durability, restore safety and removal eligibility are not established. Removal stays disabled.")
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack {
                        Button("Cancel") { library.cancelCopyReview(); copyReview = nil }.keyboardShortcut(.cancelAction).accessibilityIdentifier("copies.cancelApproval")
                        Spacer()
                        Button("Approve one copy and verify") { copyReview = nil; library.approveCopy(job) }
                            .accessibilityIdentifier("copies.approve")
                    }
                }.padding(24).frame(width: 670, height: 620)
            }
            .sheet(item: $verifyReview) { job in
                VStack(alignment: .leading, spacing: 14) {
                    Text("Verify existing copy · read only").font(WorkshopType.title)
                    Text("Source: \(job.details?.source ?? "Unavailable")\nExisting copy: \(job.outputPath)")
                    Text("Reads the saved receipt, source and copied bytes. It creates no files, repairs nothing and never retries a copy. Missing, changed or incomplete evidence cannot pass.")
                    HStack {
                        Button("Cancel") { verifyReview = nil }.keyboardShortcut(.cancelAction)
                        Spacer()
                        Button("Verify existing bytes") { verifyReview = nil; library.verifyCopy(id: job.id, revision: job.revision) }
                            .accessibilityIdentifier("copies.confirmVerify")
                    }
                }.padding(24).frame(width: 620)
            }
            .onDisappear { library.cancelCopyReview() }
    }
    private func snapshot(_ value: GuardianArchivePlan) -> some View {
        let plan = value.snapshot
        return VStack(alignment: .leading, spacing: 12) {
            Text(value.revision == 0 ? "Unsaved preview" : "Saved plan \(value.shortID)").font(WorkshopType.title).accessibilityIdentifier("plans.identity")
            Text("\(plan.candidateCount) candidates · \(plan.candidateBytes) proposed bytes · \(plan.entries.count) observations").accessibilityIdentifier("plans.summary")
            Text(plan.complete ? "Complete metadata preview · not execution approval" : "Incomplete preview · not ready for archive planning")
                .foregroundStyle(plan.complete ? BKColor.ink2 : BKColor.state(.needsYou)).accessibilityIdentifier("plans.completeness")
            Text("Observed: \(plan.generatedAt) · minimum age \(plan.minimumAgeDays) days").font(WorkshopType.caption)
            Text(plan.clockNote).font(WorkshopType.caption).accessibilityIdentifier("plans.clockNote")
            Text("Source: \(plan.source)\nDestination: \(plan.destination.path.isEmpty ? "Not selected" : plan.destination.path)").textSelection(.enabled)
            Text("Snapshot SHA-256: \(value.snapshotHash)").font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).accessibilityIdentifier("plans.hash")
            if let checked = value.lastCheck {
                Text("Last check: \(checked.state) · \(checked.at.formatted())\n\(checked.message)").accessibilityIdentifier("plans.checkStatus")
            } else { Text("Not rechecked. Viewing a saved plan does not establish current file state.").accessibilityIdentifier("plans.checkStatus") }
            HStack {
                if value.revision == 0 {
                    Button("Review and save plan…") { review = value }
                        .accessibilityIdentifier("plans.reviewSave").disabled(library.busy || library.saveFailed || library.plans.count >= 20)
                } else {
                    Button("Recheck saved folders…") { check = value }.accessibilityIdentifier("plans.recheck").disabled(library.busy || library.saveFailed)
                    Button("Review local copy…") { copyReview = try? library.copyReview() }
                        .accessibilityIdentifier("copies.review").disabled(!library.canReviewCopy)
                }
            }
            if value.revision > 0 {
                Text("Local copy trial: 1–50 candidates, at most 16 MiB each and 64 MiB total. Destination needs twice the batch size plus 64 KiB free; resolve conflicts in a new scan. One attempt per saved plan. Full-size capture support remains future work.").font(WorkshopType.caption)
                ForEach(library.copies.filter { $0.planID == value.id }) { job in
                    GroupBox("Local copy \(job.shortID)") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Copy state: \(job.state.rawValue)").font(WorkshopType.heading).accessibilityIdentifier("copies.state")
                            Text(job.outputPath).textSelection(.enabled)
                            Text("\(job.evidence.count) file hashes recorded · removal-eligible bytes: 0").accessibilityIdentifier("copies.evidence")
                            if !job.issue.isEmpty { Text(job.issue).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("copies.issue") }
                            Text(job.state == .verified ? "Source and local copy matched SHA-256 at verification. This is not restore proof or removal approval." : "A copied or interrupted result is not verified. Originals and partial evidence remain.")
                            if job.canVerify {
                                Button("Verify existing copy…") { verifyReview = job }.disabled(library.busy || library.saveFailed).accessibilityIdentifier("copies.verify")
                            }
                            ForEach(job.evidence, id: \.relativePath) { item in
                                Text("\(item.relativePath) · \(item.bytes) bytes · SHA-256 \(item.sha256)").font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            }
                            GuardianRestorePanel(library: library, copy: job)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    }.accessibilityIdentifier("copies.result")
                }
            }
            GroupBox("Original preview limitations · not copy approval") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(plan.blockers, id: \.self) { Text($0) }
                    ForEach(plan.issues, id: \.self) { Text($0).foregroundStyle(BKColor.state(.needsYou)) }
                }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(plan.entries) { item in
                GroupBox {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.relativePath).bold().textSelection(.enabled)
                        Text("\(item.decision == "candidate" ? "Candidate for review" : "Keep / protected") · \(item.bytes) bytes")
                        Text(item.reason)
                        if let state = item.destinationState, item.decision == "candidate" { Text("Destination: \(state)").font(WorkshopType.caption) }
                    }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
                }.accessibilityIdentifier("plans.entry.\(item.relativePath)")
            }
        }
    }
}
