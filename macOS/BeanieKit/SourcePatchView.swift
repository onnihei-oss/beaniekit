import SwiftUI
import AppKit
import BeanieKitCore

struct SourcePatchDraftSnapshot {
    fileprivate let libraryID: UUID
    fileprivate let revision: Int
    fileprivate let patchReviewID: UUID?
    fileprivate let buildReviewID: UUID?
    let brief: String
    let selectedSourceSummary: String?
}

@MainActor final class SourcePatchLibrary: ObservableObject {
    @Published var brief = "Describe the change you want in the selected project file, including what should stay working." { didSet { invalidate() } }
    @Published var previewViewType = "CandidateView" { didSet { if oldValue != previewViewType { invalidate() } } }
    @Published private(set) var previewBuilds: [SourcePreviewBuild] = []
    @Published private(set) var pendingPreview: SourcePreviewReview?
    @Published private(set) var previewSaveFailed = false
    @Published private(set) var source: SelectedProjectSource?
    @Published private(set) var loadingHistory=false
    @Published private(set) var busy = false
    @Published private(set) var approvedWork = false
    @Published private(set) var saveFailed = false
    @Published private(set) var pending: SourcePatchReview?
    @Published private(set) var jobs: [SourcePatchJob] = []
    @Published private(set) var error = ""
    @Published private(set) var notice = ""
    @Published private(set) var butlerResult: ButlerSignal?
    let root: URL
    let projectID: UUID?
    let selectedFolder: URL?
    private(set) var contextEpoch=UUID()
    private(set) var contextActive=true
    private let previewService: SourcePreviewService
    private let service: SourcePatchService
    private var task: Task<Void, Never>?
    private var revision = 0
    private let draftIdentity = UUID()
    var workPending: Bool { busy || loadingHistory || saveFailed || previewSaveFailed }
    var hasUnsavedResults: Bool { saveFailed || previewSaveFailed }
    init(root: URL, service: SourcePatchService? = nil, previewService: SourcePreviewService? = nil, project: WorkspaceProject? = nil) {
        self.root=root;projectID=project?.id;selectedFolder=project.map {URL(fileURLWithPath:$0.folder)}
        self.service = service ?? SourcePatchService(root: root, projectID: project?.id)
        self.previewService = previewService ?? SourcePreviewService(root: root, projectID: project?.id)
        if let project {brief=project.sourceTask}
    }
    func suspendContext() {contextActive=false}
    func resumeContext() {contextActive=true}
    func activateContext() {contextEpoch=UUID();contextActive=true}
    func retireContext() async {
        guard !workPending else {return}
        let oldPatch=pending?.id,oldBuild=pendingPreview?.id
        contextActive=false;contextEpoch=UUID();invalidate();source=nil
        if let oldPatch {await service.revoke(oldPatch)}
        if let oldBuild {await previewService.revoke(oldBuild)}
    }
    func acceptsContext(_ epoch: UUID)->Bool {contextActive && contextEpoch==epoch}

