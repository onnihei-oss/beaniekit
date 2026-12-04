import SwiftUI
import BeanieKitCore

/// Rows that wrap onto a new line when the window is narrow, so every control stays reachable.
struct TableWrapLayout: Layout {
    var spacing: CGFloat = 10
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? 800, subviews: subviews).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(width: bounds.width, subviews: subviews)
        for (index, origin) in result.origins.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }
    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing; rowHeight = max(rowHeight, size.height); maxX = max(maxX, x - spacing)
        }
        return (CGSize(width: maxX, height: y + rowHeight), origins)
    }
}

/// The table interface on the Table screen: controls, the table, the run and its result.
struct TableSection: View {
    @ObservedObject var library: RoundtableLibrary
    @ObservedObject var table: TableController
    @State private var showPreflight = false
    @State private var showPause = true
    @State private var showSave = false
    @State private var saveName = ""
    @State private var showLog = false
    @State private var showConnect = false
    init(library: RoundtableLibrary) { self.library = library; table = library.table }

    private var briefEmpty: Bool { library.draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var libraryBusy: Bool { library.busy || library.liveRunning }
    private var conveneBlocker: String? {
        if table.isRunning { return "A run is in progress." }
        if libraryBusy { return "The session is busy." }
        if briefEmpty { return "Type the planning question first." }
        return table.problem
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if table.isFixture {
                Label("Fixture mode \u{2014} no models are called", systemImage: "testtube.2")
                    .font(WorkshopType.captionStrong).foregroundStyle(TablePalette.charcoal)
                    .padding(.horizontal, 8).padding(.vertical, 4).background(TablePalette.brass)
                    .accessibilityIdentifier("table.fixtureBanner")
            }
            content
        }
        .padding(14)
        .background { PixelPanelShape().fill(WorkshopTheme.surface) }
        .overlay { PixelPanelShape().stroke(WorkshopTheme.raised, lineWidth: 1).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("table.section")
        .task(id: library.draft.id) { await table.sessionChanged(library: library) }
        .onChange(of: library.draft.prompt) { table.briefChanged() }
        .onChange(of: table.run?.state) { _, state in if state == .paused { showPause = true } }
        .sheet(isPresented: Binding(get: { table.pendingPlan != nil }, set: { if !$0 { table.dismissApproval() } })) {
            if let plan = table.pendingPlan { TableApprovalSheet(table: table, plan: plan) }
        }
        .sheet(isPresented: Binding(get: { table.run?.state == .paused && table.run?.pause != nil && showPause && !table.viewingOlderRun }, set: { if !$0 { showPause = false } })) {
            if let run = table.run { TablePauseSheet(table: table, run: run, dismiss: { showPause = false }) }
        }
    }

    @ViewBuilder private var content: some View {
        Text("Several models draft, review each other and an editor writes the answer. The brief is the planning question at the top of this screen.")
            .font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
        controls.disabled(table.isRunning)
        PixelTableView(table: table)
        if let setup = table.setup, setup.allSeats.contains(where: { table.isChinaHosted($0) }) {
            Label(TablePreflight.chinaLine, systemImage: "flag.fill").font(WorkshopType.caption)
                .foregroundStyle(TablePalette.brass).accessibilityIdentifier("table.china")
        }
        actionRow
        if let error = table.error {
            TableFailureView(text: TableFailureText.forMessage(error), color: .red, id: "table.error")
        }
        Button("Connect OpenRouter…") { showConnect = true }
            .font(WorkshopType.caption).disabled(table.isRunning)
            .accessibilityHint("Saves your OpenRouter key in the Keychain")
            .accessibilityIdentifier("table.openrouter.connect")
            .sheet(isPresented: $showConnect) { OpenRouterConnectSheet(dismiss: { showConnect = false }) }
        if table.run != nil { runArea }
        if let run = table.run, run.edit != nil, run.state == .complete || run.state == .paused { TableResultView(table: table, library: library, run: run) }
    }

    // MARK: Controls

    private var controls: some View {
        TableWrapLayout(spacing: 12) {
            Picker("Table mode", selection: $table.mode) {
                ForEach(TableMode.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }.pickerStyle(.menu).fixedSize().accessibilityIdentifier("table.mode")
            tableMenu
            Picker("Tier", selection: $table.tierChoice) {
                Text("Auto").tag(TableTierChoice.auto)
                ForEach(TableTier.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(TableTierChoice.tier($0)) }
            }.pickerStyle(.menu).fixedSize().disabled(table.privateProject).accessibilityIdentifier("table.tier")
            Toggle("High stakes", isOn: $table.highStakes).toggleStyle(.checkbox).accessibilityIdentifier("table.highStakes")
            Toggle("Same family", isOn: $table.sameFamily).toggleStyle(.checkbox)
                .help("Lets drafters share a model family, even one model. Each drafter gets a different lens and one fixed editor writes the answer.")
                .accessibilityHint("Allows drafters from the same model family, each with its own lens")
                .accessibilityIdentifier("table.sameFamily")
            Picker("Project", selection: $table.project) {
                ForEach(ProjectKind.allCases, id: \.self) { Text(Self.projectName($0)).tag($0) }
            }.pickerStyle(.menu).fixedSize().accessibilityIdentifier("table.project")
            Toggle("Private project", isOn: $table.privateProject).toggleStyle(.checkbox)
                .help("Keeps everything on this Mac: the tier becomes Private and cloud seats are locked.")
                .accessibilityIdentifier("table.private")
        }
    }

    private static func projectName(_ kind: ProjectKind) -> String {
        switch kind {
        case .general: return "General"; case .game: return "Game"; case .threeD: return "3D"; case .business: return "Business"
        case .images: return "Images"; case .video: return "Video"; case .audio: return "Audio"; case .web: return "Web"
        }
    }

    private var tableMenu: some View {
        Menu {
            Section("Starting tables") {
                ForEach(TableLensCatalog.startingTables) { starting in
                    Button { table.applyStartingTable(starting.name) } label: {
                        Text(starting.name + (table.tableChoice == starting.name ? "  ✓" : "") + " · " + starting.note)
                    }
                }
            }
            if !table.savedTables.isEmpty {
                Section("Saved") {
                    ForEach(table.savedTables.keys.sorted(), id: \.self) { name in Button(name) { table.loadTable(name) } }
                }
            }
            Divider()
            if !table.tableChoice.isEmpty { Button("No starting table") { table.clearStartingTable() } }
            Button("Save this table…") { saveName = ""; showSave = true }.disabled(table.setup == nil)
        } label: { Text(table.tableChoice.isEmpty ? "Table" : "Table: " + table.tableChoice) }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Table, starting tables and saved tables")
            .accessibilityIdentifier("table.tableChoice")
            .popover(isPresented: $showSave) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Save this table").font(WorkshopType.heading)
                    TextField("Name", text: $saveName).workshopField().frame(width: 220).accessibilityIdentifier("table.saveName")
                    HStack {
                        Button("Cancel") { showSave = false }.keyboardShortcut(.cancelAction)
                        Button("Save") { Task { await table.saveTable(saveName); showSave = false } }
                            .keyboardShortcut(.defaultAction).disabled(saveName.trimmingCharacters(in: .whitespaces).isEmpty)
                            .accessibilityIdentifier("table.saveConfirm")
                    }
                }.padding(14)
            }
    }

