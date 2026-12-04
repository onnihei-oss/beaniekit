import SwiftUI
import BeanieKitCore

struct ProposalComparisonSheet: View {
    let snapshot: RoundtableSession
    @State private var selectedRunID: UUID?
    @Environment(\.dismiss) private var dismiss

    init(snapshot: RoundtableSession) {
        self.snapshot = snapshot
        _selectedRunID = State(initialValue: SavedProposalComparison.preferredRunID(in: snapshot))
    }
    private var selected: SavedProposalComparison? {
        snapshot.liveRuns?.first(where: { $0.id == selectedRunID }).map { SavedProposalComparison(run: $0) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Compare saved proposals").font(WorkshopType.title)
            Text("Saved replies only; no new model calls. Opinions remain unverified. Comparison does not confirm a decision or grant execution permission.")
                .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
            if let comparison = selected {
                Picker("Saved run", selection: $selectedRunID) {
                    ForEach(Array((snapshot.liveRuns ?? []).enumerated()).reversed(), id: \.element.id) { index, run in
                        Text("Run \(index + 1) · \(run.state) · \(run.id.uuidString.prefix(8))").tag(Optional(run.id))
                    }
                }.accessibilityIdentifier("comparison.run")
                Text("Original run question · \(comparison.run.objective)").font(WorkshopType.heading)
                ScrollView {
                    Text(verbatim: comparison.run.question).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("comparison.question")
                }.frame(height: 62)
                HStack(alignment: .top, spacing: 14) {
                    ProposalColumn(title: comparison.run.team == nil ? "Product proposal" : "Participant 1 proposal", role: comparison.run.team?.members.first?.focus ?? "Independent product proposal", turn: comparison.product, side: "left")
                    ProposalColumn(title: comparison.run.team == nil ? "Engineering proposal" : "Participant 2 proposal", role: comparison.run.team?.members.dropFirst().first?.focus ?? "Independent engineering proposal", turn: comparison.engineering, side: "right")
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                if comparison.run.team != nil { Text("First two independent proposals from this team. All participants, review and summary remain in saved run history.").font(WorkshopType.caption) }
            } else {
                Text("No saved replies in this session. Open a session with saved run history to compare proposals.")
                    .accessibilityIdentifier("comparison.empty")
                Spacer()
            }
            HStack {
                Spacer()
                Button("Close comparison") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("comparison.close")
            }
        }.padding(24).frame(width: 900, height: 650)
    }
}

private struct ProposalColumn: View {
    let title: String
    let role: String
    let turn: LiveTurn?
    let side: String
    var body: some View {
        GroupBox(title) {
            VStack(alignment: .leading, spacing: 8) {
                Text(role).font(WorkshopType.heading)
                Text("\(turn?.provider ?? "not recorded") · requested: \(turn?.requestedModel ?? "provider default") · reported model: \(turn?.model ?? "not reported")")
                    .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                Text("Saved state: \(turn?.state ?? "not recorded") · tokens: \(turn?.tokens.map(String.init) ?? "unknown")")
                    .font(WorkshopType.caption).accessibilityIdentifier("comparison.\(side).state")
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if let turn {
                            if turn.state != "succeeded" {
                                Text("This turn did not succeed. Any text below is partial or incomplete.").foregroundStyle(BKColor.ink2)
                            }
                            if let error = turn.error { Text(verbatim: error).foregroundStyle(BKColor.state(.failed)) }
                            Text(verbatim: turn.response.isEmpty ? "No saved response text for this turn." : turn.response)
                                .accessibilityIdentifier("comparison.\(side).response")
                            ForEach(Array(turn.warnings.enumerated()), id: \.offset) { _, warning in
                                Text(verbatim: warning).font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                            }
                        } else {
                            Text("No matching saved independent proposal in this turn. A critique or decision brief is not substituted.")
                                .accessibilityIdentifier("comparison.\(side).missing")
                        }
                    }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }.accessibilityIdentifier("comparison.\(side).scroll")
            }.padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