    func invalidate() {
        revision += 1; let id = pending?.id; pending = nil
        if let id { Task { await service.revoke(id) } }
        let buildID = pendingPreview?.id; pendingPreview = nil
        if let buildID { Task { await previewService.revoke(buildID) } }
    }
    func dismissReview(_ id: UUID) {
        guard pending?.id == id || pendingPreview?.id == id else { return }
        invalidate()
    }
    func select(_ value: SelectedProjectSource) throws {
        guard contextActive, !workPending else { throw SessionStoreError.invalid("Finish or save the current source worker first.") }
        _ = try SourcePatchContract.kind(value); invalidate(); source = value; error = ""; notice = ""
    }
    func clearSource() { guard !workPending else { return }; invalidate(); source = nil }
    func report(_ message: String) { error = message }
    func projectBriefDestination() -> SourcePatchDraftSnapshot {
        SourcePatchDraftSnapshot(libraryID: draftIdentity, revision: revision, patchReviewID: pending?.id, buildReviewID: pendingPreview?.id, brief: brief,
            selectedSourceSummary: source.map { "Source.\($0.url.pathExtension.lowercased()) · \($0.byteCount) bytes · SHA-256 \($0.hash)" })
    }
    /// Reserve this cached draft, then adopt one exact reviewed text snapshot.
    /// The old file and reviews are cleared only after every final check succeeds.
    func acceptProjectBrief(_ review: ProjectSourceBrief, replacing expected: SourcePatchDraftSnapshot,
                            isCurrentWorkspace: () -> Bool) async throws {
        try Task.checkCancellation()
        guard contextActive, !workPending else { throw SessionStoreError.invalid("The source worker is busy or has an unsaved result. Keep this work open and try again later.") }
        func matches() -> Bool {
            contextActive && expected.libraryID == draftIdentity && expected.revision == revision && expected.brief == brief &&
            expected.patchReviewID == pending?.id && expected.buildReviewID == pendingPreview?.id && isCurrentWorkspace()
        }
        guard matches() else { throw SessionStoreError.invalid("The source worker draft or workspace changed. Cancel and review the replacement again.") }
        busy = true
        defer { busy = false }
        try await review.recheck(root: root, projectID: projectID)
        try Task.checkCancellation()
        guard matches(), !hasUnsavedResults, !approvedWork else { throw SessionStoreError.invalid("The source worker draft or workspace changed, or the handoff was cancelled. Review it again.") }
        invalidate()
        source = nil
        brief = review.text
        error = ""
        notice = "Task copied from saved work. Choose the original file again, then review the model run."
    }
    func load() async {
        guard contextActive,!loadingHistory else {return}
        loadingHistory=true;defer {loadingHistory=false}
        do { jobs = try await service.jobs(); saveFailed = await service.hasUnsavedResult(); previewBuilds = try await previewService.attempts(); previewSaveFailed = await previewService.hasUnsavedResult() }
        catch { saveFailed = await service.hasUnsavedResult(); previewSaveFailed = await previewService.hasUnsavedResult(); self.error = error.localizedDescription }
    }
    func review(model: TeamModel, executable: String) {
        guard contextActive, !workPending, let source else { return }; invalidate(); busy = true; error = ""; notice = ""
        let generation = revision, brief = brief
        task = Task {
            defer { busy = false; task = nil }
            do {
                let review = try await service.prepare(source: source, brief: brief, model: model, executable: executable)
                if generation == revision, !Task.isCancelled { pending = review } else { await service.revoke(review.id) }
            } catch { self.error = error.localizedDescription }
        }
    }
    func reviewStage(_ id: UUID) {
        guard contextActive, !workPending, let source else { report("Select the matching original file again before reviewing a saved proposal."); return }
        invalidate(); busy = true; error = ""; notice = ""; let generation = revision
        task = Task {
            defer { busy = false; task = nil }
            do {
                let review = try await service.prepareStage(id, source: source)
                if generation == revision, !Task.isCancelled { pending = review } else { await service.revoke(review.id) }
            } catch { self.error = error.localizedDescription }
        }
    }
    func approve(_ review: SourcePatchReview) {
        guard contextActive, !workPending, pending?.id == review.id else { return }
        pending = nil; busy = true; approvedWork = true; butlerResult = nil; error = ""; notice = ""
        task = Task {
            defer { approvedWork = false; busy = false; task = nil }
            do {
                let job = try await service.perform(review); await load()
                let phase: ButlerPhase = ["awaitingReview","staged"].contains(job.state) ? .success : job.state == "cancelled" ? .cancelled : .error
                butlerResult = .init(phase, job.state == "staged" ? "Isolated source patch saved · not applied" : "Source worker · inspect its result", event: job.id.uuidString + job.state)
            } catch { self.error = error.localizedDescription; await load() }
        }
    }
    func retrySave() {
        guard !busy else { return }; busy = true
        task = Task {
            defer { busy = false; task = nil }
            do { try await service.retryPersistence(); error = ""; await load() } catch { self.error = error.localizedDescription }
        }
    }
    func verify(_ id: UUID) {
        guard contextActive, !workPending else { return }; invalidate(); busy = true; notice = ""; error = ""
        task = Task {
            defer { busy = false; task = nil }
            do { try await service.verify(id); notice = "Saved base, candidate, diff and manifest match this proposal at this check. This verifies source bytes only. Compilation evidence is recorded separately; the original source is unapplied." }
            catch { self.error = error.localizedDescription }
        }
    }
    func reviewPreview(_ id: UUID) {
        guard contextActive, !workPending else { return }; invalidate(); busy = true; error = ""; notice = ""
        let generation = revision, viewType = previewViewType
        task = Task {
            defer { busy = false; task = nil }
            do { let review = try await previewService.prepare(id, viewType: viewType); if generation == revision, !Task.isCancelled { pendingPreview = review } else { await previewService.revoke(review.id) } }
            catch { self.error = error.localizedDescription }
        }
    }
    func approvePreview(_ review: SourcePreviewReview) {
        guard contextActive, !workPending, pendingPreview?.id == review.id else { return }
        pendingPreview = nil; busy = true; approvedWork = true; butlerResult = nil; error = ""; notice = ""
        task = Task {
            defer { approvedWork = false; busy = false; task = nil }
            do {
                let result = try await previewService.compile(review); await load()
                butlerResult = .init(result.state == "built" ? .success : result.state == "cancelled" ? .cancelled : .error, "Source compilation · inspect its result", event: result.id.uuidString + result.state)
            } catch { self.error = error.localizedDescription; await load() }
        }
    }
    func retryPreviewSave() {
        guard !busy else { return }; busy = true
        task = Task {
            defer { busy = false; task = nil }
            do { try await previewService.retryPersistence(); error = ""; await load() } catch { self.error = error.localizedDescription }
        }
    }
    func verifyPreview(_ id: UUID) {
        guard contextActive, !workPending else { return }; invalidate(); busy = true; notice = ""; error = ""
        task = Task {
            defer { busy = false; task = nil }
            do { try await previewService.verify(id); notice = "Saved compiler inputs, binary and logs match the build receipt at this check. The generated app has not been launched or applied." }
            catch { self.error = error.localizedDescription }
        }
    }
    func cancel() { task?.cancel(); invalidate() }
    func wait() async { await task?.value }
}

