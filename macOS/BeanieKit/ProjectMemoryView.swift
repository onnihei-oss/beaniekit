import SwiftUI
import BeanieKitCore

struct ProjectMemoryPanel: View {
    @Environment(\.workspaceProjectID) private var projectID
    let profile: ProjectProfile
    let root: URL
    @Binding var context: ProjectContext?
    @Binding var contextInvalid: Bool
    @State private var memory: ProjectMemory?
    @State private var loading = true
    @State private var error = ""
    @State private var selectionError = ""
    @State private var fields: Set<ProjectMemoryField> = []
    @State private var decisions: Set<String> = []
    @State private var editing: ProjectMemory?
    @State private var showSelection = false
    private var store: RoundtableStore { RoundtableStore(root: root, projectID: projectID) }
    var body: some View {
        GroupBox("PROJECT MEMORY") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Keep goals, decisions, assumptions and next steps here. Choose what belongs in the next session; saved memory is never shared automatically.").font(WorkshopType.caption)
                if loading { WorkshopSpinner("Loading local memory…") }
                if !error.isEmpty { Text(error).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("memory.loadError") }
                if let memory {
                    Text("Saved locally · revision \(memory.revision)").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("memory.savedRevision")
                    Button(showSelection ? "Hide context choices" : "Choose context for this session") { showSelection.toggle() }.accessibilityIdentifier("memory.selection")
                    if showSelection {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(ProjectMemoryField.allCases) { field in
                                Toggle(isOn: Binding(get: { fields.contains(field) }, set: { selected in
                                    if selected { fields.insert(field) } else { fields.remove(field) }; rebuild()
                                })) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(field.title)
                                        if !memory.text(field).isEmpty { Text(memory.text(field)).font(WorkshopType.caption).lineLimit(3).foregroundStyle(WorkshopTheme.secondary) }
                                    }
                                }.disabled(memory.text(field).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("memory.include." + field.rawValue)
                            }
                            ForEach(memory.savedDecisions) { reference in
                                Toggle(isOn: Binding(get: { decisions.contains(reference.id) }, set: { selected in
                                    if selected { decisions.insert(reference.id) } else { decisions.remove(reference.id) }; rebuild()
                                })) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(reference.decision.choice).lineLimit(3)
                                        Text("Saved decision from \(reference.sessionTitle) · original question and dissent included").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                                    }
                                }.accessibilityIdentifier("memory.includeDecision." + reference.decision.id.uuidString)
                            }
                        }.padding(.leading, 20).padding(.top, 8)
                    }
                } else if !loading && error.isEmpty {
                    Text("No saved memory for \(profile.title) yet.").foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("memory.empty")
                }
                Text(contextInvalid ? "Selected context needs attention · session review is blocked" : context.map { "Selected context: \($0.text.utf8.count) bytes · review the full question before creating a session" } ?? "No memory selected · the new question uses only your task and project profile")
                    .font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("memory.selectionSummary")
                if !selectionError.isEmpty { Text(selectionError).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("memory.selectionError") }
                HStack {
                    Button(memory == nil ? "Add project memory…" : "Edit project memory…") { editing = memory ?? ProjectMemory(profileID: profile.id) }
                        .disabled(loading || !error.isEmpty).accessibilityIdentifier("memory.edit")
                    Button("Reload memory") { Task { await load() } }.disabled(loading).accessibilityIdentifier("memory.reload")
                }
            }.padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
        }.task { await load() }
            .sheet(item: $editing) { item in
                ProjectMemoryEditor(profile: profile, initial: item, store: store) { saved in
                    memory = saved; fields = []; decisions = []; rebuild(); editing = nil
                }
            }
    }
    private func load() async {
        loading = true; context = nil; contextInvalid = false; fields = []; decisions = []; selectionError = ""
        do { let loaded = try await store.projectMemory(profile.id); guard !Task.isCancelled else { return }; memory = loaded; error = "" }
        catch { self.error = error.localizedDescription; memory = nil }
        loading = false
    }
    private func rebuild() {
        context = nil; contextInvalid = false; selectionError = ""
        guard let memory, !fields.isEmpty || !decisions.isEmpty else { return }
        do { context = try ProjectContext(memory: memory, fields: fields, decisionIDs: decisions) }
        catch { contextInvalid = true; selectionError = error.localizedDescription }
    }
}

