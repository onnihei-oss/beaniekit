import SwiftUI
import AppKit
import BeanieKitCore

@MainActor final class UIImplementationLibrary: ObservableObject {
    @Published var brief = UIWorkerContract.brief { didSet { invalidate() } }
    @Published private(set) var busy = false
    @Published private(set) var approvedWork = false
    @Published private(set) var butlerResult: ButlerSignal?
    @Published private(set) var saveFailed = false
    @Published private(set) var savingLocalVariant = false
    @Published private(set) var localVariantSaveFailed = false
    @Published private(set) var localVariantError = ""
    @Published private(set) var localBuildSaveFailed = false
    @Published private(set) var localBuilds: [UIAppearanceBuild] = []
    @Published private(set) var pendingLocalBuild: UIAppearanceBuildReview?
    @Published private(set) var openedLocalBuildID: UUID?
    var hasUnsavedResults: Bool { saveFailed || localVariantSaveFailed || localBuildSaveFailed }
    var workPending: Bool { busy || hasUnsavedResults || savingLocalVariant || acceptedVariantEditor != nil }
    @Published private(set) var pending: UIWorkerReview?
    @Published private(set) var jobs: [UIWorkerJob] = []
    @Published private(set) var error = ""
    @Published private(set) var previewJob: UIWorkerJob?
    @Published private(set) var previewSprites=false
    let root: URL
    private let service: UIImplementationService
    private let localBuildService: UIAppearanceBuildService
    private var revision = 0
    private var task: Task<Void, Never>?
    private var localVariantTask: Task<Void, Never>?
    private var unsavedLocalVariant: UIAppearanceVariant?
    private var localVariantEditors: Set<UUID> = []
    private var acceptedVariantEditor: UUID?
    private var localEditorWaiters: [CheckedContinuation<Void,Never>] = []
    init(root: URL, service: UIImplementationService? = nil, localBuildService: UIAppearanceBuildService? = nil) {
        self.root = root; self.service = service ?? UIImplementationService(root: root)
        self.localBuildService = localBuildService ?? UIAppearanceBuildService(root: root)
    }
    func invalidate() {
        revision += 1
        let id = pending?.id; pending = nil
        if let id { Task { await service.revoke(id) } }
        let localID = pendingLocalBuild?.id; pendingLocalBuild = nil
        if let localID { Task { await localBuildService.revoke(localID) } }
    }
    func load() async {
        do {
            jobs = try await service.jobs(); localBuilds = try await localBuildService.attempts()
            localBuildSaveFailed = await localBuildService.hasUnsavedResult()
            saveFailed = await service.hasUnsavedResult()
            if !hasUnsavedResults { error = "" }
        } catch {
            localBuildSaveFailed = await localBuildService.hasUnsavedResult()
            saveFailed = await service.hasUnsavedResult()
            if localBuildSaveFailed, let values = try? await localBuildService.attempts() { localBuilds = values }
            // A refresh interrupted by a cancel is not a fault; the next load shows the saved state.
            if !(error is CancellationError) { self.error = error.localizedDescription }
        }
    }
    /// Refreshes after a result without inheriting the finished task's cancellation, so a cancelled run's
    /// saved outcome is read back instead of surfacing as an error.
    private func reload() async { await Task { await self.load() }.value }
    func review(model: TeamModel, executable: String) {
        guard !workPending else { return }; invalidate(); busy = true; error = ""
        let generation = revision, question = brief
        task = Task {
            defer { busy = false; task = nil }
            do {
                let plan = try await service.prepare(brief: question, model: model, executable: executable)
                if generation == revision { pending = plan } else { await service.revoke(plan.id) }
            } catch { self.error = error.localizedDescription }
        }
    }
    func reviewBuild(_ id: UUID) {
        guard !workPending else { return }; invalidate(); busy = true; error = ""
        let generation = revision
        task = Task {
            defer { busy = false; task = nil }
            do { let plan = try await service.prepareBuild(id); if generation == revision { pending = plan } else { await service.revoke(plan.id) } }
            catch { self.error = error.localizedDescription }
        }
    }
    func approve(_ plan: UIWorkerReview) {
        guard !workPending, pending?.id == plan.id else { return }; pending = nil; busy = true; approvedWork = true; butlerResult = nil; error = ""
        task = Task {
            defer { approvedWork = false; busy = false; task = nil }
            do {
                let result: UIWorkerJob
                if plan.kind == "generate" { result = try await service.generate(plan) }
                else { result = try await service.build(plan) }
                await reload()
                butlerResult = .runOutcome(result.state, task: result.state == "awaitingBuild" ? "UI patch prepared · build needs separate approval" : result.state == "built" ? "Isolated preview built · owner review pending" : "UI worker · inspect saved result", event: result.id.uuidString + result.state)
            } catch {
                if error is CancellationError { butlerResult = .init(.cancelled, "UI worker · stopped by you", event: plan.id.uuidString + "cancelled") }
                else { self.error = error.localizedDescription + " No retry is automatic." }
                saveFailed = await service.hasUnsavedResult()
                if let values = try? await service.jobs() { jobs = values }
            }
        }
    }
    func retrySave() {
        guard !busy else { return }; busy = true
        task = Task {
            defer { busy = false; task = nil }
            do { try await service.retryPersistence(); saveFailed = false; await load() }
            catch { self.error = error.localizedDescription }
        }
    }
    func openPreview(_ id: UUID) {
        guard !workPending else { return }; invalidate(); error = ""; busy = true
        let generation = revision
        task = Task {
            defer { busy = false; task = nil }
            do {
                let job = try await service.preview(id)
                let matching=(job.rendererVersion ?? 0)>=2 && UIWorkerContract.animationAssets(version:job.rendererVersion ?? 0).allSatisfy { name in
                    guard let url=WorkshopAssets.bundle?.url(forResource:String(name.dropLast(4)),withExtension:"png"),let bytes=try? UIWorkerFiles.read(url,cap:4_194_304) else {return false}
                    return UIWorkerContract.hash(bytes)==job.sources["macOS/BeanieKit/Resources/"+name]
                }
                if generation == revision {previewSprites=matching;previewJob = job}
            }
            catch { self.error = error.localizedDescription }
        }
    }
    func closePreview() { previewJob = nil;previewSprites=false }
    func reviewLocalBuild(_ id: UUID, stage: Bool) {
        guard !workPending else { return }
        invalidate(); busy = true; error = ""
        let submitted = revision
        task = Task {
            defer { busy = false; task = nil }
            do {
                let plan = try await (stage ? localBuildService.prepareStage(id) : localBuildService.prepareBuild(id))
                if submitted == revision { pendingLocalBuild = plan } else { await localBuildService.revoke(plan.id) }
            } catch { self.error = error.localizedDescription }
        }
    }
    func approveLocalBuild(_ plan: UIAppearanceBuildReview) {
        guard !workPending, pendingLocalBuild?.id == plan.id else { return }
        pendingLocalBuild = nil; busy = true; approvedWork = true; butlerResult = nil; error = ""
        task = Task {
            defer { busy = false; approvedWork = false; task = nil }
            do {
                let result = try await localBuildService.execute(plan)
                await reload()
                butlerResult = .runOutcome(result.state, task: result.state == "awaitingBuild" ? "Local patch ready · compilation needs review" : result.state == "built" ? "Your native preview is built · visual review pending" : "Local build · inspect saved result", event: result.id.uuidString + result.state)
            } catch {
                if error is CancellationError { butlerResult = .init(.cancelled, "Local build · stopped by you", event: plan.id.uuidString + "cancelled") }
                else { self.error = error.localizedDescription }
                localBuildSaveFailed = await localBuildService.hasUnsavedResult()
                if let values = try? await localBuildService.attempts() { localBuilds = values }
            }
        }
    }
    func retryLocalBuildPersistence() {
        guard !busy else { return }; busy = true
        task = Task {
            defer { busy = false; task = nil }
            do { try await localBuildService.retryPersistence(); localBuildSaveFailed = false; await load() }
            catch { self.error = error.localizedDescription }
        }
    }
    func openLocalStandalone(_ id: UUID) {
        guard !workPending else { return }; invalidate(); busy = true; error = ""
        openedLocalBuildID = nil
        let submitted = revision
        task = Task {
            defer { busy = false; task = nil }
            do {
                let value = try await localBuildService.preview(id)
                try Task.checkCancellation()
                guard submitted == revision else { return }
                let target = root.appendingPathComponent(value.folder + "/UIWorkerPreview.app")
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.createsNewApplicationInstance = true
                configuration.allowsRunningApplicationSubstitution = false
                let application = try await NSWorkspace.shared.openApplication(at: target, configuration: configuration)
                guard application.bundleURL?.resolvingSymlinksInPath() == target.resolvingSymlinksInPath(),
                      application.executableURL?.resolvingSymlinksInPath() == target.appendingPathComponent("Contents/MacOS/UIWorkerPreview").resolvingSymlinksInPath() else {
                    throw SessionStoreError.invalid("macOS did not confirm the selected preview path. No build was retried.")
                }
                if submitted == revision, !Task.isCancelled { openedLocalBuildID = id }
            } catch { self.error = error.localizedDescription }
        }
    }
    /// Copy one owner-reviewed text snapshot; never prepares or starts a run.
    func acceptProjectBrief(_ review: ProjectAppearanceBrief, replacing expected: String) async throws {
        guard !workPending else { throw SessionStoreError.invalid("The appearance worker is busy or has an unsaved result. Keep this work open and try again later.") }
        guard brief == expected else { throw SessionStoreError.invalid("The worker brief changed. Cancel and review the replacement again.") }
        let submitted = revision
        busy = true
        defer { busy = false }
        try await review.recheck(root: root)
        try Task.checkCancellation()
        guard submitted == revision, brief == expected else { throw SessionStoreError.invalid("The worker brief changed or the handoff was cancelled. Review it again.") }
        invalidate()
        brief = review.text
        error = ""
    }
    /// The final read must still match the exact historical work link. Callers
    /// navigate only after this succeeds, preserving their editor on failure.
    func openLinkedPreview(_ reference: ProjectBuildReference) async throws {
        guard !workPending else { throw SessionStoreError.invalid("The appearance worker is busy or has an unsaved result. Keep this work open and try after it finishes.") }
        invalidate(); error = ""; busy = true
        let submitted = revision
        defer { busy = false }
        let job = try await service.preview(reference.id)
        guard reference.matches(job) else { throw SessionStoreError.invalid("The linked build changed. Its newer record cannot replace this work's reviewed evidence.") }
        let matching = (job.rendererVersion ?? 0) >= 2 && UIWorkerContract.animationAssets(version:job.rendererVersion ?? 0).allSatisfy { name in
            guard let url = WorkshopAssets.bundle?.url(forResource: String(name.dropLast(4)), withExtension: "png"), let bytes = try? UIWorkerFiles.read(url, cap: 4_194_304) else { return false }
            return UIWorkerContract.hash(bytes) == job.sources["macOS/BeanieKit/Resources/" + name]
        }
        try Task.checkCancellation()
        guard submitted == revision else { throw SessionStoreError.invalid("Preview navigation was cancelled. Review the linked evidence again.") }
        previewSprites = matching; previewJob = job
    }
    func cancel() { task?.cancel(); invalidate() }
    /// An accepted local save belongs to this cached workspace library, not the
    /// sheet task. Normal Quit waits for it; cancelling live work cannot kill it.
    func localVariantEditorOpened(_ id: UUID) { localVariantEditors.insert(id) }
    func localVariantEditorClosed(_ id: UUID) {
        localVariantEditors.remove(id)
        if acceptedVariantEditor == id {
            acceptedVariantEditor = nil
            let waiting = localEditorWaiters; localEditorWaiters = []
            for waiter in waiting { waiter.resume() }
        }
    }
    func beginLocalVariantSave(_ value: UIAppearanceVariant, editorID: UUID? = nil) throws -> Task<Void,Never> {
        guard !busy, !saveFailed, !localBuildSaveFailed, !savingLocalVariant,
              unsavedLocalVariant == nil || unsavedLocalVariant == value else {
            throw SessionStoreError.invalid("Finish or explicitly discard the previous unsaved local variant first. These edits remain here.")
        }
        try value.validate()
        if let editorID {
            guard localVariantEditors.contains(editorID) else { throw SessionStoreError.invalid("Reopen the local editor before saving. These edits remain here.") }
            acceptedVariantEditor = editorID
        }
        savingLocalVariant = true; unsavedLocalVariant = value; localVariantError = ""
        let accepted = Task {
            defer { savingLocalVariant = false; localVariantTask = nil }
            do {
                let store = RoundtableStore(root: root)
                // Reconcile an uncertain previous commit by exact immutable id/data.
                // Explicit retry never inserts a duplicate or changes a saved row.
                if let existing = try await store.uiAppearanceVariants().first(where: { $0.id == value.id }) {
                    guard existing == value else { throw SessionStoreError.invalid("A different local variant has this identity. Existing data was kept.") }
                } else { _ = try await store.saveUIAppearanceVariant(value) }
                unsavedLocalVariant = nil; localVariantSaveFailed = false
            } catch {
                localVariantSaveFailed = true
                localVariantError = error.localizedDescription + " Your local variant is retained in memory. Retry saving or explicitly discard it before quitting. No model or build will run."
            }
        }
        localVariantTask = accepted
        return accepted
    }
    func saveLocalVariant(_ value: UIAppearanceVariant) async throws {
        let accepted = try beginLocalVariantSave(value)
        await accepted.value
        if localVariantSaveFailed { throw SessionStoreError.invalid(localVariantError) }
    }
    func retryLocalVariantSave() async throws {
        guard let value = unsavedLocalVariant else { return }
        try await saveLocalVariant(value)
    }
    func discardUnsavedLocalVariant() {
        guard !savingLocalVariant else { return }
        unsavedLocalVariant = nil; localVariantSaveFailed = false; localVariantError = ""
    }
    func wait() async {
        await task?.value; await localVariantTask?.value
        // The successful sheet closes itself after publishing history. Wait for
        // that native closure too, so AppKit does not swallow a pending Quit.
        if !localVariantSaveFailed, let id = acceptedVariantEditor, localVariantEditors.contains(id) {
            await withCheckedContinuation { localEditorWaiters.append($0) }
        }
    }
}