private enum SourceWorkerReview: Identifiable {
    case patch(SourcePatchReview), compile(SourcePreviewReview)
    var id: UUID { switch self { case .patch(let value): value.id; case .compile(let value): value.id } }
}

struct SourcePatchView: View {
    @ObservedObject var worker: SourcePatchLibrary
    @State private var catalog = TeamCatalog(models: [], note: "Choose an existing subscription model for one small source proposal.")
    @State private var modelID = ""
    @State private var executable = ""
    @State private var checking = false
    @State private var choosing = false
    @State private var picker: NSOpenPanel?
    @State private var access = ProjectSourceAccess()
    @State private var readTask: Task<Void,Never>?
    private var models: [TeamModel] { catalog.models.filter { $0.provider != .ollama } }
    private var selected: TeamModel? { models.first { $0.choiceID == modelID } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Turn one selected source file into a proposed code change. Review the exact request, then the diff. Save a separate copy when you are ready.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary).fixedSize(horizontal: false, vertical: true)
                input
                if worker.busy { HStack { WorkshopSpinner(); Text(worker.approvedWork ? "Approved action in progress" : "Checking local evidence"); Button("Stop worker") { worker.cancel() }.accessibilityIdentifier("patch.stop") } }
                if worker.previewSaveFailed { Button("Save source build result") { worker.retryPreviewSave() }.disabled(worker.busy).accessibilityIdentifier("sourceBuild.retrySave") }
                if worker.saveFailed { Button("Save source worker result") { worker.retrySave() }.disabled(worker.busy).accessibilityIdentifier("patch.retrySave") }
                if !worker.error.isEmpty { Text(worker.error).foregroundStyle(BKColor.state(.failed)).textSelection(.enabled).accessibilityIdentifier("patch.error") }
                if !worker.notice.isEmpty { Text(worker.notice).foregroundStyle(WorkshopTheme.teal).textSelection(.enabled).accessibilityIdentifier("patch.notice") }
                ForEach(worker.jobs) { job in SourcePatchCard(job: job, worker: worker) }
                Button("Reload source history") { Task { await worker.load() } }.disabled(worker.busy).accessibilityIdentifier("patch.history")
                Text("Standalone SwiftUI compilation has its own review. Running generated code still needs a verified runtime boundary and remains unavailable here. Source files are never applied or installed.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
            }.bkPageContent().frame(maxWidth: .infinity, alignment: .leading)
        }.accessibilityIdentifier("patch.contents")
            .task { access.activate(); await worker.load() }
            .onDisappear { access.close(); picker?.cancel(nil); picker = nil; readTask?.cancel(); readTask = nil; worker.invalidate() }
            .onChange(of: modelID) { worker.invalidate(); if let selected { let paths = LiveExecutables.discover(); executable = selected.provider == .codex ? paths.codex : paths.claude } }
            .onChange(of: executable) { worker.invalidate() }
            .sheet(item: reviewBinding) { review in
                switch review {
                case .patch(let value): SourcePatchApproval(review: value, worker: worker)
                case .compile(let value): SourcePreviewApproval(review: value, worker: worker)
                }
            }
    }
    private var reviewBinding: Binding<SourceWorkerReview?> {
        let shown: SourceWorkerReview?
        if let review = worker.pending { shown = .patch(review) }
        else if let review = worker.pendingPreview { shown = .compile(review) }
        else { shown = nil }
        // A late dismissal belongs only to the review this binding presented.
        // It must not revoke a newer approval or invalidate its preparation.
        return Binding(get: { shown }, set: { if $0 == nil, let shown { worker.dismissReview(shown.id) } })
    }
    private var input: some View {
        GroupBox("01 / Choose the work") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Button(choosing ? "Reading…" : "Choose source file…") { choose() }.disabled(worker.workPending || choosing).accessibilityIdentifier("patch.choose")
                    if worker.source != nil { Button("Clear selection") { worker.clearSource() }.disabled(worker.workPending || choosing) }
                }
                if let source = worker.source {
                    Text("Source.\(source.url.pathExtension.lowercased()) · \(source.byteCount) bytes · SHA-256 \(source.hash)").font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).accessibilityIdentifier("patch.selected")
                }
                Text("Up to 16 KB, one UTF-8 file. The full selected text and task are shared with your chosen model only after approval and kept in local history. Automatic path metadata is excluded; paths or secrets inside your source are still included. Choose only content you intend to share.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                TextEditor(text: $worker.brief).font(WorkshopType.body).frame(height: 80).padding(6).scrollContentBackground(.hidden).background(WorkshopTheme.canvas).disabled(worker.workPending).accessibilityIdentifier("patch.brief")
                Button(checking ? "Checking…" : "Check source worker models") {
                    worker.invalidate(); checking = true
                    Task { let result = await TeamCatalog.load(); guard !Task.isCancelled else { return }; catalog = result; checking = false; modelID = models.first?.choiceID ?? "" }
                }.disabled(worker.workPending || checking || choosing).accessibilityIdentifier("patch.models")
                Text(catalog.note).font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                if !models.isEmpty {
                    Picker("Source model", selection: $modelID) { ForEach(models) { model in Text(model.provider.title + " · " + model.model).tag(model.choiceID) } }.disabled(worker.workPending).accessibilityIdentifier("patch.model")
                    TextField("Existing CLI", text: $executable).workshopField().disabled(worker.workPending).accessibilityIdentifier("patch.executable")
                }
                Button("Review source worker run…") { if let selected { worker.review(model: selected, executable: executable) } }
                    .workshopPrimary().disabled(worker.workPending || choosing || selected == nil || worker.source == nil || worker.brief.utf8.count > 2048).accessibilityIdentifier("patch.reviewRun")
                Text("One call · 60 seconds · reply up to 4000 bytes · 200,000 reported-token admission threshold. A call can exceed that threshold; unknown/capped usage stops patch preparation. Existing Claude/Codex login only. No retry, fallback or API-key route. Local source generation is not enabled yet.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func choose() {
        guard let ticket = access.beginSelection() else { return }; worker.invalidate()
        let panel = NSOpenPanel(); panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.allowsMultipleSelection = false; panel.resolvesAliases = false; panel.directoryURL = worker.root
        panel.message = "Choose one source file up to 16 KB. Review its full text before sharing with a model. The original will not be changed."
        picker = panel; choosing = true
        let contextEpoch=worker.contextEpoch
        panel.directoryURL=worker.selectedFolder ?? worker.root
        panel.begin { response in
            guard worker.acceptsContext(contextEpoch), access.accepts(ticket) else {
                access.cancelSelection(ticket)
                if picker === panel {picker=nil;choosing=false}
                return
            }; picker = nil
            guard response == .OK, let url = panel.url else { access.cancelSelection(ticket); choosing = false; return }
            readTask = Task {
                defer { choosing = false; readTask = nil }
                do { let source = try await access.finish(ticket, url: url); try Task.checkCancellation(); guard worker.acceptsContext(contextEpoch) else {return}; try worker.select(source) }
                catch { if !Task.isCancelled { worker.report(error.localizedDescription) } }
            }
        }
    }
}

