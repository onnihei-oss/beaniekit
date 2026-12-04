import Foundation

/// A read-only projection of the fixed pilot's two independent turns from one saved run.
public struct SavedProposalComparison: Equatable, Sendable {
    public let run: LiveRunResult
    public let product: LiveTurn?
    public let engineering: LiveTurn?

    public init(run: LiveRunResult) {
        self.run = run
        if run.team != nil {
            product = run.turns.first { $0.role == "Independent proposal 1" }
            engineering = run.turns.first { $0.role == "Independent proposal 2" }
            return
        }
        // Never substitute a critique or brief, or silently mix different runs/questions.
        product = Self.turn(run, at: 0, provider: "claude", role: "Independent product proposal")
        engineering = Self.turn(run, at: 1, provider: "codex", role: "Independent engineering proposal")
    }
    private static func turn(_ run: LiveRunResult, at index: Int, provider: String, role: String) -> LiveTurn? {
        guard run.turns.indices.contains(index) else { return nil }
        let turn = run.turns[index]
        return turn.provider == provider && turn.role == role ? turn : nil
    }
    public static func preferredRunID(in session: RoundtableSession) -> UUID? {
        let runs = (session.liveRuns ?? []).reversed()
        // Prefer the newest usable pair, even if a later critique failed.
        return runs.first(where: {
            let pair = Self(run: $0)
            return [pair.product, pair.engineering].allSatisfy {
                $0?.state == "succeeded" && !($0?.response.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            }
        })?.id ?? runs.first(where: {
            let pair = Self(run: $0)
            return [pair.product, pair.engineering].contains { !($0?.response.isEmpty ?? true) }
        })?.id ?? runs.first?.id
    }
}