struct UIImplementationView: View {
    @ObservedObject var worker: UIImplementationLibrary
    @State private var catalog = TeamCatalog(models: [], note: "Check model choices before reviewing a worker run.")
    @State private var modelID = ""
    @State private var checking = false
    @State private var executable = ""
    @State private var variants: [UIAppearanceVariant] = []
    @State private var variantEditor: UIAppearanceEditRequest?
    @State private var variantError = ""
    @State private var discardLocalSave = false
    private var selected: TeamModel? { catalog.models.first { $0.choiceID == modelID } }
    var body: some View {
        GroupBox("03 / UI implementation worker") {
            VStack(alignment: .leading, spacing: 14) {
                Text("One reviewed appearance patch. An isolated native preview.").font(WorkshopType.heading)
                Text("The worker chooses bounded layout, spacing, palette and Harri presentation. A fixed renderer generates SwiftUI source for one appearance file. Raw model-written code and commands are not executed.").foregroundStyle(WorkshopTheme.secondary)
                TextEditor(text: $worker.brief).font(WorkshopType.body).frame(height: 90).padding(8).scrollContentBackground(.hidden).background(WorkshopTheme.canvas).accessibilityIdentifier("worker.brief").disabled(worker.busy)
                Button(checking ? "Checking…" : "Check worker models") {
                    worker.invalidate(); checking = true
                    Task { catalog = await TeamCatalog.load(); checking = false; if let first = catalog.models.first { modelID = first.choiceID; chooseExecutable(first) } }
                }.disabled(worker.busy || checking).accessibilityIdentifier("worker.models")
                Text(catalog.note).font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                if !catalog.models.isEmpty {
                    Picker("Implementation model", selection: $modelID) { ForEach(catalog.models) { model in Text(model.provider.title + " · " + model.model).tag(model.choiceID) } }.accessibilityIdentifier("worker.model").disabled(worker.busy)
                    if selected?.provider != .ollama { TextField("Existing CLI", text: $executable).workshopField().accessibilityIdentifier("worker.executable").disabled(worker.busy) }
                    Button("Review implementation run…") { if let selected { worker.review(model: selected, executable: executable) } }
                        .workshopPrimary().disabled(worker.workPending || selected == nil || worker.brief.utf8.count > 2048).accessibilityIdentifier("worker.reviewRun")
                }
                Text("One model call · 60s deadline · 4000-byte reply limit · 200,000 reported-token admission threshold. Current calls may exceed the threshold; unknown or capped usage stops candidate creation. Local models retain their existing 256-token output/context limits. No retries, provider fallback, API-key route or automatic installation.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                if worker.busy { HStack { WorkshopSpinner(); Text("Worker active · approval is consumed"); Button("Cancel worker") { worker.cancel() }.accessibilityIdentifier("worker.cancelRun") } }
                if worker.saveFailed { Button("Save worker result") { worker.retrySave() }.disabled(worker.busy).accessibilityIdentifier("worker.retrySave") }
                if !worker.error.isEmpty { Text(worker.error).foregroundStyle(BKColor.state(.failed)).textSelection(.enabled).accessibilityIdentifier("worker.error") }
                ForEach(worker.jobs) { job in jobCard(job) }
                if !variants.isEmpty {
                    Text("YOUR LOCAL APPEARANCE VARIANTS").font(WorkshopType.heading)
                    ForEach(variants) { variant in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(variant.style.headline).font(WorkshopType.heading)
                                Text("Edited by you · no model run · current renderer preview").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                            }
                            Spacer()
                            Button("Compare local variant…") { variantEditor = UIAppearanceEditRequest(variant: variant) }
                                .disabled(worker.busy).accessibilityIdentifier("variant.open." + variant.id.uuidString)
                            Button("Review local patch…") { worker.reviewLocalBuild(variant.id, stage: true) }
                                .disabled(worker.workPending).accessibilityIdentifier("localBuild.stage." + variant.id.uuidString)
                        }.padding(12).background(WorkshopTheme.canvas)
                        ForEach(worker.localBuilds.filter { $0.variant.id == variant.id }) { attempt in
                            UILocalBuildRow(attempt: attempt, worker: worker)
                        }
                    }
                }
                if !variantError.isEmpty { Text(variantError).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("variant.historyError") }
                if worker.localVariantSaveFailed {
                    Text(worker.localVariantError).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("variant.unsavedError")
                    HStack {
                        Button("Retry local variant save") { Task { do { try await worker.retryLocalVariantSave(); await loadVariants() } catch { variantError = error.localizedDescription } } }.disabled(worker.savingLocalVariant).accessibilityIdentifier("variant.retrySave")
                        Button("Discard unsaved local variant…") { discardLocalSave = true }.disabled(worker.savingLocalVariant)
                    }
                }
                if worker.localBuildSaveFailed {
                    Button("Save local build result") { worker.retryLocalBuildPersistence() }.disabled(worker.busy).accessibilityIdentifier("localBuild.retrySave")
                }
                Button("Reload worker history") { Task { await worker.load(); await loadVariants() } }.disabled(worker.busy).accessibilityIdentifier("worker.history")
            }
        }.task { await worker.load(); await loadVariants() }.onDisappear { worker.invalidate() }
            .onChange(of: modelID) { worker.invalidate(); if let selected { chooseExecutable(selected) } }
            .onChange(of: executable) { worker.invalidate() }
            .sheet(item: Binding(get: { worker.pending }, set: { if $0 == nil { worker.invalidate() } })) { plan in UIWorkerApproval(plan: plan, worker: worker) }
            .sheet(item: Binding(get: { worker.pendingLocalBuild }, set: { if $0 == nil { worker.invalidate() } })) { plan in UILocalBuildApproval(plan: plan, worker: worker) }
            .sheet(item: Binding(get: { worker.previewJob }, set: { if $0 == nil { worker.closePreview() } })) { job in
                VStack(spacing: 0) {
                    HStack { Text("IN-APP APPEARANCE PREVIEW").font(WorkshopType.label); Spacer(); Button("Close native preview") { worker.closePreview() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("worker.closePreview") }.padding(12)
                    Text("Saved appearance · current renderer. The retained standalone app preserves the original build.").font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary).padding(.horizontal, 12).padding(.bottom, 8)
                    if (job.rendererVersion ?? 0)>=2 && !worker.previewSprites {Text("This saved artwork differs from the current app. Showing its original portrait fallback here; its standalone build remains unchanged.").font(WorkshopType.caption).foregroundStyle(BKColor.state(.needsYou)).padding(.horizontal,12)}
                    if let style = job.style { UIWorkerCandidateSurface(style: style, portrait: NSImage(contentsOf: worker.root.appendingPathComponent(job.folder + "/Butler.png"))).environment(\.butlerSpriteArtwork,worker.previewSprites).environment(\.butlerSpriteVersion,job.rendererVersion ?? 1) }
                }.frame(width: 850, height: 680)
            }
            .sheet(item: $variantEditor) { request in
                UIAppearanceVariantView(request: request,
                    discardUnsaved: { worker.discardUnsavedLocalVariant() },
                    accept: { try worker.beginLocalVariantSave($0, editorID: request.id) },
                    failure: { worker.localVariantSaveFailed ? worker.localVariantError : nil },
                    didSave: { await loadVariants() })
                    .onAppear { worker.localVariantEditorOpened(request.id) }
                    .onDisappear { worker.localVariantEditorClosed(request.id) }
            }
            .confirmationDialog("Discard the unsaved local variant from memory? Saved records remain intact.", isPresented: $discardLocalSave) {
                Button("Discard unsaved variant", role: .destructive) { worker.discardUnsavedLocalVariant() }
            }
    }
    private func jobCard(_ job: UIWorkerJob) -> some View {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack { Text("UI candidate · " + job.id.uuidString.prefix(8)).font(WorkshopType.heading); Spacer(); Text(job.state).font(WorkshopType.captionStrong).accessibilityIdentifier("worker.state.\(job.id)") }
                        Text(job.message).font(WorkshopType.caption).accessibilityIdentifier("worker.message.\(job.id)")
                        Text("\(job.model.provider.title) · requested \(job.model.model) · reported \(job.reportedModel ?? "unknown") · \(job.tokens.map { String($0) } ?? "unknown") tokens").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                        if let style = job.style { Text(style.headline).font(WorkshopType.heading) }
                        HStack {
                            if job.state == "awaitingBuild" { Button("Review patch and build…") { worker.reviewBuild(job.id) }.accessibilityIdentifier("worker.reviewBuild.\(job.id)") }
                            if job.state == "built" { Button("Open native preview") { worker.openPreview(job.id) }.accessibilityIdentifier("worker.preview.\(job.id)") }
                            if ["awaitingBuild", "built"].contains(job.state), job.style != nil {
                                Button("Adjust locally…") {
                                    do { variantEditor = try UIAppearanceEditRequest(job: job); variantError = "" }
                                    catch { variantError = error.localizedDescription }
                                }.accessibilityIdentifier("variant.edit." + job.id.uuidString)
                            }
                            Button("Show candidate folder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: worker.root.appendingPathComponent(job.folder).path) }
                        }.disabled(worker.workPending)
                        Text("Working source unchanged · owner visual review pending").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.brass)
                    }.padding(16).background(WorkshopTheme.canvas)
    }
    private func chooseExecutable(_ model: TeamModel) {
        let paths = LiveExecutables.discover(); executable = model.provider == .codex ? paths.codex : model.provider == .claude ? paths.claude : ""
    }
    private func loadVariants() async {
        do { let values = try await RoundtableStore(root: worker.root).uiAppearanceVariants(); guard !Task.isCancelled else { return }; variants = values; variantError = "" }
        catch { if !Task.isCancelled { variantError = error.localizedDescription } }
    }
}
struct UIWorkerApproval: View {
    let plan: UIWorkerReview
    @ObservedObject var worker: UIImplementationLibrary
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WorkshopEyebrow(text: plan.kind == "generate" ? "IMPLEMENTATION / ONE MODEL CALL" : "IMPLEMENTATION / ISOLATED BUILD")
            ButlerActivityStrip(context: "workerApproval")
            Text(plan.kind == "generate" ? "Approve this UI worker run?" : "Approve this exact patch build?").font(WorkshopType.title)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if plan.kind == "generate" {
                        Text(plan.job.model.provider.title + " · " + plan.job.model.model + " · 1 call · \(plan.timeout)s").font(WorkshopType.heading)
                        if plan.job.model.provider != .ollama { Text("Existing CLI: " + plan.executable).font(WorkshopType.mono).textSelection(.enabled) }
                        if let digest = plan.job.model.digest { Text("Local weights SHA-256: " + digest).font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true) }
                        Text(verbatim: plan.prompt).textSelection(.enabled).accessibilityIdentifier("worker.reviewPrompt")
                        Text("Only this prompt is sent. No source contents, notes, history or files are shared. Model output must fit the exact appearance format. This approval creates no build/preview/install permission.").font(WorkshopType.caption)
                    } else {
                        if let style = plan.job.style {
                            Text(style.headline).font(WorkshopType.heading); Text(style.subtitle)
                            Text("\(style.layout) layout · \(style.density) spacing · \(style.accent) accent · Harri \(style.butlerSize) pt").font(WorkshopType.caption)
                        }
                        Text("Compile \((plan.job.rendererVersion ?? 0)==6 ? "eight" : (plan.job.rendererVersion ?? 0)==5 ? "seven" : (plan.job.rendererVersion ?? 0)==4 ? "six" : (plan.job.rendererVersion ?? 0)>=2 ? "five" : "four") fixed sources with installed Xcode, in the candidate folder only. \((plan.job.rendererVersion ?? 0)>=2 ? "Includes the reviewed matching-arm artwork and local character controls. " : "Legacy original-portrait contract. ")120s outer deadline. No dependency downloads, Package.swift/plugins, source apply or installation. The retained standalone app preserves this build; in-app review uses the current trusted renderer.").font(WorkshopType.caption)
                        Text(verbatim: plan.patch).font(WorkshopType.mono).textSelection(.enabled).accessibilityIdentifier("worker.reviewPatch")
                        Text("Candidate manifest: " + (plan.manifestHash ?? "missing")).font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Output: " + plan.job.folder).font(WorkshopType.mono)
                    ForEach(plan.job.sources.keys.sorted(), id: \.self) { name in Text(name + "\nSHA-256 " + plan.job.sources[name]!).font(WorkshopType.mono).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
                    Text("One-use approval, including failure/cancel. Reopen restores evidence only. Partial output remains. Working app and global settings stay unchanged; no API spending route is added.").font(WorkshopType.caption)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Cancel") { worker.invalidate() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("worker.cancelApproval")
                Spacer()
                Button(plan.kind == "generate" ? "Approve one worker call" : "Approve isolated build") { worker.approve(plan) }.workshopPrimary().accessibilityIdentifier("worker.approve")
            }
        }.padding(24).frame(width: 740, height: 650)
    }
}