private struct SourcePatchCard: View {
    let job: SourcePatchJob
    @ObservedObject var worker: SourcePatchLibrary
    @State private var expanded = false
    var body: some View {
        GroupBox("02 / Source proposal · " + job.id.uuidString.prefix(8)) {
            VStack(alignment: .leading, spacing: 10) {
                Text(job.state).font(WorkshopType.heading).accessibilityIdentifier("patch.state." + job.id.uuidString)
                Text(job.state == "staged" ? "Isolated source proposal saved. Original untouched. Separate compilation results, if any, appear below." : job.message).font(WorkshopType.caption).accessibilityIdentifier("patch.message." + job.id.uuidString)
                Text("\(job.model.provider.title) · requested \(job.model.model) · reported \(job.reportedModel ?? "unknown") · \(job.tokens.map(String.init) ?? "unknown") reported tokens").font(WorkshopType.caption)
                Text(job.brief).font(WorkshopType.caption)
                if let proposal = job.proposal, let diff = try? proposal.patch(base: job.base, kind: job.kind) {
                    Text(proposal.summary).font(WorkshopType.heading)
                    DisclosureGroup("Inspect proposed code diff", isExpanded: $expanded) { Text(verbatim: diff).font(WorkshopType.mono).textSelection(.enabled).accessibilityIdentifier("patch.diff." + job.id.uuidString) }.accessibilityIdentifier("patch.expand." + job.id.uuidString)
                }
                if job.state == "awaitingReview" { Button("Review isolated patch save…") { worker.reviewStage(job.id) }.disabled(worker.workPending).accessibilityIdentifier("patch.reviewStage." + job.id.uuidString) }
                if job.state == "staged" {
                    Text("Saved in " + job.folder).font(WorkshopType.mono).textSelection(.enabled)
                    Text("Manifest SHA-256 " + (job.manifestHash ?? "missing")).font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Button("Verify saved patch") { worker.verify(job.id) }.disabled(worker.workPending).accessibilityIdentifier("patch.verify." + job.id.uuidString)
                }
                if job.state == "staged", job.kind == "swift" { SourcePreviewSection(job: job, worker: worker) }
                Text("Source proposal · not applied; build evidence is recorded separately").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.brass)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
private struct SourcePatchApproval: View {
    let review: SourcePatchReview
    @ObservedObject var worker: SourcePatchLibrary
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WorkshopEyebrow(text: review.action == "generate" ? "SOURCE WORKER / ONE MODEL CALL" : "SOURCE WORKER / ISOLATED COPY")
            ButlerActivityStrip(context: "sourcePatch")
            Text(review.action == "generate" ? "Approve this source request?" : "Save this exact source patch?").font(WorkshopType.title)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if review.action == "generate" {
                        Text(review.job.model.provider.title + " · " + review.job.model.model + " · one call · \(review.timeout)s").font(WorkshopType.heading)
                        Text("Existing CLI: " + review.executable).font(WorkshopType.mono).textSelection(.enabled)
                        Text(verbatim: review.prompt).font(WorkshopType.mono).textSelection(.enabled).accessibilityIdentifier("patch.reviewPrompt")
                        Text("This entire prompt, including full source, is shared. Existing login; tools disabled. 4000-byte reply; known reported usage at most 200,000 for admission. These limits cannot guarantee the current call's account usage. No automatic retry or API spending route.").font(WorkshopType.caption)
                    } else {
                        Text(review.job.proposal?.summary ?? "").font(WorkshopType.heading)
                        Text(verbatim: review.patch).font(WorkshopType.mono).textSelection(.enabled).accessibilityIdentifier("patch.reviewDiff")
                        Text("Save base.\(review.job.kind), candidate.\(review.job.kind), change.patch and a hash manifest in \(review.job.folder). Non-overwriting, local data only. Original unchanged. No compiler, scripts, build hooks, preview launch or source apply.").font(WorkshopType.caption)
                    }
                    Text("Base SHA-256: " + review.job.baseHash).font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Text("One-use approval, consumed on failure or cancellation. Saved history restores no approval. Reopening requires selecting the matching original again before a fresh patch-save review.").font(WorkshopType.caption)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Cancel") { worker.invalidate() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("patch.cancelApproval")
                Spacer()
                Button(review.action == "generate" ? "Approve one source call" : "Approve isolated patch save") { worker.approve(review) }.workshopPrimary().accessibilityIdentifier("patch.approve")
            }
        }.padding(24).frame(width: 760, height: 660)
    }
}

struct SourcePatchGlobalStop: View {
    @ObservedObject var worker: SourcePatchLibrary
    var body: some View {
        if worker.approvedWork {
            Button("Stop source worker", systemImage: "stop.circle") { worker.cancel() }
                .help("Stop the current source worker, including after navigating elsewhere")
                .accessibilityIdentifier("patch.globalStop")
        }
    }
}
