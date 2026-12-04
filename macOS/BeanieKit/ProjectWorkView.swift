import SwiftUI
import BeanieKitCore

struct ProjectWorkPanel: View {
    @Environment(\.workspaceProjectID) private var projectID
    @ObservedObject var library: RoundtableLibrary
    let openRoundtable: () -> Void
    let profile: ProjectProfile
    let root: URL
    let openAppearance: (ProjectBuildReference) async throws -> Void
    let currentAppearanceBrief: () -> String
    let useAppearanceBrief: (ProjectAppearanceBrief, String) async throws -> Void
    let currentSourceDraft: () -> SourcePatchDraftSnapshot
    let useSourceBrief: (ProjectSourceBrief, SourcePatchDraftSnapshot) async throws -> Void
    @State private var records: [ProjectWork] = []
    @State private var loading = true
    @State private var error = ""
    @State private var editing: ProjectWork?
    private var store: RoundtableStore { RoundtableStore(root: root, projectID: projectID) }
    var body: some View {
        GroupBox("PROJECT WORK / DECISION TO REVIEW") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Keep a decision, acceptance checks, an isolated appearance build and your review together. Saving a work record starts no agent, build or model.").font(WorkshopType.caption)
                if loading { WorkshopSpinner("Loading saved work…") }
                if !error.isEmpty { Text(error).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("work.loadError") }
                if !loading && records.isEmpty && error.isEmpty { Text("No work records for this project yet.").foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("work.empty") }
                ForEach(records) { record in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(record.title).font(WorkshopType.heading)
                            Text(record.summary).font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                        }
                        Spacer()
                        Button("Review work…") { editing = record }.accessibilityIdentifier("work.open." + record.id.uuidString)
                    }
                }
                HStack {
                    Button("Add work record…") { editing = ProjectWork(profileID: profile.id) }.disabled(loading || !error.isEmpty || records.count >= 32).accessibilityIdentifier("work.add")
                    Button("Reload work") { Task { await load() } }.disabled(loading).accessibilityIdentifier("work.reload")
                }
            }.padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
        }.task { await load() }
            .sheet(item: $editing) { item in
                ProjectWorkEditor(library: library, openRoundtable: { editing = nil; openRoundtable() }, profile: profile, initial: item, root: root, onSaved: { _ in editing = nil; Task { await load() } }, openAppearance: { reference in try await openAppearance(reference); editing = nil }, currentAppearanceBrief: currentAppearanceBrief, useAppearanceBrief: { brief, previous in try await useAppearanceBrief(brief, previous); editing = nil }, currentSourceDraft: currentSourceDraft, useSourceBrief: { brief, previous in try await useSourceBrief(brief, previous); editing = nil })
            }
    }
    private func load() async {
        loading = true
        do { let loaded = try await store.projectWorks(profile.id); guard !Task.isCancelled else { return }; records = loaded; error = "" }
        catch { records = []; self.error = error.localizedDescription }
        loading = false
    }
}