    // MARK: Preflight and actions

    private var actionRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            TableWrapLayout(spacing: 12) {
                Button { Task { await table.suggestTable() } } label: {
                    Label(table.suggesting ? "Suggesting…" : "Suggest table", systemImage: "wand.and.stars")
                }
                .keyboardShortcut(.return, modifiers: [.command, .shift])
                .disabled(table.suggesting || table.isRunning)
                .help("Seats a table for this tier and mode (shift-command-return)")
                .accessibilityIdentifier("table.suggest")
                if let preflight = table.preflight {
                    Button { showPreflight = true } label: {
                        Text(preflight.line).font(WorkshopType.caption).multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.link)
                    .accessibilityLabel("Preflight: " + preflight.line)
                    .accessibilityHint("Shows the estimate for each seat and the limits")
                    .accessibilityIdentifier("table.preflight")
                    .popover(isPresented: $showPreflight, arrowEdge: .top) { TablePreflightPopover(table: table, estimate: preflight) }
                }
                Button {
                    Task { await table.convene(library: library) }
                } label: { Label("Convene", systemImage: "person.3.fill") }
                    .workshopPrimary()
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(conveneBlocker != nil || table.busy)
                    .help(conveneBlocker ?? "Reviews the plan, then asks for your approval (command-return)")
                    .accessibilityIdentifier("table.convene")
            }
            if let reason = conveneBlocker, !table.isRunning, table.setup != nil || briefEmpty {
                Text(reason).font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("table.blocker")
            }
        }
    }

    // MARK: Run

    @ViewBuilder private var runArea: some View {
        if let run = table.run {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(run.state == .paused && run.pause == nil && !table.isRunning ? "Paused by you"
                         : Self.title(table.displayState ?? run.shownState)).font(WorkshopType.heading).accessibilityIdentifier("table.runState")
                    Spacer()
                    if table.isRunning {
                        WorkshopSpinner()
                        Button(table.pausing ? "Pausing…" : "Pause") { table.requestPause() }
                            .disabled(table.pausing)
                            .help("Stops before the next call. Calls already running finish and are kept.")
                            .accessibilityHint("Stops the table before its next call and keeps finished work")
                            .accessibilityIdentifier("table.pauseRun")
                        Button("Cancel run") { table.cancel() }.accessibilityIdentifier("table.cancel")
                    } else if table.viewingOlderRun {
                        if run.state == .paused || [.interrupted, .usageLimit, .usageUnknown, .failed].contains(run.shownState) {
                            Button("Resume run") {}.disabled(true)
                                .help(Self.olderRunReason).accessibilityHint(Self.olderRunReason)
                                .accessibilityIdentifier("table.resume")
                        }
                    } else if run.state == .paused, run.pause == nil {
                        Button("Resume run") { table.resume() }.accessibilityIdentifier("table.resume")
                    } else if run.state == .paused {
                        Button("Pause options…") { showPause = true }.accessibilityIdentifier("table.pause.open")
                    } else if [.interrupted, .usageLimit, .usageUnknown, .failed].contains(run.shownState) {
                        Button("Resume run") { table.resume() }.accessibilityIdentifier("table.resume")
                    }
                }
                if table.viewingOlderRun {
                    Text("This is an older run, shown read-only. " + Self.olderRunReason)
                        .font(WorkshopType.caption).foregroundStyle(TablePalette.brass).accessibilityIdentifier("table.olderRun")
                }
                TableStageStrip(rows: TableStageRow.rows(run: run, setup: run.setup, live: table.isRunning))
                if run.partiallySubstituted {
                    Text("Partially substituted: a seat was swapped for a model the table did not start with.")
                        .font(WorkshopType.caption).foregroundStyle(TablePalette.brass)
                }
                if table.displayState != .complete, table.displayState != .running, run.state != .paused || run.pause == nil || table.viewingOlderRun, let reason = TableFailureText.forRun(run, resumable: !table.viewingOlderRun) ?? run.error.map({ TableFailureText.forMessage($0) }) {
                    TableFailureView(text: reason, color: .orange, id: "table.runReason")
                }
                DisclosureGroup("Log (\(table.logLines.count))", isExpanded: $showLog) {
                    ScrollView {
                        Text(table.logLines.joined(separator: "\n")).font(WorkshopType.micro).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("table.logText")
                    }.frame(maxHeight: 130)
                }.font(WorkshopType.caption).accessibilityIdentifier("table.log")
            }
        }
    }

    static let olderRunReason = "Only the newest run can be resumed or paused."

    static func title(_ state: TableRunState) -> String {
        switch state {
        case .running: return "The table is at work"
        case .paused: return "Paused: a seat needs a decision"
        case .complete: return "Finished"
        case .failed: return "Stopped"
        case .cancelled: return "Cancelled"
        case .interrupted: return "Interrupted: the app closed during this run"
        case .usageLimit: return "Stopped at a usage limit"
        case .usageUnknown: return "Stopped: usage unknown"
        }
    }
}