private struct ProjectMemoryEditor: View {
    let profile: ProjectProfile
    let initial: ProjectMemory
    let store: RoundtableStore
    let onSaved: (ProjectMemory) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ProjectMemory
    @State private var busy = false
    @State private var error = ""
    @State private var importing = false
    @State private var discard = false
    init(profile: ProjectProfile, initial: ProjectMemory, store: RoundtableStore, onSaved: @escaping (ProjectMemory) -> Void) {
        self.profile = profile; self.initial = initial; self.store = store; self.onSaved = onSaved
        _draft = State(initialValue: initial)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("\(profile.title) memory").font(WorkshopType.title)
            Text("Local, owner-curated context. Keep assumptions separate from confirmed choices. Saving never runs a model or grants tool access.").font(WorkshopType.caption)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(ProjectMemoryField.allCases) { field in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(field.title).font(WorkshopType.heading)
                            TextEditor(text: Binding(get: { draft.text(field) }, set: { draft.setText($0, for: field) }))
                                .frame(height: 72).padding(6).background(WorkshopTheme.surface).accessibilityIdentifier("memory.editor." + field.rawValue)
                            if draft.text(field).utf8.count > 4096 { Text("Keep this section within 4 KB. Nothing is shortened automatically.").foregroundStyle(BKColor.state(.needsYou)).font(WorkshopType.caption) }
                        }
                    }
                    Text("Imported saved decisions").font(WorkshopType.heading)
                    ForEach(draft.savedDecisions) { reference in
                        GroupBox {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(reference.decision.choice).font(WorkshopType.heading)
                                Text("From \(reference.sessionTitle), revision \(reference.sessionRevision)").font(WorkshopType.caption)
                                DisclosureGroup("Original question, rationale and dissent") { Text(reference.context).textSelection(.enabled).font(WorkshopType.caption).padding(.top, 6) }
                                Button("Remove reference from memory draft") { draft.removeReference(reference.id) }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    Button("Add saved decision…") { importing = true }.disabled(draft.savedDecisions.count >= 8).accessibilityIdentifier("memory.import")
                    Text("Imports the chosen decision and its original question, rationale, dissent and next steps. Other notes, briefs and replies stay in their original session.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                }.padding(.trailing, 8)
            }.accessibilityIdentifier("memory.editorContents")
            if !error.isEmpty { Text(error).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier("memory.saveError") }
            HStack {
                Button("Cancel", role: .cancel) { if draft != initial { discard = true } else { dismiss() } }.keyboardShortcut(.cancelAction).accessibilityIdentifier("memory.cancel")
                Spacer()
                Button(busy ? "Saving…" : "Save memory locally") {
                    busy = true; error = ""
                    Task {
                        do { let saved = try await store.saveProjectMemory(draft); busy = false; onSaved(saved) }
                        catch { self.error = error.localizedDescription; busy = false }
                    }
                }.workshopPrimary().disabled(busy || (try? draft.validate()) == nil).accessibilityIdentifier("memory.save")
            }
        }.padding(24).frame(width: 740, height: 720).disabled(busy).interactiveDismissDisabled(draft != initial || busy)
            .confirmationDialog("Discard unsaved memory edits?", isPresented: $discard, titleVisibility: .visible) {
                Button("Discard edits", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
            .sheet(isPresented: $importing) {
                ProjectDecisionImportView(store: store) { reference in try draft.add(reference) }
            }
    }
}

struct ProjectDecisionImportView: View {
    let store: RoundtableStore
    let buttonTitle: String
    let prefix: String
    let onAdd: (ProjectDecisionReference) throws -> Void
    init(store: RoundtableStore, buttonTitle: String = "Add to memory draft", prefix: String = "memory", onAdd: @escaping (ProjectDecisionReference) throws -> Void) {
        self.store = store; self.buttonTitle = buttonTitle; self.prefix = prefix; self.onAdd = onAdd
    }
    @Environment(\.dismiss) private var dismiss
    @State private var sessions: [SessionSummary] = []
    @State private var selectedSession: UUID?
    @State private var session: RoundtableSession?
    @State private var selectedDecision: UUID?
    @State private var loading = true
    @State private var error = ""
    private var reference: ProjectDecisionReference? {
        guard let session, let selectedDecision else { return nil }
        return try? ProjectDecisionReference(session: session, decisionID: selectedDecision)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Choose a saved decision").font(WorkshopType.title)
            Text("Reads saved BeanieKit records only. The current Roundtable draft is untouched.").font(WorkshopType.caption)
            Picker("Session", selection: $selectedSession) {
                Text("Choose a saved session").tag(Optional<UUID>.none)
                ForEach(sessions) { Text($0.title).tag(Optional($0.id)) }
            }.accessibilityIdentifier(prefix + ".sourceSession")
            if let session {
                Picker("Decision", selection: $selectedDecision) {
                    Text("Choose an owner-confirmed decision").tag(Optional<UUID>.none)
                    ForEach(session.decisions ?? []) { Text($0.choice).lineLimit(1).tag(Optional($0.id)) }
                }.accessibilityIdentifier(prefix + ".sourceDecision")
                if (session.decisions ?? []).isEmpty { Text("This saved session has no confirmed decisions. Capture and save a decision in Roundtable first.").foregroundStyle(WorkshopTheme.secondary) }
            }
            if loading { WorkshopSpinner("Reading saved records…") }
            if !error.isEmpty { Text(error).foregroundStyle(BKColor.state(.failed)).accessibilityIdentifier(prefix + ".importError") }
            ScrollView { Text(reference?.context ?? "Choose a decision to review its exact original context.").textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.accessibilityIdentifier(prefix + ".importReview")
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier(prefix + ".cancelImport")
                Spacer()
                Button(buttonTitle) {
                    guard let reference else { return }
                    do { try onAdd(reference); dismiss() } catch { self.error = error.localizedDescription }
                }.workshopPrimary().disabled(loading || reference == nil).accessibilityIdentifier(prefix + ".addDecision")
            }
        }.padding(24).frame(width: 740, height: 560)
            .task { do { sessions = try await store.list(); error = "" } catch { self.error = error.localizedDescription }; loading = false }
            .task(id: selectedSession) {
                session = nil; selectedDecision = nil
                guard let selectedSession else { return }
                loading = true
                do { let saved = try await store.load(selectedSession); guard !Task.isCancelled else { return }; session = saved; error = "" }
                catch { self.error = error.localizedDescription }
                loading = false
            }
    }
}
