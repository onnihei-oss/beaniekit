import SwiftUI
import AppKit
import UniformTypeIdentifiers
import BeanieKitCore

// The Roundtable "Table" view's result side (bk2 S5): the right-hand panel (claims, budget, run history) and the
// saved result document with its actions. Read-only over `TableController`; the actions are the ones the classic
// Table screen already has, with the same ids.

private struct BKSafeText: View {
    let text: String
    var font: Font = BKType.body()
    var color: Color = BKColor.ink
    var body: some View {
        Text(TableSafeText.render(text)).font(font).foregroundStyle(color).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Right panel

/// 300 pt panel: claims so far (only after the edit stage), budget (caps before the run, the receipt after) and run history.
struct BKRoundtablePanel: View {
    @ObservedObject var table: TableController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BKSpace.s16) {
                if let summary = RoundtableClaimSummary.make(run: table.run) { claims(summary); divider }
                budget
                divider
                history
            }
            .padding(BKSpace.s16)
        }
        .accessibilityIdentifier("table.panel")
    }

    private var divider: some View { Rectangle().fill(BKColor.line).frame(height: 1) }

    // Claims

    private func claims(_ summary: RoundtableClaimSummary) -> some View {
        VStack(alignment: .leading, spacing: BKSpace.s8) {
            BKSectionLabel(text: "Claims in the answer")
            if summary.total == 0 {
                Text("The editor wrote no claims.").font(BKType.body()).foregroundStyle(BKColor.ink2)
            }
            ForEach(summary.rows) { row in
                HStack(spacing: BKSpace.s8) {
                    swatch(row.mark, filled: row.count > 0)
                    Text(row.name).font(BKType.body()).foregroundStyle(row.count > 0 ? BKColor.ink : BKColor.mute)
                    Spacer(minLength: 4)
                    Text("\(row.count)").font(BKType.mono(BKSize.labelLarge)).foregroundStyle(row.count > 0 ? BKColor.ink : BKColor.mute)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(row.name): \(row.count) claim\(row.count == 1 ? "" : "s")")
                .accessibilityIdentifier("table.claims.\(row.mark.rawValue)")
            }
            if summary.marginNotes > 0 {
                HStack(spacing: BKSpace.s8) {
                    BKLED(signal: .roundtable)
                    Text("\(summary.marginNotes) disagreement\(summary.marginNotes == 1 ? "" : "s") kept in the margin")
                        .font(BKType.body()).foregroundStyle(BKColor.state(.roundtable))
                }
                .accessibilityElement(children: .combine).accessibilityIdentifier("table.claims.margin")
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Claims in the answer")
        .accessibilityIdentifier("table.claims")
    }

    /// Four distinct glyphs, so a mark is never told by colour alone: filled, open, half and crossed squares.
    private func swatch(_ mark: ClaimMark, filled: Bool) -> some View {
        Canvas { context, size in
            let color = GraphicsContext.Shading.color(filled ? BKColor.ink : BKColor.mute)
            let r = CGRect(origin: .zero, size: size)
            switch mark {
            case .verifiedSource: context.fill(Path(r), with: color, style: FillStyle(antialiased: false))
            case .reasoned: context.stroke(Path(r.insetBy(dx: 1, dy: 1)), with: color, lineWidth: 2)
            case .agreedUnverified:
                context.stroke(Path(r.insetBy(dx: 1, dy: 1)), with: color, lineWidth: 2)
                context.fill(Path(CGRect(x: 0, y: size.height / 2, width: size.width, height: size.height / 2)), with: color, style: FillStyle(antialiased: false))
            case .notVerified:
                context.stroke(Path(r.insetBy(dx: 1, dy: 1)), with: color, lineWidth: 2)
                var p = Path(); p.move(to: CGPoint(x: 2, y: 2)); p.addLine(to: CGPoint(x: size.width - 2, y: size.height - 2))
                p.move(to: CGPoint(x: size.width - 2, y: 2)); p.addLine(to: CGPoint(x: 2, y: size.height - 2))
                context.stroke(p, with: color, lineWidth: 2)
            }
        }.frame(width: 10, height: 10).accessibilityHidden(true)
    }

    // Budget

    @ViewBuilder private var budget: some View {
        VStack(alignment: .leading, spacing: BKSpace.s8) {
            if let run = table.run, !table.isRunning {
                BKSectionLabel(text: "Receipt")
                BKRoundtableReceipt(receipt: TableReceipt(run: run), run: run, euroRate: table.euroRate)
            } else {
                BKSectionLabel(text: "Budget")
                if let setup = table.setup {
                    Text("These are the caps").font(BKType.bold(BKSize.smallLarge)).foregroundStyle(BKColor.ink)
                        .accessibilityIdentifier("table.budget.caps")
                    ForEach(Array(RoundtableBudget.capLines(limits: setup.limits, euro: { TableMoney.text(usd: $0, rate: table.euroRate) }).enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .firstTextBaseline) {
                            Text(line.label).font(BKType.body()).foregroundStyle(BKColor.ink2).lineLimit(1)
                            Spacer(minLength: 6)
                            Text(line.value).font(BKType.mono(BKSize.labelLarge)).foregroundStyle(BKColor.ink)
                                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    Text(table.isRunning ? "What the run used is on the receipt when it ends."
                                         : "The run stops before a call would pass one. Nothing is spent yet.")
                        .font(BKType.small).foregroundStyle(BKColor.mute).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("No table yet. The caps appear once a table is seated.").font(BKType.body()).foregroundStyle(BKColor.ink2)
                }
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("table.budget")
    }

    // History

    private var history: some View {
        VStack(alignment: .leading, spacing: BKSpace.s8) {
            BKSectionLabel(text: "Runs in this session")
            let live = table.isRunning && table.run.map { run in !table.runs.contains { $0.runID == run.runID } } == true
            if table.runs.isEmpty && !live && table.unreadableRunsText == nil {
                Text("No runs yet. Convene the table to start one.").font(BKType.body()).foregroundStyle(BKColor.ink2)
                    .accessibilityIdentifier("table.history.empty")
            } else {
                VStack(alignment: .leading, spacing: BKSpace.s2) {
                    if live, let run = table.run { liveRow(table.runs.count + 1, run) }
                    ForEach(Array(table.runs.enumerated()).reversed(), id: \.element.runID) { index, run in row(index + 1, run) }
                }
            }
            if let text = table.unreadableRunsText {
                Text(text).font(BKType.small).foregroundStyle(BKColor.ink2).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("table.history.unreadable")
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("table.history")
    }

    private func spokenMoney(_ run: TableRun) -> String {
        let usd = TableReceipt(run: run).openRouterUSD
        guard usd > 0 else { return "no OpenRouter cost" }
        let value = usd * (table.euroRate?.eurPerUSD ?? 1), unit = table.euroRate == nil ? "dollar" : "euro"
        if value < 1 { let cents = max(1, Int((value * 100).rounded())); return "\(cents) cent" + (cents == 1 ? "" : "s") }
        return String(format: "%.2f", value) + " " + unit + "s"
    }

    /// The run that is going now is not in the saved list until it ends; it still gets its row.
    private func liveRow(_ number: Int, _ run: TableRun) -> some View {
        HStack(alignment: .top, spacing: BKSpace.s8) {
            BKLED(signal: .running).padding(.top, 3)
            VStack(alignment: .leading, spacing: 1) {
                Text("Run \(number) · working").font(BKType.body()).foregroundStyle(BKColor.ink).lineLimit(1)
                Text(RoundtableRunSummary.questionSnippet(run: run)).font(BKType.small).foregroundStyle(BKColor.ink2).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, BKSpace.s8).padding(.vertical, BKSpace.s6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Run \(number), working now")
        .accessibilityIdentifier("table.history.live")
    }

    private func detail(_ run: TableRun, calls: String) -> String {
        var text: String = calls + " · " + TableMoney.text(usd: TableReceipt(run: run).openRouterUSD, rate: table.euroRate)
        if run.partiallySubstituted { text += " · seat substituted" }
        if let note = RoundtableRunSummary.challengeNote(run: run) { text += " · " + note }
        return text
    }

    private func spoken(_ number: Int, _ run: TableRun, words: String, calls: String) -> String {
        var text: String = "Run \(number), \(words), \(calls), " + spokenMoney(run)
        if run.partiallySubstituted { text += ", a seat was substituted" }
        if let note = RoundtableRunSummary.challengeNote(run: run) { text += ", " + note }
        return text + ", question: " + RoundtableRunSummary.questionSnippet(run: run)
    }

    private func row(_ number: Int, _ run: TableRun) -> some View {
        let selected = table.run?.runID == run.runID
        let calls = "\(run.calls.count) call" + (run.calls.count == 1 ? "" : "s")
        let words = TableHistoryList.stateWords(run.shownState)
        let signal: WorkbenchSignal = {
            switch run.shownState {
            case .complete: return .done
            case .paused: return .needsYou
            case .failed, .usageLimit, .usageUnknown, .interrupted, .running: return .failed
            case .cancelled: return .off
            }
        }()
        return Button { table.show(runID: run.runID) } label: {
            HStack(alignment: .top, spacing: BKSpace.s8) {
                BKLED(signal: signal).padding(.top, 3)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Run \(number) · \(words)").font(BKType.body()).foregroundStyle(BKColor.ink).lineLimit(1).truncationMode(.tail)
                    Text(detail(run, calls: calls))
                        .font(BKType.small).foregroundStyle(BKColor.ink2).lineLimit(2).truncationMode(.tail)
                    Text(RoundtableRunSummary.questionSnippet(run: run)).font(BKType.small).foregroundStyle(BKColor.mute).lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, BKSpace.s8).padding(.vertical, BKSpace.s6)
            .background(selected ? BKColor.raised : Color.clear)
            .overlay { Rectangle().strokeBorder(selected ? BKColor.control : Color.clear, lineWidth: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(table.isRunning)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(number, run, words: words, calls: calls))
        .accessibilityHint(table.isRunning ? "Unavailable while a run is in progress" : "Shows this run")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("table.history.row.\(number)")
    }
}

/// The receipt as a plain ruled list in the panel; the same facts as the classic till slip, from the same `TableReceipt`.
struct BKRoundtableReceipt: View {
    let receipt: TableReceipt
    /// The shown run, so failed calls are worded from the stop reason in the record.
    var run: TableRun?
    var euroRate: EuroRate?

    private func line(_ left: String, _ right: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(left).font(BKType.body()).foregroundStyle(BKColor.ink2)
            Spacer(minLength: 6)
            Text(right).font(BKType.mono(BKSize.labelLarge)).foregroundStyle(BKColor.ink).multilineTextAlignment(.trailing)
        }
    }
    private func small(_ text: String, _ color: Color = BKColor.ink2) -> some View {
        Text(text).font(BKType.small).foregroundStyle(color).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: BKSpace.s6) {
            line("State", receipt.state)
            line("Calls", "\(receipt.calls.reduce(0) { $0 + $1.count })")
            ForEach(receipt.calls, id: \.provider) { line("  " + $0.provider.rawValue, "\($0.count)") }
            line("OpenRouter", receipt.cost(rate: euroRate))
            line("Call time", String(format: "%.1f s", receipt.seconds))
            let tokens = RoundtableNumber.tokens(receipt.tokens, usageUnknown: receipt.usageUnknown).components(separatedBy: "; ")
            line("Tokens", tokens[0])
            if tokens.count > 1 { small(tokens[1].prefix(1).uppercased() + tokens[1].dropFirst() + ".") }
            if !receipt.skipped.isEmpty { small("Skipped", BKColor.ink); ForEach(receipt.skipped, id: \.self) { small($0.hasPrefix("Evidence:") ? "Evidence: There is no evidence check in this version." : $0) } }
            if !receipt.waits.isEmpty || !receipt.swaps.isEmpty || receipt.partiallySubstituted {
                small("Waits and swaps", BKColor.ink)
                ForEach(receipt.waits, id: \.self) { small($0) }
                ForEach(receipt.swaps, id: \.self) { small($0) }
                if receipt.partiallySubstituted { small("Partially substituted.") }
            }
            if !receipt.failures.isEmpty {
                // A call the owner's Cancel cut off is not a failure: neutral heading, red only for real failures.
                small(failureHeading, stoppedByOwner ? BKColor.ink : BKColor.state(.failed))
                ForEach(Array(failureTexts.enumerated()), id: \.offset) { _, text in small(text) }
            }
            small("Left this Mac", BKColor.ink)
            ForEach(receipt.leftMac, id: \.self) { small($0) }
        }
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(summary)
        .accessibilityIdentifier("table.receipt")
    }

    private var stoppedByOwner: Bool {
        run.map { RoundtableRunSummary.failuresAllStoppedByOwner(run: $0, receipt: receipt) } ?? false
    }
    private var failureHeading: String {
        run.map { RoundtableRunSummary.failureHeading(run: $0, receipt: receipt) } ?? "Failed calls"
    }

    private var failureTexts: [String] {
        if let run { return RoundtableRunSummary.failureLines(run: run, receipt: receipt) }
        return receipt.failures.map { $0.sentence + " " + $0.action }
    }

    private var summary: String {
        var parts = ["Receipt", "state \(receipt.state)", "\(receipt.calls.reduce(0) { $0 + $1.count }) calls",
                     "OpenRouter \(receipt.cost(rate: euroRate))", String(format: "%.1f seconds of call time", receipt.seconds)]
        parts += receipt.skipped.map { "skipped " + $0 }
        parts += receipt.waits + receipt.swaps
        parts += failureTexts.map { (stoppedByOwner ? "stopped by you: " : "failed: ") + $0 }
        parts += receipt.leftMac.map { "left this Mac: " + $0 }
        return parts.joined(separator: ". ")
    }
}

// MARK: - Result document

/// The saved result: answer, sections, disagreements, claims with their marks, sources, and the result actions.
struct BKRoundtableResult: View {
    @ObservedObject var table: TableController
    @ObservedObject var library: RoundtableLibrary
    let run: TableRun
    @State private var notice = ""
    @State private var followUp: FollowUpSourceReview?
    @State private var followUpTask: Task<Void, Never>?
    @EnvironmentObject private var settings: WorkspaceSettings

    private var decided: Bool { table.hasDecision(in: library) }
    private var final: Bool { run.state == .complete }

    var body: some View {
        if let result = TableResultModel(run: run) {
            VStack(alignment: .leading, spacing: BKSpace.s16) {
                document(result).accessibilityElement(children: .contain).accessibilityIdentifier("table.result")
                actions
                if let refusal = table.fixtureRefusal {
                    Text(refusal).font(BKType.small).foregroundStyle(BKColor.ink2).accessibilityIdentifier("table.fixtureRefusal")
                }
                if !notice.isEmpty {
                    Text(notice).font(BKType.small).foregroundStyle(BKColor.ink).textSelection(.enabled).accessibilityIdentifier("table.notice")
                }
            }
            .sheet(item: $followUp) { RoundtableFollowUpSheet(library: library, selection: $0) }
            .onDisappear { followUpTask?.cancel(); followUpTask = nil }
        }
    }

    private func heading(_ text: String) -> some View { BKSectionLabel(text: text).padding(.top, BKSpace.s4) }

    private func document(_ result: TableResultModel) -> some View {
        VStack(alignment: .leading, spacing: BKSpace.s10) {
            Text(result.title).font(BKType.bold(BKSize.question)).foregroundStyle(BKColor.ink).accessibilityAddTraits(.isHeader)
            if result.partiallySubstituted {
                Text("Partially substituted: a drafter or the editor is not the model the table started with.")
                    .font(BKType.small).foregroundStyle(BKColor.ink2)
            }
            heading("Answer")
            BKSafeText(text: result.answer, font: BKType.chat)
            ForEach(Array(result.sections.enumerated()), id: \.offset) { _, section in
                heading(section.heading)
                BKSafeText(text: section.body)
            }
            if !result.ideas.isEmpty {
                heading("Ideas")
                ForEach(Array(result.ideas.enumerated()), id: \.offset) { _, idea in BKSafeText(text: "**\(idea.title)** \(idea.pitch)") }
            }
            if !result.shortlist.isEmpty { heading("Shortlist"); ForEach(result.shortlist, id: \.self) { BKSafeText(text: "- " + $0) } }
            if let pick = result.pick { heading("Pick"); BKSafeText(text: "**\(pick.title)** \(pick.reasons)") }
            if !result.risks.isEmpty { heading("Risks"); ForEach(result.risks, id: \.self) { BKSafeText(text: "- " + $0) } }
            if !result.alternatives.isEmpty { heading("Alternatives"); ForEach(result.alternatives, id: \.self) { BKSafeText(text: "- " + $0) } }
            if !result.marginNotes.isEmpty {
                heading("Margin notes: where the table disagreed")
                ForEach(result.marginNotes) { note in marginNote(note) }
            }
            if !result.claims.isEmpty {
                heading("Claims")
                ForEach(result.claims) { claim in
                    HStack(alignment: .top, spacing: BKSpace.s10) {
                        Text(claim.markLabel).font(BKType.mono(BKSize.label)).foregroundStyle(BKColor.ink2)
                            .padding(.horizontal, BKSpace.s6).padding(.vertical, BKSpace.s2).frame(width: 164, alignment: .leading)
                            .background(BKColor.raised).accessibilityHidden(true)
                        BKSafeText(text: claim.text)
                    }.accessibilityElement(children: .combine).accessibilityLabel("\(claim.markLabel): \(claim.text)")
                }
            }
            if !result.sources.isEmpty {
                heading("Sources, shown as text only")
                ForEach(Array(result.sources.enumerated()), id: \.offset) { _, source in
                    Text(verbatim: source.url + (source.quote.map { " \"\($0)\"" } ?? "")).font(BKType.mono(BKSize.label)).foregroundStyle(BKColor.ink2)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if let context = run.codeContext {
                heading("Code shared with the table")
                Text(verbatim: context.recordLines.joined(separator: "\n")).font(BKType.mono(BKSize.label)).foregroundStyle(BKColor.ink2)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("table.sharedFiles")
            }
        }
    }

    /// A disputed claim is a decision surface: notched corners, Roundtable coral. Dissent and the editor's ruling in the margin's own words.
    private func marginNote(_ note: TableResultModel.MarginNote) -> some View {
        VStack(alignment: .leading, spacing: BKSpace.s6) {
            Text("THE CLAIM IN DISPUTE").font(BKType.sectionLabel).tracking(BKSize.labelTracking).foregroundStyle(BKColor.state(.roundtable))
            BKSafeText(text: note.claimText, font: BKType.body(16))
            HStack(alignment: .firstTextBaseline, spacing: BKSpace.s6) {
                Text(note.by.isEmpty ? "A seat" : note.by).font(BKType.bold()).foregroundStyle(BKColor.ink)
                Text("disagreed: " + note.dissent).font(BKType.body()).foregroundStyle(BKColor.ink2).fixedSize(horizontal: false, vertical: true)
            }
            if let evidence = note.evidence, !evidence.isEmpty {
                Text("Evidence: " + evidence).font(BKType.body()).foregroundStyle(BKColor.ink2).fixedSize(horizontal: false, vertical: true)
            }
            Text("Editor's ruling: " + (note.ruling ?? "none recorded")).font(BKType.body()).foregroundStyle(BKColor.ink2).fixedSize(horizontal: false, vertical: true)
        }
        .textSelection(.enabled)
        .padding(BKSpace.s14).frame(maxWidth: .infinity, alignment: .leading)
        .background(BKNotchedShape().fill(BKColor.ground))
        .overlay(BKNotchedShape().stroke(BKColor.state(.roundtable), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Margin note \(note.id + 1). The claim in dispute: \(note.claimText) \(note.by.isEmpty ? "A seat" : note.by) disagreed: \(note.dissent) "
                            + (note.evidence.map { "Evidence: \($0) " } ?? "") + "Editor's ruling: \(note.ruling ?? "none recorded")")
        .accessibilityIdentifier("table.marginNote.\(note.id)")
    }

    // MARK: Actions (the classic Table screen's, unchanged in behaviour)

    private var actions: some View {
        TableWrapLayout(spacing: BKSpace.s10) {
            Button("Copy") {
                if let text = table.markdown() {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
                    notice = "Copied the Markdown."
                }
            }.bkKey(.secondary).accessibilityIdentifier("table.copy")
            Button("Save to BeanieKit outputs") {
                do { let file = try table.saveToProject(root: library.workspaceRootURL); notice = "Saved to " + Self.shortPath(file, root: library.workspaceRootURL) }
                catch { notice = "Not saved: " + error.localizedDescription }
            }
            .bkKey(.secondary).disabled(table.isFixture)
            .help(table.fixtureRefusal ?? "Writes the Markdown into outputs/roundtable/ in the BeanieKit folder: " + library.workspaceRootURL.appendingPathComponent("outputs/roundtable").path)
            .accessibilityIdentifier("table.save")
            Button("Export Markdown…") { export() }.bkKey(.secondary).accessibilityIdentifier("table.export")
            Button("Follow up…") { openFollowUp() }
                .bkKey(.secondary).disabled(!decided || library.busy || library.liveWorkPending)
                .help(decided ? "Starts a follow-up session from the confirmed decision."
                              : "Confirm the decision first. A follow-up starts from the confirmed decision and its dissent.")
                .accessibilityIdentifier("table.followUp")
            // After a confirmed decision, a Work task can start from it (same review sheet as Classic; needs a named project).
            if decided, let work = settings.multiFileWorker(),
               let decision = library.draft.decisions?.last(where: { $0.sourceRunID == run.runID }) {
                DecisionWorkTaskButton(worker: work, library: library, decisionID: decision.id, previewRunning: false).bkKey(.secondary)
                DecisionWorkTaskStatus(worker: work)
            }
            Button(decided ? "Decision confirmed" : "Confirm decision") { Task { await table.confirmDecision(library: library) } }
                .bkKey(.secondary).disabled(decided || !final || library.busy || library.liveWorkPending || table.isFixture)
                .help(table.fixtureRefusal ?? (final ? "Records this answer and its dissent as your decision. It grants no permission to run anything."
                                                     : "Only a finished run can be confirmed."))
                .accessibilityIdentifier("table.confirmDecision")
        }
    }

    /// A path the owner can read: relative to the BeanieKit folder when it is inside it, otherwise the file name and its folder's name.
    static func shortPath(_ url: URL, root: URL) -> String {
        let file = url.standardizedFileURL.path, base = root.standardizedFileURL.path
        if file.hasPrefix(base + "/") { return String(file.dropFirst(base.count + 1)) }
        return url.deletingLastPathComponent().lastPathComponent + "/" + url.lastPathComponent
    }

    private func export() {
        guard let text = table.markdown() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = table.exportFileName()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Data(text.utf8).write(to: url, options: .atomic); notice = "Exported to " + Self.shortPath(url, root: library.workspaceRootURL) }
        catch { notice = "Not exported: " + error.localizedDescription }
    }

    private func openFollowUp() {
        guard let decision = library.draft.decisions?.last(where: { $0.sourceRunID == run.runID }) else { return }
        let current = library.draft
        followUpTask?.cancel()
        followUpTask = Task {
            if let source = await library.followUpSource(decisionID: decision.id, replacing: current), !Task.isCancelled {
                followUp = FollowUpSourceReview(source: source, decisionID: decision.id, replacing: current, hasUnsavedEdits: library.hasUnsavedChanges)
            }
        }
    }
}