struct TableStageStrip: View {
    let rows: [TableStageRow]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(rows) { row in
                let skipped: String? = { if case .skipped(let why) = row.status { return why }; return nil }()
                VStack(spacing: 2) {
                    Text(row.optional ? "(\(row.title))" : row.title).font(WorkshopType.caption)
                    Text(statusText(row.status)).font(WorkshopType.micro)
                }
                .foregroundStyle(foreground(row.status))
                .frame(maxWidth: .infinity).padding(.vertical, 5)
                .background(background(row.status))
                .overlay { Rectangle().stroke(row.status == .failed ? TablePalette.red : Color.clear, lineWidth: 2) }
                .opacity(skipped != nil ? 0.5 : 1)
                .help(skipped ?? statusText(row.status))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(row.title), \(statusText(row.status))" + (skipped.map { ", \($0)" } ?? ""))
                .accessibilityIdentifier("table.stage.\(row.stage.rawValue)")
            }
        }
    }
    private func statusText(_ status: TableStageStatus) -> String {
        switch status {
        case .pending: return "waiting"; case .active: return "working"; case .done: return "done"
        case .failed: return "failed"; case .skipped: return "skipped"
        }
    }
    private func foreground(_ status: TableStageStatus) -> Color {
        switch status { case .done: return TablePalette.charcoal; case .active: return TablePalette.charcoal; default: return WorkshopTheme.ink }
    }
    private func background(_ status: TableStageStatus) -> Color {
        switch status {
        case .done: return TablePalette.teal; case .active: return TablePalette.brass
        case .failed: return TablePalette.raised; case .pending, .skipped: return TablePalette.raised
        }
    }
}