private struct ProjectWorkEditor: View {
    @Environment(\.workspaceProjectID) private var projectID
    @ObservedObject var library: RoundtableLibrary
    let openRoundtable: () -> Void
    @State private var sourceStart: ProjectSourceStart?
    let profile: ProjectProfile
    let initial: ProjectWork
    let root: URL
    let onSaved: (ProjectWork) -> Void
    let openAppearance: (ProjectBuildReference) async throws -> Void
    let currentAppearanceBrief: () -> String
    let useAppearanceBrief: (ProjectAppearanceBrief, String) async throws -> Void
    let currentSourceDraft: () -> SourcePatchDraftSnapshot
    let useSourceBrief: (ProjectSourceBrief, SourcePatchDraftSnapshot) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ProjectWork
    @State private var busy = false
    @State private var error = ""
    @State private var importing = false
    @State private var linking = false
    @State private var discard = false
    @State private var review: ProjectWorkReview?
    @State private var checks: [UUID:String] = [:]
    @State private var operation: Task<Void,Never>?
    @State private var generation = UUID()
    @State private var appearanceHandoff: WorkAppearanceHandoff?
    @State private var sourceHandoff: WorkSourceHandoff?
    private var dirty: Bool { draft != initial }
    private var valid: Bool { (try? draft.validate(allowCriteriaEdits: true)) != nil }
    private var validationError: String? { do { try draft.validate(allowCriteriaEdits: true); return nil } catch { return error.localizedDescription } }
    init(library: RoundtableLibrary, openRoundtable: @escaping () -> Void, profile: ProjectProfile, initial: ProjectWork, root: URL, onSaved: @escaping (ProjectWork) -> Void, openAppearance: @escaping (ProjectBuildReference) async throws -> Void, currentAppearanceBrief: @escaping () -> String, useAppearanceBrief: @escaping (ProjectAppearanceBrief, String) async throws -> Void, currentSourceDraft: @escaping () -> SourcePatchDraftSnapshot, useSourceBrief: @escaping (ProjectSourceBrief, SourcePatchDraftSnapshot) async throws -> Void) {
        self.library = library; self.openRoundtable = openRoundtable
        self.profile = profile; self.initial = initial; self.root = root; self.onSaved = onSaved; self.openAppearance = openAppearance
        self.currentAppearanceBrief = currentAppearanceBrief; self.useAppearanceBrief = useAppearanceBrief
        self.currentSourceDraft = currentSourceDraft; self.useSourceBrief = useSourceBrief
        _draft = State(initialValue: initial)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WorkshopEyebrow(text: "\(profile.title.uppercased()) / WORK RECORD")
            Text(initial.revision == 0 ? "Plan a useful next step" : initial.title).font(WorkshopType.title)
            Text("Local planning and owner review. Build evidence and your judgment are separate; neither grants execution permission.").font(WorkshopType.caption)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TextField("Work title", text: $draft.title).workshopField().accessibilityIdentifier("work.title")
                    field("Intended outcome", text: $draft.outcome, id: "outcome", height: 66)
                    field("Acceptance checks", text: $draft.acceptance, id: "acceptance", height: 80)
                    Text("Title 256 bytes · outcome 1200 · acceptance 2048. Nothing is shortened automatically.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                    if let source = draft.source {
                        DisclosureGroup("Original decision, question and dissent") { Text(source.context).font(WorkshopType.caption).textSelection(.enabled).padding(.top, 8).accessibilityIdentifier("work.sourceContext") }
                        if initial.revision == 0 { Button("Clear source from work draft") { try? draft.setDraftSource(nil) } }
                    } else if initial.revision == 0 {
                        Button("Start from a saved decision…") { importing = true }.accessibilityIdentifier("work.import")
                    }
                    field("Local commentary · excluded from model requests", text: $draft.notes, id: "notes", height: 66)
                    Text(dirty ? "Unsaved changes · save before review or preview navigation" : draft.summary).font(WorkshopType.caption).foregroundStyle(WorkshopTheme.teal).accessibilityIdentifier("work.summary")
                    Button("Plan with selected source…") {
                        library.dismissLiveApproval()
                        sourceStart = ProjectSourceStart(work: draft, replacing: library.draft, unsaved: library.hasUnsavedChanges)
                    }.disabled(busy || dirty || initial.revision == 0 || library.busy || library.liveWorkPending).accessibilityIdentifier("work.sourceContext")
                    Button("Prepare UI worker brief…") { appearanceHandoff = WorkAppearanceHandoff(work: draft, previousBrief: currentAppearanceBrief()) }
                        .disabled(projectID != nil || busy || dirty || initial.revision == 0).accessibilityIdentifier("work.prepareAppearance")
                    Button("Prepare source worker task…") { sourceHandoff = WorkSourceHandoff(work: draft, destination: currentSourceDraft()) }
                        .disabled(busy || dirty || initial.revision == 0).accessibilityIdentifier("work.prepareSourceTask")
                    if projectID != nil {Text("BeanieKit appearance links stay in Earlier workspace. General project source/build evidence linking is not available yet.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.brass)}
                    GroupBox("LINKED APPEARANCE BUILDS") {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Historical evidence only. Opening this record reads no artifact files; recheck explicitly. A successful compile does not prove acceptance or installation.").font(WorkshopType.caption)
                            ForEach(draft.builds) { build in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("UI candidate \(build.id.uuidString.prefix(8)) · renderer \(build.rendererVersion)").font(WorkshopType.heading)
                                    Text(checks[build.id] ?? "Files not rechecked in this view").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("work.check." + build.id.uuidString)
                                    DisclosureGroup("Recorded identity and hashes") { Text("Job revision \(build.jobRevision)\nManifest \(build.manifestHash)\nBuild receipt \(build.buildHash)\nLinked after check: \(build.checkedAt.formatted())").font(WorkshopType.caption).textSelection(.enabled) }
                                    HStack {
                                        Button("Recheck files") { check(build, open: false) }.disabled(busy).accessibilityIdentifier("work.recheck." + build.id.uuidString)
                                        Button("View saved appearance…") { check(build, open: true) }.disabled(busy || dirty).accessibilityIdentifier("work.preview." + build.id.uuidString)
                                        Button("Remove link from draft") { draft.removeBuild(build.id) }.disabled(busy)
                                    }
                                }.padding(.vertical, 6)
                            }
                            Button("Link an existing built preview…") { linking = true }.disabled(projectID != nil || busy || draft.builds.count >= 4).accessibilityIdentifier("work.linkBuild")
                        }
                    }
                    Button("Recheck evidence and review…") { prepareReview() }
                        .disabled(busy || dirty || initial.revision == 0 || draft.builds.isEmpty || draft.assessments.count >= 16)
                        .accessibilityIdentifier("work.review")
                    ForEach(draft.assessments.reversed()) { assessment in
                        DisclosureGroup("\(assessment.verdict.title) · scope \(assessment.scopeVersion)\(assessment.id == draft.currentAssessment?.id ? " · current criteria" : " · historical")") {
                            Text("Recorded \(assessment.recordedAt.formatted())\nEvidence checked \(assessment.evidenceCheckedAt.formatted())\nReviewed title: \(assessment.title)\nOutcome: \(assessment.outcome)\nAcceptance: \(assessment.acceptance)\nReason: \(assessment.reason)\nUnresolved: \(assessment.unresolved)\nNext step: \(assessment.nextStep)\nCommentary at review: \(assessment.notes)\nBuilds: \(assessment.builds.map {String($0.id.uuidString.prefix(8))}.joined(separator:", "))")
                                .font(WorkshopType.caption).textSelection(.enabled).padding(.top, 8)
                        }.accessibilityIdentifier("work.assessment." + assessment.id.uuidString)
                    }
                }.padding(.trailing, 6)
            }.disabled(busy).accessibilityIdentifier("work.editorContents")
            if busy { WorkshopSpinner("Checking local records…") }
            if !error.isEmpty { Text(error).foregroundStyle(BKColor.state(.failed)).font(WorkshopType.caption).accessibilityIdentifier("work.error") }
            if !valid, let validationError { Text(validationError).foregroundStyle(BKColor.state(.needsYou)).font(WorkshopType.caption).accessibilityIdentifier("work.validationError") }
            HStack {
                Button("Cancel", role: .cancel) { if dirty { discard = true } else { invalidate(); dismiss() } }.disabled(busy).keyboardShortcut(.cancelAction).accessibilityIdentifier("work.cancel")
                Spacer()
                Button("Save work record") { save() }.workshopPrimary().disabled(busy || !valid || !dirty).accessibilityIdentifier("work.save")
            }
        }.padding(24).frame(width: 760, height: 660).interactiveDismissDisabled(dirty || busy)
            .onChange(of: draft) { invalidate() }
            .onDisappear { invalidate() }
            .confirmationDialog("Discard these unsaved work edits?", isPresented: $discard) { Button("Discard edits", role: .destructive) { invalidate(); dismiss() } }
            .sheet(item: $sourceStart) { start in ProjectSourceContextSheet(root: root, library: library, start: start, onCreated: openRoundtable) }
            .sheet(isPresented: $importing) {
                ProjectDecisionImportView(store: RoundtableStore(root: root, projectID: projectID), buttonTitle: "Use as work source", prefix: "work") { reference in
                    try draft.setDraftSource(reference)
                }
            }
            .sheet(isPresented: $linking) { ProjectBuildPicker(root: root) { try draft.attach($0) } }
            .sheet(item: $review, onDismiss: { invalidate() }) { item in
                ProjectWorkAssessmentView(initial: item, root: root, onSaved: onSaved)
            }
            .sheet(item: $sourceHandoff) { item in WorkSourceHandoffView(item: item, use: useSourceBrief) }
            .sheet(item: $appearanceHandoff) { item in
                WorkAppearanceHandoffView(item: item, use: useAppearanceBrief)
            }
    }
    private func field(_ label: String, text: Binding<String>, id: String, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(WorkshopType.heading)
            TextEditor(text: text).frame(height: height).padding(6).background(WorkshopTheme.surface).accessibilityIdentifier("work." + id)
        }
    }
    private func invalidate() { generation = UUID(); operation?.cancel(); operation = nil; review = nil; checks = [:] }
    private func save() {
        guard !busy else { return }; busy = true; error = ""
        operation = Task {
            defer { busy = false; operation = nil }
            do { let saved = try await RoundtableStore(root: root, projectID: projectID).saveProjectWork(draft); guard !Task.isCancelled else { return }; onSaved(saved) }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
    private func check(_ build: ProjectBuildReference, open: Bool) {
        guard !busy else { return }; busy = true; error = ""; let issued = generation
        operation = Task {
            defer { busy = false; operation = nil }
            do {
                if open { try await openAppearance(build); return }
                try await build.recheck(root: root)
                guard !Task.isCancelled, issued == generation else { return }
                checks[build.id] = "Files checked now · \(Date().formatted()) · point-in-time evidence"
            } catch { if !Task.isCancelled, issued == generation { checks[build.id] = "Evidence needs attention"; self.error = error.localizedDescription } }
        }
    }
    private func prepareReview() {
        guard !busy, !dirty else { return }; busy = true; error = ""; let issued = generation
        operation = Task {
            defer { busy = false; operation = nil }
            do { let checked = try await ProjectWorkReview.prepare(draft, root: root, projectID: projectID); guard !Task.isCancelled, issued == generation else { return }; review = checked }
            catch { if !Task.isCancelled, issued == generation { self.error = error.localizedDescription } }
        }
    }
}

private struct WorkAppearanceHandoff: Identifiable {
    let id = UUID()
    let work: ProjectWork
    let previousBrief: String
}
private struct WorkAppearanceHandoffView: View {
    let item: WorkAppearanceHandoff
    let use: (ProjectAppearanceBrief, String) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var includesReview: Bool
    @State private var busy = false
    @State private var error = ""
    @State private var operation: Task<Void, Never>?
    init(item: WorkAppearanceHandoff, use: @escaping (ProjectAppearanceBrief, String) async throws -> Void) {
        self.item = item; self.use = use
        _includesReview = State(initialValue: false)
    }
    private var prepared: ProjectAppearanceBrief? { try? ProjectAppearanceBrief(work: item.work, includesReview: includesReview) }
    private var previewText: String? { try? ProjectAppearanceBrief.previewText(work: item.work, includesReview: includesReview) }
    private var validation: String? { do { _ = try ProjectAppearanceBrief(work: item.work, includesReview: includesReview); return nil } catch { return error.localizedDescription } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WorkshopEyebrow(text: "SAVED WORK / NEXT APPEARANCE ITERATION")
            Text("Review the worker brief").font(WorkshopType.title)
            Text("Copies only the text below into Workshop’s BeanieKit appearance tool. Choose a model and approve its run separately.").font(WorkshopType.caption)
            Text("Appearance only: layout, spacing, accent, wording and Harri size. This worker cannot implement new gestures, menus or tools.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
            if item.work.currentAssessment != nil {
                Toggle("Include the owner review for these criteria", isOn: $includesReview).accessibilityIdentifier("work.handoffIncludeReview").disabled(busy)
            } else { Text("No current owner review. Earlier reviews remain excluded.").font(WorkshopType.caption) }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let previewText {
                        Text("\(previewText.utf8.count) / 2048 UTF-8 bytes").font(WorkshopType.caption).accessibilityIdentifier("work.handoffSize")
                        Text(previewText).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("work.handoffText")
                    }
                    if let validation { Text(validation).foregroundStyle(BKColor.state(.needsYou)).accessibilityIdentifier("work.handoffValidation") }
                    Text("Excluded: local commentary, original decision/question, earlier reviews, build files and model replies. The recorded owner review is historical judgment; no artifact check occurs here.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("work.handoffExclusions")
                    GroupBox("WORKER BRIEF THAT WILL BE REPLACED") { Text(item.previousBrief).textSelection(.enabled).font(WorkshopType.caption).frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("work.handoffPrevious") }
                }
            }.accessibilityIdentifier("work.handoffContents")
            Text("The copied brief is editable and is not saved until a separately approved worker run records it. Later work-record changes do not update this text. Existing pending worker approval is cleared.").font(WorkshopType.caption)
            if !error.isEmpty { Text(error).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("work.handoffError") }
            HStack {
                Button("Cancel", role: .cancel) { operation?.cancel(); dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("work.handoffCancel")
                Spacer()
                if busy { WorkshopSpinner() }
                Button("Replace worker brief") {
                    guard let prepared, !busy else { return }; busy = true; error = ""
                    operation = Task {
                        defer { busy = false; operation = nil }
                        do { try await use(prepared, item.previousBrief) }
                        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
                    }
                }.workshopPrimary().disabled(busy || prepared == nil).accessibilityIdentifier("work.handoffUse")
            }
        }.padding(24).frame(width: 720, height: 640).interactiveDismissDisabled(busy)
            .onDisappear { operation?.cancel() }
    }
}

private struct ProjectBuildPicker: View {
    @Environment(\.workspaceProjectID) private var projectID
    let root: URL
    let onAdd: (ProjectBuildReference) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var jobs: [UIWorkerJob] = []
    @State private var selected: UUID?
    @State private var busy = false
    @State private var error = ""
    @State private var operation: Task<Void,Never>?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Link an existing appearance build").font(WorkshopType.title)
            Text("Reads saved job metadata first. Your explicit check reads its manifest, receipt and bounded files. Nothing is compiled, launched or generated.").font(WorkshopType.caption)
            Picker("Built preview", selection: $selected) {
                Text("Choose an existing built preview").tag(Optional<UUID>.none)
                ForEach(jobs.filter {$0.state == "built"}) { Text("UI candidate \($0.id.uuidString.prefix(8)) · \($0.style?.headline ?? "Saved appearance")").tag(Optional($0.id)) }
            }.disabled(busy).accessibilityIdentifier("work.buildSelection")
            Text(jobs.contains {$0.state == "built"} ? "Linking preserves the exact job revision, renderer and manifest/build hashes. It does not prove this work's acceptance checks." : "No built previews yet. Use the existing Workshop’s BeanieKit appearance tool worker and its separate approvals first.").foregroundStyle(WorkshopTheme.secondary)
            if busy { WorkshopSpinner("Reading local build evidence…") }
            if !error.isEmpty { Text(error).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("work.buildError") }
            HStack {
                Button("Cancel", role: .cancel) { operation?.cancel(); dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("work.cancelBuild")
                Spacer()
                Button("Check files and link to draft") {
                    guard !busy, let selected else { return }; busy = true; error = ""
                    operation = Task {
                        defer { busy = false }
                        do { let reference = try await ProjectBuildReference.checked(selected, root: root); guard !Task.isCancelled else { return }; try onAdd(reference); dismiss() }
                        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
                    }
                }.workshopPrimary().disabled(busy || selected == nil).accessibilityIdentifier("work.confirmBuild")
            }
        }.padding(24).frame(width: 700).frame(minHeight: 340)
            .task { do { jobs = try await RoundtableStore(root: root, projectID: projectID).uiWorkerJobs() } catch { self.error = error.localizedDescription } }
            .onDisappear { operation?.cancel() }
    }
}

