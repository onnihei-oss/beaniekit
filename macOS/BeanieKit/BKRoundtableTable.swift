import SwiftUI
import BeanieKitCore

// The Roundtable "Table" view in the Workbench design (bk2 S5). It drives the existing `TableController` and
// `RoundtableLibrary`: no engine change, the same approval sheet and pause sheet, the same ids, the same saved data.
// Nothing here starts a run except the owner pressing Convene and then approving the plan in the sheet.

/// A checkbox drawn as a square with words; the state is in the accessibility value as well as the glyph.
struct BKCheckStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { BKCheckFace(configuration: configuration) }
}
private struct BKCheckFace: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.isEnabled) private var enabled
    @FocusState private var focused: Bool
    @State private var hover = false
    var body: some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: BKSpace.s6) {
                Canvas { context, size in
                    let r = CGRect(origin: .zero, size: size)
                    context.stroke(Path(r.insetBy(dx: 1, dy: 1)), with: .color(enabled ? BKColor.control : BKColor.line), lineWidth: 2)
                    if configuration.isOn { context.fill(Path(r.insetBy(dx: 4, dy: 4)), with: .color(enabled ? BKColor.ink : BKColor.mute), style: FillStyle(antialiased: false)) }
                }.frame(width: 14, height: 14).accessibilityHidden(true)
                configuration.label.font(BKType.body(BKSize.smallLarge)).foregroundStyle(enabled ? (hover ? BKColor.ink : BKColor.ink2) : BKColor.mute)
            }
            .padding(.vertical, BKSpace.s2).contentShape(Rectangle()).bkFocusRing(focused)
        }
        .buttonStyle(.plain).focusEffectDisabled().focused($focused).onHover { hover = $0 }
        .accessibilityValue(configuration.isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

struct BKTableView: View {
    @ObservedObject var library: RoundtableLibrary
    @ObservedObject var table: TableController
    @Environment(\.bkSizeClass) private var sizeClass
    @State private var showHistory = false
    @State private var pendingID: UUID?
    @State private var pendingNew = false
    @State private var confirmDiscard = false
    @State private var showPreflight = false
    @State private var showPause = true
    @State private var showSave = false
    @State private var saveName = ""
    @State private var showLog = false
    @State private var showConnect = false
    @State private var showPanel = false
    /// Whether the main column has content below its visible bottom edge, for the static "more below" cue.
    @State private var moreBelow = false
    /// The code context being chosen or reviewed (its sheet), kept while the view lives so "Review…" reopens it.
    @StateObject private var codeModel = TableCodeContextModel()

    init(library: RoundtableLibrary) { self.library = library; table = library.table }

    private var locked: Bool { library.busy || library.liveRunning || library.tableRunning }
    private var briefEmpty: Bool { library.draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var libraryBusy: Bool { library.busy || library.liveRunning }
    private var conveneBlocker: String? {
        if table.isRunning { return "A run is in progress." }
        if libraryBusy { return "The session is busy." }
        if briefEmpty { return "Type the planning question first." }
        return table.problem
    }
    private var rows: [RoundtableStageRow] {
        RoundtableStageRow.rows(run: table.run, setup: table.run?.setup ?? table.setup, live: table.isRunning)
    }
    private var panelInline: Bool { sizeClass == .regular }
    /// The large board only where the scroll pane is tall enough to show all of it; otherwise the compact one.
    private var boardScale: BKBoardScale { sizeClass != .compact && scrollHeight >= 600 ? .large : .compact }
    private static let resultAnchor = "table.resultAnchor"
    private static let scrollSpace = "table.scrollSpace"
    @State private var scrollEnd: CGFloat = 0
    @State private var scrollHeight: CGFloat = 0
    /// Content continues below when its last row ends more than a point past the visible bottom edge.
    private func updateMoreBelow() {
        let below = scrollHeight > 0 && scrollEnd > scrollHeight + 1
        if below != moreBelow { moreBelow = below }
    }
    private func euro(_ usd: Double) -> String { TableMoney.text(usd: usd, rate: table.euroRate) }
    private func resumable(_ run: TableRun) -> Bool {
        !table.isRunning && !table.viewingOlderRun && (run.state == .paused && run.pause == nil || [.interrupted, .usageLimit, .usageUnknown, .failed].contains(run.shownState))
    }

    // MARK: Session

    private func requestOpen(_ id: UUID? = nil) {
        pendingID = id; pendingNew = id == nil
        if library.hasUnsavedChanges { confirmDiscard = true } else { finishOpen() }
    }
    private func finishOpen() {
        if pendingNew { library.newSession() }
        else if let pendingID { Task { await library.open(pendingID) } }
        showHistory = false
    }

    // MARK: Body

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                // Fixed above the scroll: the session keys, the run controls (Pause, Cancel, Resume) and the stage bar
                // stay reachable however far the page is scrolled.
                VStack(alignment: .leading, spacing: BKSpace.s6) {
                    sessionBar
                    // Always drawn at one height, so the board below does not jump when a run starts, pauses or ends.
                    if let run = table.run { runStrip(run, proxy: proxy) } else { emptyStrip }
                    BKRoundtableStageBar(rows: rows)
                }
                .padding(.horizontal, BKSpace.s20).padding(.vertical, BKSpace.s6)
                .overlay(alignment: .bottom) { Rectangle().fill(BKColor.line).frame(height: 1) }
                content
            }
        }
        .focusedSceneValue(\.roundtableCommands, RoundtableCommandActions(canEdit: !library.busy && !library.liveWorkPending, canCancel: library.liveRunning,
            new: { requestOpen() }, open: { showHistory = true }, save: { Task { await library.save() } }, cancel: { library.cancelLive() }))
        .task { await library.refresh() }
        .task(id: library.draft.id) { await table.sessionChanged(library: library) }
        .onChange(of: library.draft.prompt) { table.briefChanged() }
        // A new session forgets the code context; the sheet's own copy goes with it.
        .onChange(of: table.codeContext == nil) { _, none in if none { codeModel.forget() } }
        .onChange(of: table.run?.state) { _, state in if state == .paused { showPause = true } }
        .sheet(isPresented: Binding(get: { table.pendingPlan != nil }, set: { if !$0 { table.dismissApproval() } })) {
            if let plan = table.pendingPlan { TableApprovalSheet(table: table, plan: plan).bkSheetChrome(true) }
        }
        .sheet(isPresented: Binding(get: { table.run?.state == .paused && table.run?.pause != nil && showPause && !table.viewingOlderRun }, set: { if !$0 { showPause = false } })) {
            if let run = table.run { TablePauseSheet(table: table, run: run, dismiss: { showPause = false }).bkSheetChrome(true) }
        }
        .sheet(isPresented: $showHistory) { historySheet }
        .sheet(isPresented: Binding(get: { codeModel.presented }, set: { if !$0 { codeModel.close() } })) {
            TableCodeContextSheet(table: table, model: codeModel, question: library.draft.prompt).bkSheetChrome(true)
        }
        .confirmationDialog("Discard unsaved changes?", isPresented: $confirmDiscard) {
            Button("Discard changes", role: .destructive) { finishOpen() }
            Button("Keep editing", role: .cancel) {}
        } message: { Text("Save your current session first if you want to keep these edits.") }
    }

    private var content: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: BKSpace.s16) {
                        // The table is the hero (owner, 2026-11-29): it comes first, then the session title and the setup,
                        // then the run's notes and log. The question and Convene sit in the composer pinned under the scroll.
                        BKRoundtableBoard(table: table, rows: rows, scale: boardScale)
                        titleField
                        setupControls
                        stageArea
                        if let error = table.error { TableFailureView(text: TableFailureText.forMessage(error), color: BKColor.state(.failed), id: "table.error") }
                        if let setup = table.setup, setup.allSeats.contains(where: { table.isChinaHosted($0) }) {
                            Text(TablePreflight.chinaLine).font(BKType.small).foregroundStyle(BKColor.ink2).accessibilityIdentifier("table.china")
                        }
                        if let run = table.run, run.edit != nil, run.state == .complete || run.state == .paused {
                            BKRoundtableResult(table: table, library: library, run: run).id(Self.resultAnchor)
                        }
                        Text("Each run is saved with this session. Reopening a session never starts a run; each run needs your approval.")
                            .font(BKType.small).foregroundStyle(BKColor.mute).textSelection(.enabled)
                            .help("Saved in local-data/roundtable/sessions.sqlite in the BeanieKit folder.")
                            // The end of the content, measured in the scroll's own space for the "more below" cue.
                            .background(alignment: .bottom) {
                                GeometryReader { end in
                                    Color.clear.preference(key: BKTableScrollEnd.self, value: end.frame(in: .named(Self.scrollSpace)).maxY)
                                }
                            }
                    }
                    .padding(.horizontal, BKSpace.s20).padding(.top, BKSpace.s12).padding(.bottom, BKSpace.s20)
                    // Extra room under the last row so it scrolls fully into view above the pane's edge and the dock.
                    .padding(.bottom, BKSpace.s20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                // On the scroll itself, so the cue under it keeps its own identifier.
                .accessibilityIdentifier("table.screen")
                .coordinateSpace(name: Self.scrollSpace)
                .background { GeometryReader { pane in Color.clear.preference(key: BKTableScrollHeight.self, value: pane.size.height) } }
                .onPreferenceChange(BKTableScrollEnd.self) { scrollEnd = $0; updateMoreBelow() }
                .onPreferenceChange(BKTableScrollHeight.self) { scrollHeight = $0; updateMoreBelow() }
                composer
            }
            if panelInline {
                Rectangle().fill(BKColor.line).frame(width: 1)
                BKRoundtablePanel(table: table).frame(width: BKLayout.resultPanel).background(BKColor.rail)
            }
        }
        .overlay {
            if !panelInline && showPanel {
                ZStack(alignment: .trailing) {
                    // A scrim behind the panel, so the page under it does not show through half-covered.
                    BKColor.ground.opacity(0.9).contentShape(Rectangle()).onTapGesture { showPanel = false }
                        .accessibilityHidden(true)
                    HStack(spacing: 0) {
                        Rectangle().fill(BKColor.control).frame(width: 1)
                        VStack(spacing: 0) {
                            HStack {
                                Text("Result panel").font(BKType.bold(BKSize.body)).foregroundStyle(BKColor.ink)
                                Spacer()
                                Button("Close") { showPanel = false }.bkKey(.small).keyboardShortcut(.cancelAction)
                                    .accessibilityLabel("Close the result panel").accessibilityIdentifier("bk.roundtable.panelClose")
                            }
                            .padding(.horizontal, BKSpace.s16).padding(.vertical, BKSpace.s8)
                            Rectangle().fill(BKColor.line).frame(height: 1)
                            BKRoundtablePanel(table: table)
                        }
                        .frame(width: BKLayout.resultPanel).background(BKColor.rail)
                    }
                }
            }
        }
    }

    // MARK: Session bar and question

    private var sessionBar: some View {
        HStack(spacing: BKSpace.s10) {
            Group {
                Button("New session") { requestOpen() }.bkKey(.secondary).accessibilityIdentifier("table.newSession")
                Button("Open saved…") { showHistory = true }.bkKey(.secondary).accessibilityIdentifier("table.openSaved")
                Button("Save session") { Task { await library.save() } }.bkKey(.secondary).accessibilityIdentifier("table.saveSession")
            }.disabled(locked)
            if table.isFixture {
                Text("Fixture mode: no models are called")
                    .font(BKType.small).foregroundStyle(BKColor.ink2).lineLimit(1)
                    .padding(.horizontal, BKSpace.s8).padding(.vertical, BKSpace.s4)
                    .overlay { Rectangle().strokeBorder(BKColor.control, lineWidth: 1) }
                    .accessibilityIdentifier("table.fixtureBanner")
            }
            Spacer(minLength: BKSpace.s8)
            Text(library.hasUnsavedChanges ? "Unsaved changes" : (library.isSaved ? "Saved locally" : "New draft"))
                .font(BKType.small).foregroundStyle(BKColor.ink2).lineLimit(1)
            if library.busy { BKLoadingLine(text: "Working") }
            if !panelInline {
                Button(showPanel ? "Hide result panel" : "Show result panel") { showPanel.toggle() }
                    .bkKey(.small).accessibilityIdentifier("bk.roundtable.panelKey")
                    .accessibilityHint("Claims, budget or receipt, and run history")
            }
        }
    }

    private var titleField: some View {
        VStack(alignment: .leading, spacing: BKSpace.s6) {
            if !library.error.isEmpty { Text(library.error).font(BKType.body()).foregroundStyle(BKColor.state(.failed)).textSelection(.enabled) }
            BKInset {
                TextField("Session title", text: Binding(get: { library.draft.title }, set: library.editTitle))
                    .textFieldStyle(.plain).font(BKType.body()).foregroundStyle(BKColor.ink)
                    .accessibilityLabel("Session title").accessibilityIdentifier("table.sessionTitle")
                    .padding(.horizontal, BKSpace.s10).padding(.vertical, BKSpace.s8)
            }
            .disabled(locked)
        }
    }

    /// The question with Convene and Suggest beside it, pinned under the scroll so they stay in view under the table.
    /// The "more below" cue shares the label row, so it costs no height of its own.
    private var composer: some View {
        VStack(alignment: .leading, spacing: BKSpace.s6) {
            HStack(spacing: BKSpace.s8) {
                BKSectionLabel(text: "The question")
                Spacer(minLength: BKSpace.s8)
                if moreBelow { BKMoreBelowCue() }
            }
            HStack(alignment: .top, spacing: BKSpace.s12) {
                BKInset {
                    TextEditor(text: Binding(get: { library.draft.prompt },
                                             set: { library.editInputs(prompt: $0, mode: library.draft.mode, objective: library.draft.objective) }))
                        .font(BKType.question).foregroundStyle(BKColor.ink).scrollContentBackground(.hidden)
                        .accessibilityLabel("Planning question").accessibilityIdentifier("table.brief")
                        .padding(BKSpace.s6).frame(height: 48)
                }
                .disabled(locked)
                actionKeys
            }
            actionHints
            contextRow
        }
        .padding(.horizontal, BKSpace.s20).padding(.vertical, BKSpace.s8)
        .background(BKColor.surface)
        .overlay(alignment: .top) { Rectangle().fill(BKColor.line).frame(height: 1) }
    }

    // MARK: Setup controls

    private static func projectName(_ kind: ProjectKind) -> String {
        switch kind {
        case .general: return "General"; case .game: return "Game"; case .threeD: return "3D"; case .business: return "Business"
        case .images: return "Images"; case .video: return "Video"; case .audio: return "Audio"; case .web: return "Web"
        }
    }
    private func mark(_ on: Bool, _ text: String) -> String { (on ? "✓ " : "") + text }

    private var setupControls: some View {
        VStack(alignment: .leading, spacing: BKSpace.s8) {
            TableWrapLayout(spacing: BKSpace.s10) {
                BKPickerKey(title: "Table mode", value: "Mode: " + table.mode.rawValue.capitalized) {
                    ForEach(TableMode.allCases, id: \.self) { mode in Button(mark(table.mode == mode, mode.rawValue.capitalized)) { table.mode = mode } }
                }.accessibilityIdentifier("table.mode")
                tableMenu
                BKPickerKey(title: "Tier", value: "Tier: " + (table.tierChoice == .auto ? "Auto" : table.resolvedTier.rawValue.capitalized)) {
                    Button(mark(table.tierChoice == .auto, "Auto")) { table.tierChoice = .auto }
                    ForEach(TableTier.allCases, id: \.self) { tier in Button(mark(table.tierChoice == .tier(tier), tier.rawValue.capitalized)) { table.tierChoice = .tier(tier) } }
                }.disabled(table.privateProject).accessibilityIdentifier("table.tier")
                BKPickerKey(title: "Project", value: "Project: " + Self.projectName(table.project)) {
                    ForEach(ProjectKind.allCases, id: \.self) { kind in Button(mark(table.project == kind, Self.projectName(kind))) { table.project = kind } }
                }.accessibilityIdentifier("table.project")
                Button("Connect OpenRouter…") { showConnect = true }
                    .bkKey(.small).disabled(table.isRunning)
                    .accessibilityHint("Saves your OpenRouter key in the Keychain")
                    .accessibilityIdentifier("table.openrouter.connect")
                    .sheet(isPresented: $showConnect) { OpenRouterConnectSheet(dismiss: { showConnect = false }) }
            }
            TableWrapLayout(spacing: BKSpace.s16) {
                Toggle("High stakes", isOn: $table.highStakes).toggleStyle(BKCheckStyle()).accessibilityIdentifier("table.highStakes")
                Toggle("Same family", isOn: $table.sameFamily).toggleStyle(BKCheckStyle())
                    .help("Lets drafters share a model family, even one model. Each drafter gets a different lens and one fixed editor writes the answer.")
                    .accessibilityHint("Allows drafters from the same model family, each with its own lens")
                    .accessibilityIdentifier("table.sameFamily")
                Toggle("Private project", isOn: $table.privateProject).toggleStyle(BKCheckStyle())
                    .help("Keeps everything on this Mac: the tier becomes Private and cloud seats are locked.")
                    .accessibilityIdentifier("table.private")
            }
        }.disabled(table.isRunning)
    }

    private var tableMenu: some View {
        BKPickerKey(title: "Table, starting tables and saved tables", value: table.tableChoice.isEmpty ? "Table" : "Table: " + table.tableChoice) {
            Section("Starting tables") {
                ForEach(TableLensCatalog.startingTables) { starting in
                    Button(mark(table.tableChoice == starting.name, starting.name) + " · " + starting.note) { table.applyStartingTable(starting.name) }
                }
            }
            if !table.savedTables.isEmpty {
                Section("Saved") { ForEach(table.savedTables.keys.sorted(), id: \.self) { name in Button(name) { table.loadTable(name) } } }
            }
            Divider()
            if !table.tableChoice.isEmpty { Button("No starting table") { table.clearStartingTable() } }
            Button("Save this table…") { saveName = ""; showSave = true }.disabled(table.setup == nil)
        }
        .accessibilityIdentifier("table.tableChoice")
        .popover(isPresented: $showSave) {
            VStack(alignment: .leading, spacing: BKSpace.s8) {
                BKSectionLabel(text: "Save this table")
                BKInset {
                    TextField("Name", text: $saveName).textFieldStyle(.plain).font(BKType.body()).foregroundStyle(BKColor.ink)
                        .padding(.horizontal, BKSpace.s10).padding(.vertical, BKSpace.s8).frame(width: 240)
                }.accessibilityIdentifier("table.saveName")
                HStack {
                    Button("Cancel") { showSave = false }.bkKey(.secondary).keyboardShortcut(.cancelAction)
                    Button("Save") { Task { await table.saveTable(saveName); showSave = false } }
                        .bkKey(.primary).keyboardShortcut(.defaultAction).disabled(saveName.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("table.saveConfirm")
                }
            }.padding(BKSpace.s14).background(BKColor.ground)
        }
    }

    // MARK: Actions

    /// While a run waits to be resumed, Resume is the one primary key and Convene steps back.
    private var resumeIsPrimary: Bool { table.run.map { resumable($0) || (!table.isRunning && !table.viewingOlderRun && $0.state == .paused) } ?? false }

    /// The one key drawn as primary: Resume while a run waits, Suggest table until a table is seated,
    /// Read the answer once a run has finished, otherwise Convene.
    private enum PrimaryKey { case convene, suggest, resume, readAnswer }
    private var primaryKey: PrimaryKey {
        if resumeIsPrimary { return .resume }
        if table.isRunning { return .convene }
        if let run = table.run, run.edit != nil, run.state == .complete { return .readAnswer }
        if table.setup == nil { return .suggest }
        return .convene
    }

    /// Convene over Suggest, beside the question.
    private var actionKeys: some View {
        VStack(alignment: .leading, spacing: BKSpace.s6) {
            Button("Convene") { Task { await table.convene(library: library) } }
                .bkKey(primaryKey == .convene ? .primary : .secondary).keyboardShortcut(.return, modifiers: .command)
                .disabled(conveneBlocker != nil || table.busy)
                .help(conveneBlocker ?? "Reviews the plan, then asks for your approval (command-return)")
                .accessibilityIdentifier("table.convene")
            Button("Suggest table") { Task { await table.suggestTable() } }
                .bkKey(primaryKey == .suggest ? .primary : .secondary).keyboardShortcut(.return, modifiers: [.command, .shift])
                .disabled(table.suggesting || table.isRunning)
                .help("Seats a table for this tier and mode (shift-command-return)")
                .accessibilityLabel(table.suggesting ? "Suggesting a table" : "Suggest table")
                .accessibilityIdentifier("table.suggest")
        }
        .fixedSize()
    }

    /// One line under the question: the preflight estimate (click for detail), then why Convene is unavailable.
    @ViewBuilder private var actionHints: some View {
        // Before a table is seated, the strip above the board already says to suggest one; repeating it here would be noise.
        let reason = conveneBlocker.flatMap { !table.isRunning && (table.setup != nil || briefEmpty) ? $0 : nil }
        if table.preflight != nil || reason != nil {
            HStack(spacing: BKSpace.s12) {
                if let preflight = table.preflight {
                    Button { showPreflight = true } label: {
                        Text(preflight.line).font(BKType.small).underline().foregroundStyle(BKColor.ink).lineLimit(1).truncationMode(.tail)
                    }
                    .buttonStyle(.plain).focusEffectDisabled().help(preflight.line)
                    .accessibilityLabel("Preflight: " + preflight.line)
                    .accessibilityHint("Shows the estimate for each seat and the limits")
                    .accessibilityIdentifier("table.preflight")
                    .popover(isPresented: $showPreflight, arrowEdge: .top) { TablePreflightPopover(table: table, estimate: preflight) }
                }
                if let reason {
                    Text(reason).font(BKType.small).foregroundStyle(BKColor.ink2).lineLimit(1).truncationMode(.tail).help(reason)
                        .accessibilityIdentifier("table.blocker")
                }
            }
        }
    }

    /// Code context for the next run: none yet (two ways to add it), or what is set, with Review and Remove.
    private var contextRow: some View {
        HStack(spacing: BKSpace.s8) {
            Text(table.codeContext.map { "Code context: " + $0.summary } ?? "Code context: none")
                .font(BKType.small).foregroundStyle(table.codeContext == nil ? BKColor.mute : BKColor.ink).lineLimit(1).truncationMode(.tail)
                .accessibilityIdentifier("table.codeContext.summary")
            if table.codeContext != nil {
                Button("Review…") { codeModel.presented = true }.bkKey(.small).accessibilityIdentifier("table.codeContext.review")
                Button("Remove") { table.clearCodeContext(); codeModel.forget() }.bkKey(.small).accessibilityIdentifier("table.codeContext.clear")
            } else {
                Button("Add code context…") { codeModel.pickFiles(table: table) }.bkKey(.small)
                    .help("Pick up to \(TableCodeContext.filesMaxCount) files; the app reads them and shows the exact text first")
                    .accessibilityIdentifier("table.addCodeFiles")
                Button("Add project folder…") { codeModel.pickFolder(table: table) }.bkKey(.small)
                    .help("Pick one folder: the whole project when it fits, otherwise a map plus the files you tick")
                    .accessibilityIdentifier("table.addCodeFolder")
            }
        }
        .disabled(locked || table.isRunning)
    }

    // MARK: Stage bar and run controls

    @ViewBuilder private var stageArea: some View {
        VStack(alignment: .leading, spacing: BKSpace.s8) {
            let notes = RoundtableStageRow.skipNotes(rows)
            if !notes.isEmpty, table.run != nil {
                Text(notes.joined(separator: " ")).font(BKType.small).foregroundStyle(BKColor.mute).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("table.skipNotes")
            }
            if let run = table.run {
                if run.partiallySubstituted {
                    Text("Partially substituted: a seat was swapped for a model the table did not start with.").font(BKType.small).foregroundStyle(BKColor.ink2)
                }
                if table.displayState != .complete, table.displayState != .running, run.state != .paused || run.pause == nil || table.viewingOlderRun, let reason = TableFailureText.forRun(run, resumable: !table.viewingOlderRun) ?? run.error.map({ TableFailureText.forMessage($0) }) {
                    TableFailureView(text: reason, color: BKColor.state(.failed), id: "table.runReason")
                }
                logArea
            }
        }
    }

    /// Height of the title row and of the one caption line under it; fixed so every run state takes the same room.
    private static let stripRow: CGFloat = 36
    private static let stripCaption: CGFloat = 18

    /// The strip before any run: same rows, same height, nothing to act on yet.
    private var emptyStrip: some View {
        VStack(alignment: .leading, spacing: BKSpace.s4) {
            HStack(spacing: BKSpace.s10) {
                BKLED(signal: .off)
                Text("No run yet").font(BKType.bold(BKSize.body)).foregroundStyle(BKColor.ink2).accessibilityIdentifier("table.noRun")
                Spacer()
            }.frame(height: Self.stripRow)
            Text(table.setup == nil ? "Convene needs a seated table first. Suggest table picks the seats for this tier." : "The table is seated. Write the question, then convene.")
                .font(BKType.small).foregroundStyle(BKColor.ink2).lineLimit(1).truncationMode(.tail)
                .frame(height: Self.stripCaption, alignment: .leading)
        }
    }

    /// The one caption under the run title, most specific first.
    private func stripCaption(_ run: TableRun) -> (text: String, id: String)? {
        if table.viewingOlderRun { return ("This is an older run, shown read-only. " + TableSection.olderRunReason, "table.olderRun") }
        if !table.isRunning {
            if let line = RoundtableRunSummary.terminalLine(run: run, rows: rows, resumable: resumable(run)) { return (line, "table.runSummary") }
            if let line = RoundtableRunSummary.finishedLine(run: run) { return (line, "table.nextStep") }
        }
        if resumable(run) { return (Self.resumeHint + ": " + RoundtableBudget.capSummary(limits: run.setup.limits, euro: euro) + ".", "table.resumeCaps") }
        return nil
    }

    private func runStrip(_ run: TableRun, proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: BKSpace.s4) {
            HStack(spacing: BKSpace.s10) {
                BKLED(signal: signal(run))
                Text(run.state == .paused && run.pause == nil && !table.isRunning ? "Paused by you" : TableSection.title(table.displayState ?? run.shownState))
                    .font(BKType.bold(BKSize.body)).foregroundStyle(BKColor.ink).accessibilityIdentifier("table.runState")
                Spacer()
                if !table.isRunning, run.edit != nil, run.state == .complete || run.state == .paused {
                    Button("Read the answer") { withAnimation(nil) { proxy.scrollTo(Self.resultAnchor, anchor: .top) } }
                        .bkKey(primaryKey == .readAnswer ? .primary : .secondary).help("Scrolls down to the answer")
                        .accessibilityLabel("Read the answer").accessibilityHint("Scrolls the page to the result below")
                        .accessibilityIdentifier("table.readAnswer")
                }
                if table.isRunning {
                    Button(table.pausing ? "Pausing…" : "Pause") { table.requestPause() }
                        .bkKey(.secondary).disabled(table.pausing)
                        .help("Stops before the next call. Calls already running finish and are kept.")
                        .accessibilityHint("Stops the table before its next call and keeps finished work")
                        .accessibilityIdentifier("table.pauseRun")
                    Button("Cancel run") { table.cancel() }.bkKey(.stop).accessibilityIdentifier("table.cancel")
                } else if table.viewingOlderRun {
                    if run.state == .paused || [.interrupted, .usageLimit, .usageUnknown, .failed].contains(run.shownState) {
                        Button("Resume run") {}.bkKey(.secondary).disabled(true)
                            .help(TableSection.olderRunReason).accessibilityHint(TableSection.olderRunReason).accessibilityIdentifier("table.resume")
                    }
                } else if run.state == .paused, run.pause == nil {
                    Button("Resume run") { table.resume() }.bkKey(.primary)
                        .help(Self.resumeHint + ": " + RoundtableBudget.capSummary(limits: run.setup.limits, euro: euro) + ".").accessibilityHint(Self.resumeHint).accessibilityIdentifier("table.resume")
                } else if run.state == .paused {
                    Button("Pause options…") { showPause = true }.bkKey(.primary).accessibilityIdentifier("table.pause.open")
                } else if [.interrupted, .usageLimit, .usageUnknown, .failed].contains(run.shownState) {
                    Button("Resume run") { table.resume() }.bkKey(.primary)
                        .help(Self.resumeHint + ": " + RoundtableBudget.capSummary(limits: run.setup.limits, euro: euro) + ".").accessibilityHint(Self.resumeHint).accessibilityIdentifier("table.resume")
                }
            }
            .frame(height: Self.stripRow)
            Group {
                if let caption = stripCaption(run) {
                    Text(caption.text).font(BKType.small).foregroundStyle(BKColor.ink2).lineLimit(1).truncationMode(.tail).help(caption.text)
                        .accessibilityIdentifier(caption.id)
                } else {
                    Color.clear
                }
            }
            .frame(height: Self.stripCaption, alignment: .leading)
        }
    }

    private static let resumeHint = "Calls models again within the same caps"

    private func signal(_ run: TableRun) -> WorkbenchSignal {
        if table.isRunning { return .running }
        switch run.shownState {
        case .complete: return .done
        case .paused: return .needsYou
        case .cancelled: return .off
        default: return .failed
        }
    }

    private var logArea: some View {
        VStack(alignment: .leading, spacing: BKSpace.s6) {
            Button(showLog ? "Hide log (\(table.logLines.count))" : "Show log (\(table.logLines.count))") { showLog.toggle() }
                .bkKey(.small).accessibilityIdentifier("table.log")
            if showLog {
                BKInset {
                    ScrollView {
                        Text(table.logLines.joined(separator: "\n")).font(BKType.mono(BKSize.label)).foregroundStyle(BKColor.phosphor).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(BKSpace.s8).accessibilityIdentifier("table.logText")
                    }.frame(maxHeight: 130)
                }
            }
        }
    }

    // MARK: Saved sessions sheet

    private var historySheet: some View {
        VStack(alignment: .leading, spacing: BKSpace.s14) {
            Text("Saved sessions").font(BKType.bold(BKSize.question)).foregroundStyle(BKColor.ink)
            Text("Opening a session makes no model calls.").font(BKType.body()).foregroundStyle(BKColor.ink2)
            if library.hasUnsavedChanges {
                Text("Your current draft has unsaved edits. Close this list and save first to keep them.").font(BKType.body()).foregroundStyle(BKColor.state(.needsYou))
            }
            if library.history.isEmpty { Text("No saved sessions in this workspace.").font(BKType.body()).foregroundStyle(BKColor.ink2).padding(.vertical) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: BKSpace.s10) {
                    ForEach(library.history) { session in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(session.title).font(BKType.bold()).foregroundStyle(BKColor.ink)
                                Text(session.updatedAt.formatted()).font(BKType.small).foregroundStyle(BKColor.ink2)
                            }
                            Spacer()
                            Button(library.hasUnsavedChanges ? "Open & discard edits" : "Open") {
                                pendingID = session.id; pendingNew = false; finishOpen()
                            }
                            .bkKey(.secondary)
                            .accessibilityLabel("Open \(session.title)" + (library.hasUnsavedChanges ? " and discard edits" : ""))
                        }.padding(.vertical, BKSpace.s4)
                    }
                }.padding(BKSpace.s8)
            }.frame(maxHeight: .infinity).accessibilityIdentifier("table.sessionHistory")
            HStack {
                Button("Refresh") { Task { await library.refresh() } }.bkKey(.secondary)
                Spacer(); Button("Close") { showHistory = false }.bkKey(.secondary).keyboardShortcut(.cancelAction)
            }
        }
        .padding(BKSpace.s26).frame(width: 660, height: 430).background(BKColor.ground).disabled(library.busy)
    }
}

private struct BKTableScrollEnd: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
private struct BKTableScrollHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// A static label for a scroll that has more content below (DEFERRED 22). No motion, no border (it is a label, not
/// a key); it sits in a row of its own content (the Table puts it beside "The question") and hides once the last row is in view.
struct BKMoreBelowCue: View {
    var body: some View {
        HStack(spacing: BKSpace.s6) {
            Text("More below").font(BKType.mono(BKSize.label)).foregroundStyle(BKColor.ink2)
            Text("↓").font(BKType.mono(BKSize.label)).foregroundStyle(BKColor.ink2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("More content below. Scroll down to see it.")
        .accessibilityIdentifier("table.moreBelow")
    }
}
