import SwiftUI
import AppKit
import UniformTypeIdentifiers
import BeanieKitCore

private struct SafeText: View {
    let text: String
    var font: Font = WorkshopType.body
    var body: some View {
        Text(TableSafeText.render(text)).font(font).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }
}

struct TableResultView: View {
    @ObservedObject var table: TableController
    @ObservedObject var library: RoundtableLibrary
    let run: TableRun
    @State private var notice = ""
    @State private var followUp: FollowUpSourceReview?
    @State private var followUpTask: Task<Void, Never>?

    private var decided: Bool { table.hasDecision(in: library) }
    private var final: Bool { run.state == .complete }

    var body: some View {
        if let result = TableResultModel(run: run) {
            VStack(alignment: .leading, spacing: 14) {
                Divider()
                document(result).accessibilityElement(children: .contain).accessibilityIdentifier("table.result")
                TableReceiptView(receipt: TableReceipt(run: run), euroRate: table.euroRate)
                actions
                if let refusal = table.fixtureRefusal {
                    Text(refusal).font(WorkshopType.caption).foregroundStyle(TablePalette.brass).accessibilityIdentifier("table.fixtureRefusal")
                }
                if !notice.isEmpty { Text(notice).font(WorkshopType.caption).foregroundStyle(TablePalette.teal).textSelection(.enabled).accessibilityIdentifier("table.notice") }
            }
            .sheet(item: $followUp) { RoundtableFollowUpSheet(library: library, selection: $0) }
            .onDisappear { followUpTask?.cancel(); followUpTask = nil }
        }
    }

    // MARK: Document

    private func document(_ result: TableResultModel) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(result.title).font(WorkshopType.heading).foregroundStyle(WorkshopTheme.ink)
                .accessibilityAddTraits(.isHeader)
            if result.partiallySubstituted {
                Text("Partially substituted: a drafter or the editor is not the model the table started with.")
                    .font(WorkshopType.caption).foregroundStyle(TablePalette.brass)
            }
            heading("Answer")
            SafeText(text: result.answer)
            ForEach(Array(result.sections.enumerated()), id: \.offset) { _, section in
                heading(section.heading)
                SafeText(text: section.body)
            }
            if !result.ideas.isEmpty {
                heading("Ideas")
                ForEach(Array(result.ideas.enumerated()), id: \.offset) { _, idea in SafeText(text: "**\(idea.title)** \(idea.pitch)") }
            }
            if !result.shortlist.isEmpty { heading("Shortlist"); ForEach(result.shortlist, id: \.self) { SafeText(text: "- " + $0) } }
            if let pick = result.pick { heading("Pick"); SafeText(text: "**\(pick.title)** \(pick.reasons)") }
            if !result.risks.isEmpty { heading("Risks"); ForEach(result.risks, id: \.self) { SafeText(text: "- " + $0) } }
            if !result.alternatives.isEmpty { heading("Alternatives"); ForEach(result.alternatives, id: \.self) { SafeText(text: "- " + $0) } }
            if !result.marginNotes.isEmpty {
                heading("Margin notes: where the table disagreed")
                ForEach(result.marginNotes) { note in marginNote(note) }
            }
            if !result.claims.isEmpty {
                heading("Claims")
                ForEach(result.claims) { claim in
                    HStack(alignment: .top, spacing: 8) {
                        MarkChip(mark: claim.mark)
                        SafeText(text: claim.text)
                    }.accessibilityElement(children: .combine).accessibilityLabel("\(claim.markLabel): \(claim.text)")
                }
            }
            if !result.sources.isEmpty {
                heading("Sources, shown as text only")
                ForEach(Array(result.sources.enumerated()), id: \.offset) { _, source in
                    Text(verbatim: source.url + (source.quote.map { " \"\($0)\"" } ?? "")).font(WorkshopType.caption).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(WorkshopType.heading).foregroundStyle(TablePalette.brass).accessibilityAddTraits(.isHeader).padding(.top, 4)
    }

    private func marginNote(_ note: TableResultModel.MarginNote) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Rectangle().fill(TablePalette.brass).frame(width: 4)
            VStack(alignment: .leading, spacing: 4) {
                Text("About: " + note.claimText).font(WorkshopType.captionStrong)
                Text((note.by.isEmpty ? "A seat" : note.by) + " disagreed: " + note.dissent).font(WorkshopType.caption)
                if let evidence = note.evidence, !evidence.isEmpty { Text("Evidence: " + evidence).font(WorkshopType.caption) }
                Text("Editor's ruling: " + (note.ruling ?? "none recorded")).font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
            }
            .padding(8).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
        }
        .background(TablePalette.panel)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Margin note \(note.id + 1). About: \(note.claimText) \(note.by.isEmpty ? "A seat" : note.by) disagreed: \(note.dissent) "
                            + (note.evidence.map { "Evidence: \($0) " } ?? "") + "Editor's ruling: \(note.ruling ?? "none recorded")")
        .accessibilityIdentifier("table.marginNote.\(note.id)")
    }

    // MARK: Actions

    private var actions: some View {
        TableWrapLayout(spacing: 10) {
            Button("Copy") {
                if let text = table.markdown() {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
                    notice = "Copied the Markdown."
                }
            }.accessibilityIdentifier("table.copy")
            Button("Save to project") {
                do { let file = try table.saveToProject(root: library.workspaceRootURL); notice = "Saved to " + file.path }
                catch { notice = "Not saved: " + error.localizedDescription }
            }
            .disabled(table.isFixture)
            .help(table.fixtureRefusal ?? "Writes the Markdown into outputs/roundtable/ in this workspace.")
            .accessibilityIdentifier("table.save")
            Button("Export Markdown…") { export() }.accessibilityIdentifier("table.export")
            Button("Follow up…") { openFollowUp() }
                .disabled(!decided || library.busy || library.liveWorkPending)
                .help(decided ? "Starts a follow-up session from the confirmed decision."
                              : "Confirm the decision first. A follow-up starts from the confirmed decision and its dissent.")
                .accessibilityIdentifier("table.followUp")
            Button(decided ? "Decision confirmed" : "Confirm decision") { Task { await table.confirmDecision(library: library) } }
                .workshopPrimary()
                .disabled(decided || !final || library.busy || library.liveWorkPending || table.isFixture)
                .help(table.fixtureRefusal ?? (final ? "Records this answer and its dissent as your decision. It grants no permission to run anything."
                                                     : "Only a finished run can be confirmed."))
                .accessibilityIdentifier("table.confirmDecision")
        }
    }

    private func export() {
        guard let text = table.markdown() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = table.exportFileName()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Data(text.utf8).write(to: url, options: .atomic); notice = "Exported to " + url.path }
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

