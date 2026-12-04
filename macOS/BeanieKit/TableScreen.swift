import SwiftUI
import BeanieKitCore

/// The table's own screen. It shares the session with the Roundtable screen through the same library, so the
/// planning question, title and saved sessions are the same ones. It lists this session's runs and shows the one picked.
struct TableScreen: View {
    @ObservedObject var library: RoundtableLibrary
    @ObservedObject var table: TableController
    @State private var showHistory = false
    @State private var pendingID: UUID?
    @State private var pendingNew = false
    @State private var confirmDiscard = false

    init(library: RoundtableLibrary) { self.library = library; table = library.table }

    private var locked: Bool { library.busy || library.liveRunning || library.tableRunning }

    private func requestOpen(_ id: UUID? = nil) {
        pendingID = id; pendingNew = id == nil
        if library.hasUnsavedChanges { confirmDiscard = true } else { finishOpen() }
    }
    private func finishOpen() {
        if pendingNew { library.newSession() }
        else if let pendingID { Task { await library.open(pendingID) } }
        showHistory = false
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Heading(title: "Table", subtitle: "Several models draft, review each other and an editor writes one answer. You approve every run first.")
                HStack {
                    Button("New session") { requestOpen() }.accessibilityIdentifier("table.newSession")
                    Button("Open saved…") { showHistory = true }.accessibilityIdentifier("table.openSaved")
                    Button("Save session") { Task { await library.save() } }
                        .workshopPrimary().accessibilityIdentifier("table.saveSession")
                    Spacer()
                    Text(library.hasUnsavedChanges ? "Unsaved changes" : (library.isSaved ? "Saved locally" : "New draft"))
                        .font(WorkshopType.caption).foregroundStyle(.secondary)
                    if library.busy { WorkshopSpinner() }
                }.disabled(locked)
                if !library.error.isEmpty { Text(library.error).foregroundStyle(.red).textSelection(.enabled) }
                TextField("Session title", text: Binding(get: { library.draft.title }, set: library.editTitle))
                    .workshopField().accessibilityLabel("Session title").disabled(locked)
                    .accessibilityIdentifier("table.sessionTitle")
                Text("Planning question").font(WorkshopType.heading)
                TextEditor(text: Binding(get: { library.draft.prompt },
                                         set: { library.editInputs(prompt: $0, mode: library.draft.mode, objective: library.draft.objective) }))
                    .font(WorkshopType.body).frame(height: 90).padding(6).accessibilityLabel("Planning question")
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.25)).allowsHitTesting(false))
                    .disabled(locked).accessibilityIdentifier("table.brief")
                TableHistoryList(table: table)
                TableSection(library: library)
                Text("Runs are stored with this session in local-data/roundtable/sessions.sqlite. Reopening a session never starts a run; each run needs your approval.")
                    .font(WorkshopType.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }.padding(28)
        }
        .accessibilityIdentifier("table.screen")
        .focusedSceneValue(\.roundtableCommands, RoundtableCommandActions(canEdit: !library.busy && !library.liveWorkPending, canCancel: library.liveRunning,
            new: { requestOpen() }, open: { showHistory = true }, save: { Task { await library.save() } }, cancel: { library.cancelLive() }))
        .task { await library.refresh() }
        .sheet(isPresented: $showHistory) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Saved sessions").font(WorkshopType.title)
                Text("Opening a session makes no model calls.").foregroundStyle(.secondary)
                if library.hasUnsavedChanges {
                    Text("Your current draft has unsaved edits. Close this list and save first to keep them.").foregroundStyle(.orange)
                }
                if library.history.isEmpty { Text("No saved sessions in this workspace.").padding(.vertical) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(library.history) { session in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(session.title).font(WorkshopType.heading)
                                    Text(session.updatedAt.formatted()).font(WorkshopType.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(library.hasUnsavedChanges ? "Open & discard edits" : "Open") {
                                    pendingID = session.id; pendingNew = false; finishOpen()
                                }.buttonStyle(.bordered)
                                    .accessibilityLabel("Open \(session.title)" + (library.hasUnsavedChanges ? " and discard edits" : ""))
                            }.padding(.vertical, 4)
                        }
                    }.padding(8)
                }.frame(maxHeight: .infinity).accessibilityIdentifier("table.sessionHistory")
                HStack {
                    Button("Refresh") { Task { await library.refresh() } }
                    Spacer(); Button("Close") { showHistory = false }.keyboardShortcut(.cancelAction)
                }
            }.padding(24).frame(width: 660, height: 430).disabled(library.busy)
        }
        .confirmationDialog("Discard unsaved changes?", isPresented: $confirmDiscard) {
            Button("Discard changes", role: .destructive) { finishOpen() }
            Button("Keep editing", role: .cancel) {}
        } message: { Text("Save your current session first if you want to keep these edits.") }
    }
}