// MARK: - Failure text

/// One plain sentence and one action, with the technical text behind a "Details" disclosure.
struct TableFailureView: View {
    let text: TableFailureText
    var color: Color = BKColor.state(.failed)
    let id: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text.sentence).font(WorkshopType.caption).foregroundStyle(color).textSelection(.enabled)
                .accessibilityIdentifier(id)
            Text(text.action).font(WorkshopType.caption).textSelection(.enabled).accessibilityIdentifier(id + ".action")
            if !text.details.isEmpty {
                DisclosureGroup("Details") {
                    Text(text.details).font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier(id + ".detail")
                }.font(WorkshopType.caption).accessibilityIdentifier(id + ".details")
            }
        }
    }
}

// MARK: - Preflight popover

struct TablePreflightPopover: View {
    @ObservedObject var table: TableController
    let estimate: PreflightEstimate
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Preflight estimate").font(WorkshopType.heading)
            Text(estimate.line).font(WorkshopType.caption)
            Divider()
            ForEach(estimate.lines, id: \.model) { line in
                HStack {
                    BadgeRow(badges: [TableNames.badge(line.provider)])
                    Text(TableNames.display(line.model)).font(WorkshopType.caption)
                    Spacer()
                    Text("\(line.calls) calls · ~\(line.inputTokens + line.outputTokens) tokens"
                         + (line.usd > 0 ? " · ~" + TableMoney.text(usd: line.usd, rate: table.euroRate) : "")).font(WorkshopType.micro)
                        .foregroundStyle(WorkshopTheme.secondary)
                }
            }
            Divider()
            if let setup = table.setup {
                let l = setup.limits
                Text("Limits: up to \(l.maxCalls) calls, \(l.perCallSeconds) s per call, \(l.totalSeconds / 60) min in total, stop at \(l.tokenStop) tokens"
                     + (l.maxCostUSD.map { ", " + TableMoney.text(usd: $0, rate: table.euroRate) + " cap" } ?? ", no dollar cost") + ".")
                    .font(WorkshopType.micro)
            }
            Text("Worst case: \(estimate.worstCaseCalls) calls, OpenRouter up to \(TableMoney.text(usd: estimate.worstCaseOpenRouterUSD, rate: table.euroRate)).")
                .font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary)
            ForEach(estimate.warnings, id: \.self) { Text($0).font(WorkshopType.micro).foregroundStyle(TablePalette.brass) }
            if let note = TableMoney.rateNote(table.euroRate) {
                Text(note).font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("table.euroRateNote")
            }
        }.padding(14).frame(width: 420)
    }
}

// MARK: - Approval