private struct ProjectWorkAssessmentView: View {
    @Environment(\.workspaceProjectID) private var projectID
    let initial: ProjectWorkReview
    let root: URL
    let onSaved: (ProjectWork) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var current: ProjectWorkReview?
    @State private var verdict = ProjectWorkVerdict.needsChanges
    @State private var reason = ""
    @State private var unresolved = ""
    @State private var nextStep = ""
    @State private var busy = false
    @State private var consumed = false
    @State private var error = ""
    @State private var operation: Task<Void,Never>?
    private var review: ProjectWorkReview { current ?? initial }
    private var candidate: ProjectWork? { try? review.assessed(verdict: verdict, reason: reason, unresolved: unresolved, nextStep: nextStep) }
    private var candidateError: String? {
        do { _ = try review.assessed(verdict: verdict, reason: reason, unresolved: unresolved, nextStep: nextStep); return nil }
        catch { return error.localizedDescription }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your review · scope \(review.work.scopeVersion)").font(WorkshopType.title)
            Text("Owner judgment only. The isolated build is not installed, and compilation does not prove visual or functional acceptance.").font(WorkshopType.caption)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(review.work.title).font(WorkshopType.heading)
                    Text("Outcome: \(review.work.outcome)\nAcceptance: \(review.work.acceptance)").textSelection(.enabled).accessibilityIdentifier("work.reviewCriteria")
                    Text("\(review.work.builds.count) linked build(s) rechecked: \(review.checkedAt.formatted()). Files may change later; confirmation rechecks them again.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                    Picker("Assessment", selection: $verdict) { ForEach(ProjectWorkVerdict.allCases) { Text($0.title).tag($0) } }.accessibilityIdentifier("work.verdict")
                    input("Reason", text: $reason, id: "reason")
                    input("Unresolved checks / dissent", text: $unresolved, id: "unresolved")
                    input("Next step", text: $nextStep, id: "nextStep")
                    Text("Reasons and unresolved checks allow 4 KB each; next step allows 2 KB. Your prior reviews remain historical when the scope changes.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                }
            }.disabled(busy).accessibilityIdentifier("work.reviewContents")
            if busy { WorkshopSpinner("Rechecking and saving your review…") }
            if !error.isEmpty { Text(error).foregroundStyle(BKColor.state(.failed)).font(WorkshopType.caption).accessibilityIdentifier("work.assessmentError") }
            if candidate == nil, let candidateError { Text(candidateError).foregroundStyle(BKColor.state(.needsYou)).font(WorkshopType.caption).accessibilityIdentifier("work.assessmentValidationError") }
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }.disabled(busy).keyboardShortcut(.cancelAction).accessibilityIdentifier("work.cancelAssessment")
                if consumed && !busy { Button("Recheck before retry") {
                    busy = true
                    operation = Task {
                        defer { busy = false; operation = nil }
                        do { let fresh = try await ProjectWorkReview.prepare(review.work, root: root, projectID: projectID); guard !Task.isCancelled else { return }; current = fresh; consumed = false; error = "" }
                        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
                    }
                } }
                Spacer()
                Button("Record owner review") {
                    guard !busy, !consumed, let candidate else { return }; consumed = true; busy = true; error = ""
                    operation = Task {
                        defer { busy = false; operation = nil }
                        do { let saved = try await RoundtableStore(root: root, projectID: projectID).saveProjectWork(candidate); guard !Task.isCancelled else { return }; onSaved(saved) }
                        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
                    }
                }.workshopPrimary().disabled(busy || consumed || candidate == nil).accessibilityIdentifier("work.confirmAssessment")
            }
        }.padding(24).frame(width: 740, height: 620).interactiveDismissDisabled(busy)
            .onDisappear { operation?.cancel() }
    }
    private func input(_ title: String, text: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) { Text(title).font(WorkshopType.heading); TextEditor(text: text).frame(height: 60).padding(6).background(WorkshopTheme.surface).accessibilityIdentifier("work." + id) }
    }
}