/// "Runs in this session": newest first, one row per run. Picking a row shows that run below. Nothing here starts a run.
struct TableHistoryList: View {
    @ObservedObject var table: TableController

    static func stateWords(_ state: TableRunState) -> String {
        switch state {
        case .running, .interrupted: return "interrupted"
        case .paused: return "paused"
        case .complete: return "finished"
        case .failed: return "stopped"
        case .cancelled: return "cancelled"
        case .usageLimit: return "stopped at a usage limit"
        case .usageUnknown: return "stopped, usage unknown"
        }
    }

    private func calls(_ run: TableRun) -> String { "\(run.calls.count) call" + (run.calls.count == 1 ? "" : "s") }
    private func money(_ run: TableRun) -> String { TableMoney.text(usd: TableReceipt(run: run).openRouterUSD, rate: table.euroRate) }
    private func spokenMoney(_ run: TableRun) -> String {
        let usd = TableReceipt(run: run).openRouterUSD
        guard usd > 0 else { return "no OpenRouter cost" }
        let value = usd * (table.euroRate?.eurPerUSD ?? 1), unit = table.euroRate == nil ? "dollar" : "euro"
        if value < 1 { let cents = max(1, Int((value * 100).rounded())); return "\(cents) cent" + (cents == 1 ? "" : "s") }
        return String(format: "%.2f", value) + " " + unit + "s"
    }
    private func label(_ number: Int, _ run: TableRun) -> String {
        "Run \(number), \(Self.stateWords(run.shownState)), \(calls(run)), \(spokenMoney(run))" + (run.partiallySubstituted ? ", a seat was substituted" : "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Runs in this session").font(WorkshopType.heading).accessibilityAddTraits(.isHeader)
            if table.runs.isEmpty {
                Text("No runs yet. Convene the table below to start one.").font(WorkshopType.caption)
                    .foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("table.history.empty")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(table.runs.enumerated()).reversed(), id: \.element.runID) { index, run in
                            let selected = table.run?.runID == run.runID
                            Button { table.show(runID: run.runID) } label: {
                                HStack(spacing: 10) {
                                    Text("Run \(index + 1)").font(WorkshopType.captionStrong).frame(minWidth: 56, alignment: .leading)
                                    Text(Self.stateWords(run.shownState)).font(WorkshopType.caption).frame(minWidth: 150, alignment: .leading)
                                    Text(calls(run)).font(WorkshopType.caption).frame(minWidth: 70, alignment: .leading)
                                    Text(money(run)).font(WorkshopType.caption)
                                    if run.partiallySubstituted {
                                        Text("Substituted").font(WorkshopType.micro).foregroundStyle(TablePalette.brass)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 8).padding(.vertical, 5).contentShape(Rectangle())
                                .background(selected ? WorkshopTheme.raised : Color.clear)
                                .overlay { Rectangle().stroke(selected ? TablePalette.teal : Color.clear, lineWidth: 1).allowsHitTesting(false) }
                            }
                            .buttonStyle(.plain).disabled(table.isRunning)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(label(index + 1, run))
                            .accessibilityHint(table.isRunning ? "Unavailable while a run is in progress" : "Shows this run below")
                            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                            .accessibilityIdentifier("table.history.row.\(index + 1)")
                        }
                    }
                }.frame(maxHeight: 150)
            }
        }
        .padding(10)
        .background { PixelPanelShape().fill(WorkshopTheme.surface) }
        .overlay { PixelPanelShape().stroke(WorkshopTheme.raised, lineWidth: 1).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("table.history")
    }
}