struct TableApprovalSheet: View {
    @ObservedObject var table: TableController
    let plan: TablePlan
    @Environment(\.bkHosted) private var hosted
    private var t: BKSheetType { BKSheetType(hosted: hosted) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Approve this table").font(t.title)
            Text("Nothing runs until you approve. This approval covers one run of exactly this question and these seats.")
                .font(t.caption).foregroundStyle(t.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("The question").font(t.heading)
                    Text(verbatim: plan.question).font(t.body).textSelection(.enabled).accessibilityIdentifier("table.approvalQuestion")
                    if let preflight = table.preflight {
                        Text(preflight.line).font(t.heading).accessibilityIdentifier("table.approvalPreflight")
                        ForEach(preflight.warnings, id: \.self) { Text($0).font(t.caption).foregroundStyle(t.warn) }
                        if let note = TableMoney.rateNote(table.euroRate) {
                            Text(note).font(t.micro).foregroundStyle(t.secondary).accessibilityIdentifier("table.approvalEuroRate")
                        }
                    }
                    if let context = plan.codeContext {
                        Text("Code context, sent with every call: \(context.summary), ~\(TablePreflight.thousands(context.tokenEstimate)) tokens each. Prompts are kept in local-data/roundtable/team-turns/.")
                            .font(t.caption).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("table.approvalContext")
                    }
                    Text("Seats").font(t.heading)
                    ForEach(Array(plan.setup.drafters.enumerated()), id: \.element.id) { index, seat in seatRow("Chair \(index + 1) · Drafter", seat) }
                    if let rule = TableNames.editorRule(plan.setup) {
                        Text("Chair 5 \u{B7} " + rule).font(t.caption).accessibilityIdentifier("table.approvalEditorRule")
                    } else if let editor = plan.setup.editorPool.first { seatRow("Chair 5 · Editor", editor) }
                    if let auditor = plan.setup.auditorPool.first { seatRow("Chair 6 · Auditor", auditor) }
                    if plan.setup.challengeRounds > 0 {
                        Text("Gavel: \(gavelName). It is used only if the drafts disagree on a central claim.").font(t.caption)
                    }
                    let l = plan.limits
                    Text("Caps: at most \(l.maxCalls) calls (worst case \(plan.worstCaseCalls) including repairs), \(l.perCallSeconds) s per call, \(l.totalSeconds / 60) min in total, stop at \(l.tokenStop) tokens"
                         + (l.maxCostUSD.map { ", OpenRouter " + TableMoney.text(usd: $0, rate: table.euroRate) } ?? "") + ". The run stops before a call would pass a cap.")
                        .font(t.caption).accessibilityIdentifier("table.approvalCaps")
                    ForEach(table.tierSwaps, id: \.self) {
                        Text($0).font(t.caption).foregroundStyle(t.warn).accessibilityIdentifier("table.approvalSwap")
                    }
                    Text(table.subscriptionLines.joined(separator: " ")).font(t.caption)
                        .foregroundStyle(t.secondary).accessibilityIdentifier("table.approvalSubscriptions")
                    if plan.setup.allowSameFamily {
                        Text(TableController.sameFamilyApprovalLine).font(t.caption).foregroundStyle(t.warn)
                            .accessibilityIdentifier("table.approvalSameFamily")
                    }
                    ForEach(table.approvalMemoryLines(for: plan.setup), id: \.self) {
                        Text($0).font(t.caption).accessibilityIdentifier("table.approvalMemory")
                    }
                    if plan.setup.allSeats.contains(where: { table.isChinaHosted($0) }) {
                        Text(TablePreflight.chinaLine).font(t.caption).foregroundStyle(t.warn).accessibilityIdentifier("table.approvalChina")
                    }
                    Text(leaves).font(t.caption).foregroundStyle(t.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Cancel") { table.dismissApproval() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("table.cancelApproval")
                Spacer()
                Button("Approve and run") { table.approve() }.keyboardShortcut(.defaultAction)
                    .workshopPrimary().accessibilityIdentifier("table.approve")
            }
        }.padding(24).frame(width: 640, height: 560)
    }

    private var gavelName: String {
        guard let id = table.gavelSeat, let seat = plan.setup.drafters.first(where: { $0.id == id }) else { return "chosen automatically" }
        return TableNames.display(seat.model) + (table.gavelIsAutomatic ? " (automatic)" : "")
    }
    private var leaves: String {
        let providers = Set(plan.setup.allSeats.map(\.provider))
        var parts: [String] = []
        if providers.contains(.claude) { parts.append("Anthropic (Claude subscription)") }
        if providers.contains(.codex) { parts.append("OpenAI (Codex login)") }
        if providers.contains(.openrouter) { parts.append("OpenRouter and the providers it routes to") }
        if parts.isEmpty { return "Everything stays on this Mac. No cloud provider is used." }
        return "The question and the drafts are sent to: " + parts.joined(separator: ", ") + (providers.contains(.ollama) ? ". Local seats stay on this Mac." : ".")
    }
    private func seatRow(_ title: String, _ seat: TableSeat) -> some View {
        HStack(spacing: 8) {
            BadgeRow(badges: table.badges(seat))
            Text("\(title): \(TableNames.display(seat.model))" + (seat.lens.map { " · \($0.title) lens" } ?? "") + " · " + TableNames.kind(seat.provider))
                .font(t.caption)
        }.accessibilityElement(children: .combine)
    }
}

// MARK: - Pause

struct TablePauseSheet: View {
    @ObservedObject var table: TableController
    let run: TableRun
    let dismiss: () -> Void
    @State private var swapModel = ""
    @Environment(\.bkHosted) private var hosted
    private var t: BKSheetType { BKSheetType(hosted: hosted) }