private struct MarkChip: View {
    let mark: ClaimMark
    private var color: Color {
        switch mark {
        case .verifiedSource: return TablePalette.teal
        case .reasoned: return TablePalette.cream
        case .agreedUnverified: return TablePalette.brass
        case .notVerified: return TablePalette.red
        }
    }
    var body: some View {
        HStack(spacing: 5) {
            Rectangle().fill(color).frame(width: 8, height: 8)
            Text(TableResultModel.label(mark)).font(WorkshopType.micro)
        }
        .padding(.horizontal, 6).padding(.vertical, 3).frame(width: 150, alignment: .leading)
        .background(TablePalette.raised)
        .accessibilityHidden(true)
    }
}

/// The receipt, drawn as a small till slip.
struct TableReceiptView: View {
    let receipt: TableReceipt
    var euroRate: EuroRate?
    private let ink = TablePalette.charcoal

    private func line(_ left: String, _ right: String) -> some View {
        HStack(alignment: .top) { Text(left); Spacer(minLength: 8); Text(right).multilineTextAlignment(.trailing) }
    }
    private var rule: some View { Text(String(repeating: "- ", count: 24)).lineLimit(1).opacity(0.6) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("BEANIEKIT TABLE").bold().frame(maxWidth: .infinity)
            Text("receipt").frame(maxWidth: .infinity)
            rule
            line("State", receipt.state)
            line("Calls", "\(receipt.calls.reduce(0) { $0 + $1.count })")
            ForEach(receipt.calls, id: \.provider) { line("  " + $0.provider.rawValue, "\($0.count)") }
            line("Claude messages", "\(receipt.claudeMessages)")
            line("Codex messages", "\(receipt.codexMessages)")
            line("OpenRouter", receipt.cost(rate: euroRate))
            line("Call time", String(format: "%.1f s", receipt.seconds))
            line("Tokens", "\(receipt.tokens)" + (receipt.usageUnknown ? " +?" : ""))
            if !receipt.skipped.isEmpty {
                rule
                Text("SKIPPED")
                ForEach(receipt.skipped, id: \.self) { Text("  " + $0) }
            }
            if !receipt.waits.isEmpty || !receipt.swaps.isEmpty || receipt.partiallySubstituted {
                rule
                Text("WAITS AND SWAPS")
                ForEach(receipt.waits, id: \.self) { Text("  " + $0) }
                ForEach(receipt.swaps, id: \.self) { Text("  " + $0) }
                if receipt.partiallySubstituted { Text("  partially substituted") }
            }
            if !receipt.failures.isEmpty {
                rule
                Text("FAILED CALLS")
                ForEach(Array(receipt.failures.enumerated()), id: \.offset) { _, failure in
                    Text("  " + failure.sentence)
                    Text("    " + failure.action)
                    Text("    Details: " + failure.details).opacity(0.7)
                }
            }
            rule
            Text("LEFT THIS MAC")
            ForEach(receipt.leftMac, id: \.self) { Text("  " + $0) }
        }
        .font(WorkshopType.caption).foregroundStyle(ink)
        .padding(.horizontal, 18).padding(.vertical, 16)
        .frame(maxWidth: 380, alignment: .leading)
        .background(TillSlipShape().fill(TablePalette.cream))
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(summary)
        .accessibilityIdentifier("table.receipt")
    }

    private var summary: String {
        var parts = ["Receipt", "state \(receipt.state)",
                     "\(receipt.calls.reduce(0) { $0 + $1.count }) calls", "\(receipt.claudeMessages) Claude messages",
                     "\(receipt.codexMessages) Codex messages", "OpenRouter \(receipt.cost(rate: euroRate))",
                     String(format: "%.1f seconds of call time", receipt.seconds)]
        parts += receipt.skipped.map { "skipped " + $0 }
        parts += receipt.waits + receipt.swaps
        parts += receipt.failures.map { "failed: " + $0.sentence + " " + $0.action }
        parts += receipt.leftMac.map { "left this Mac: " + $0 }
        return parts.joined(separator: ". ")
    }
}