    private var pause: TablePause? { run.pause }
    /// Available models other than the paused one; a private run or project offers local models only.
    private var swapChoices: [TableModelChoice] { table.swapChoices(for: run) }
    private var picked: TableModelChoice? { swapChoices.first { $0.id == swapModel } }

    private func menuText(_ choice: TableModelChoice) -> String {
        choice.displayName + " \u{B7} " + TableNames.kind(choice.provider) + " \u{B7} " + choice.priceText
            + (choice.chinaHosted ? " \u{B7} hosted in China" : "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("A seat needs a decision").font(t.title)
            if let pause {
                let text = TableFailureText.forPause(pause)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(text.sentence) It stopped at the \(pause.stage.rawValue) stage.")
                        .font(t.body).textSelection(.enabled).accessibilityIdentifier("table.pauseMessage")
                    Text(text.action + (pause.retryAfterSeconds.map { " It may be ready again in about \($0) s." } ?? ""))
                        .font(t.caption).textSelection(.enabled).accessibilityIdentifier("table.pauseMessage.action")
                    if let resetsAt = pause.resetsAt {
                        Text("The limit resets at \(TableFailureText.dateText(resetsAt)).")
                            .font(t.caption).textSelection(.enabled).accessibilityIdentifier("table.pause.resetsAt")
                    }
                    DisclosureGroup("Details") {
                        Text(text.details).font(t.micro).foregroundStyle(t.secondary).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("table.pauseMessage.detail")
                    }.font(t.caption).accessibilityIdentifier("table.pauseMessage.details")
                }
            }
            Text("Finished stages are kept. Pick how to continue. The receipt records what you choose.")
                .font(t.caption).foregroundStyle(t.secondary)
            HStack {
                Button("Wait and try again") { table.resume(choice: .wait); dismiss() }
                    .keyboardShortcut(.defaultAction).workshopPrimary()
                    .accessibilityIdentifier("table.pause.wait")
                Button("Continue without this seat") { table.resume(choice: .dropSeat); dismiss() }
                    .disabled(pause?.canDropSeat != true)
                    .help(pause?.canDropSeat == true ? "The table goes on with the seats it has. Finished work is kept."
                                                     : "No other seat can take this one's place, so wait or swap it.")
                    .accessibilityIdentifier("table.pause.drop")
            }
            GroupBox("Swap to a model you pick") {
                VStack(alignment: .leading, spacing: 6) {
                    if table.cloudLocked || run.setup.tier == .private {
                        Text("Private project: only models on this Mac are offered.").font(t.micro)
                            .foregroundStyle(t.secondary).accessibilityIdentifier("table.pause.localOnly")
                    }
                    HStack {
                        if hosted {
                            BKPickerKey(title: "Model", value: picked.map { menuText($0) } ?? "Choose a model") {
                                Button("Choose a model") { swapModel = "" }
                                ForEach(swapChoices) { choice in Button(menuText(choice)) { swapModel = choice.id } }
                            }.accessibilityIdentifier("table.pause.swapModel")
                        } else {
                            Picker("Model", selection: $swapModel) {
                                Text("Choose a model").tag("")
                                ForEach(swapChoices) { Text(menuText($0)).tag($0.id) }
                            }.accessibilityIdentifier("table.pause.swapModel")
                        }
                        Button("Swap") {
                            if let choice = picked, let old = run.setup.allSeats.first(where: { $0.id == pause?.seat }) {
                                table.resume(choice: .swap(choice.makeSeat(lens: old.lens, perspective: old.perspective))); dismiss()
                            }
                        }.disabled(swapModel.isEmpty).accessibilityIdentifier("table.pause.swap")
                    }
                    if let choice = picked {
                        HStack(spacing: 8) {
                            BadgeRow(badges: choice.badges)
                            Text("\(choice.displayName): \(TableNames.kind(choice.provider)), \(choice.priceText)").font(t.caption)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(choice.displayName), \(TableNames.kind(choice.provider)), \(choice.priceText)"
                                            + (choice.chinaHosted ? ", hosted in China" : ""))
                        .accessibilityIdentifier("table.pause.swapDetail")
                        if choice.chinaHosted {
                            Label(TablePreflight.chinaLine, systemImage: "flag.fill").font(t.caption)
                                .foregroundStyle(t.warn).accessibilityIdentifier("table.pause.swapChina")
                        }
                    }
                }
            }
            HStack {
                Button("Decide later") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("table.pause.later")
                Spacer()
            }
        }.padding(24).frame(width: 560)
    }
}
