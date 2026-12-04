import Foundation

// Read-only derivations for the Workbench Roundtable "Table" view (bk2 S5). Everything here is computed from a
// stored `TableRun` and its setup; nothing calls a provider, writes, or invents a figure (docs/bk2/TRUTH_MAP.md,
// "Roundtable"). The engine and `TableStageRow` are untouched; the classic strip keeps its five folded rows.

// MARK: - Nine real stages

public struct RoundtableStageRow: Identifiable, Equatable, Sendable {
    public var stage: TableStage
    public var title: String
    public var status: TableStageStatus
    public var id: String { stage.rawValue }

    /// The engine's own order (`TableStage.allCases`): charter, draft, review, gate, challenge, evidence, edit, audit, fix.
    public static let order: [TableStage] = [.charter, .draft, .review, .gate, .challenge, .evidence, .edit, .audit, .fix]

    public static func title(_ stage: TableStage) -> String { stage.rawValue.capitalized }

    /// Four-letter labels for a narrow window; the full name stays in the help text and the accessibility label.
    public static func shortTitle(_ stage: TableStage) -> String {
        switch stage {
        case .charter: return "CHRT"; case .draft: return "DRFT"; case .review: return "REVW"; case .gate: return "GATE"
        case .challenge: return "CHAL"; case .evidence: return "EVID"; case .edit: return "EDIT"; case .audit: return "AUDT"; case .fix: return "FIX"
        }
    }

    /// Plain words for an engine skip reason. Unknown reasons keep the engine's own sentence.
    public static func skipWords(_ stage: TableStage, reason: String) -> String {
        if stage == .evidence { return "There is no evidence check in this version." }
        return reason.prefix(1).uppercased() + reason.dropFirst() + (reason.hasSuffix(".") ? "" : ".")
    }

    /// `live` is true only while this process drives the run; a run stored as `running` that nobody drives was
    /// interrupted, so its last reached stage reads as failed, never as working.
    public static func rows(run: TableRun?, setup: TableSetup?, live: Bool) -> [RoundtableStageRow] {
        guard let run else {
            return order.map { stage in
                var status = TableStageStatus.pending
                if let setup {
                    if stage == .challenge, setup.challengeRounds == 0 { status = .skipped("This tier has no challenge stage.") }
                    if stage == .audit, setup.auditorPool.isEmpty { status = .skipped("No auditor seat: code checks only.") }
                }
                return RoundtableStageRow(stage: stage, title: title(stage), status: status)
            }
        }
        func calls(_ stage: TableStage) -> [TableCall] { run.calls.filter { $0.stage == stage } }
        func touched(_ stage: TableStage) -> Bool {
            switch stage {
            case .charter: return true
            case .gate: return run.gate != nil
            case .evidence: return run.skipped.contains { $0.stage == .evidence } || !run.evidence.isEmpty
            default: return !calls(stage).isEmpty || (stage == .challenge && !run.challenge.isEmpty)
            }
        }
        let last = order.lastIndex(where: touched) ?? 0
        return order.enumerated().map { index, stage in
            let skip = run.skipped.first { $0.stage == stage }
            var status = TableStageStatus.pending
            if let skip { status = .skipped(skip.reason) }
            else if live, calls(stage).contains(where: { $0.state == .running }) { status = .active }
            else if touched(stage) {
                if index < last || run.state == .complete { status = .done }
                else if run.pause?.stage == stage { status = .failed }
                else if run.state == .running { status = live ? .active : .failed }
                else if calls(stage).contains(where: { $0.state == .failed }) { status = .failed }
                else { status = .done }
            } else if stage == .fix, run.state == .complete {
                status = .skipped(run.calls.contains(where: { $0.stage == .audit }) ? "The audit left nothing to fix." : "Nothing needed fixing.")
            }
            return RoundtableStageRow(stage: stage, title: title(stage), status: status)
        }
    }

    /// Short sentences for the stages the engine skipped, for the line under the bar.
    public static func skipNotes(_ rows: [RoundtableStageRow]) -> [String] {
        rows.compactMap { row in
            if case .skipped(let reason) = row.status { return row.title + ": " + skipWords(row.stage, reason: reason) }
            return nil
        }
    }

    /// The stage the table is working in, or the first one not yet done; nil when everything is done.
    public static func current(_ rows: [RoundtableStageRow]) -> RoundtableStageRow? {
        rows.first { $0.status == .active } ?? rows.first { $0.status == .failed }
            ?? rows.first { if case .pending = $0.status { return true }; return false }
    }
}

// MARK: - Table screen text

public enum RoundtableScreenText {
    /// "Challenge round 1 of 2", only when the run holds challenge rounds. `TableRun.challenge` is the only source.
    public static func challengeCounter(run: TableRun?) -> String? {
        guard let run, let round = run.challenge.last?.round, run.setup.challengeRounds > 0 else { return nil }
        return "challenge round \(min(round, run.setup.challengeRounds)) of \(run.setup.challengeRounds)"
    }

    /// The big line on the table screen: the stage that is working, or what the run is.
    public static func headline(run: TableRun?, live: Bool, rows: [RoundtableStageRow]) -> String {
        guard let run else { return "NO RUN YET" }
        if live { return (RoundtableStageRow.current(rows)?.title ?? "Working").uppercased() }
        switch run.shownState {
        case .complete: return "FINISHED"
        case .paused: return "PAUSED"
        case .cancelled: return "CANCELLED"
        case .interrupted: return "INTERRUPTED"
        case .usageLimit, .usageUnknown: return "STOPPED"
        case .failed: return "STOPPED"
        case .running: return "INTERRUPTED"
        }
    }
}

// MARK: - Seat readout

public enum RoundtableSeatReadout {
    public enum State: String, Sendable { case empty, ready, waiting, working, failed, done, notReached, notYet, stopped }

    /// `working` and `failed` come from `TableController.chairActivity`. Before a run a seat is only "ready".
    /// `live` is true while this process drives the run. A run that ended before this seat's turn (cancelled, failed,
    /// out of caps, or stored as running with nobody driving it) leaves the seat "not reached", never "waiting".
    public static func state(seat: UUID?, run: TableRun?, working: Bool, failed: Bool, live: Bool = true) -> State {
        guard let seat else { return .empty }
        if working { return .working }
        // A call cut off by the owner's Cancel is saved as failed; the seat says who stopped it.
        if failed { return run?.shownState == .cancelled ? .stopped : .failed }
        guard let run else { return .ready }
        if run.calls.contains(where: { $0.seat == seat && $0.state == .succeeded }) { return .done }
        if run.state == .complete { return .ready }
        if run.state == .paused { return .notYet }
        if run.state == .running && live { return .waiting }
        return .notReached
    }

    public static func words(_ state: State) -> String {
        switch state {
        case .empty: return "empty"
        case .ready: return "ready"
        case .waiting: return "waiting its turn"
        case .working: return "working"
        case .failed: return "failed"
        case .done: return "done"
        case .notReached: return "not reached"
        case .notYet: return "not reached yet"
        case .stopped: return "stopped by you"
        }
    }

    /// What this seat's calls cost in USD, or nil when no call reported a cost (subscription and local seats do not).
    public static func costUSD(seat: UUID?, run: TableRun?) -> Double? {
        guard let seat, let run else { return nil }
        let costs = run.calls.filter { $0.seat == seat && $0.reused != true }.compactMap(\.costUSD)
        return costs.isEmpty ? nil : costs.reduce(0, +)
    }

    public static func callCount(seat: UUID?, run: TableRun?) -> Int {
        guard let seat, let run else { return 0 }
        return run.calls.filter { $0.seat == seat }.count
    }
}

// MARK: - Seat of a stored run

/// The editor and auditor a stored run actually used. `TableController.displaySeat` resolves them only while a run is
/// going; afterwards it falls back to the first pool entry, so the Table view resolves from the run it shows.
public enum RoundtableSeatResolver {
    /// The run's own editor or auditor seat; nil for drafters, when no run is shown, or when the engine never chose one.
    public static func storedSeat(role: TableChairRole, run: TableRun?) -> TableSeat? {
        guard let run else { return nil }
        let id: UUID?
        switch role {
        case .drafter: return nil
        case .editor: id = run.editor
        case .auditor: id = run.auditor
        }
        return id.flatMap { id in run.setup.allSeats.first { $0.id == id } }
    }

    /// Whether the stored seat's last call in its own stages failed, or the run paused on it.
    public static func failed(role: TableChairRole, seat: UUID, run: TableRun) -> Bool {
        let stages: Set<TableStage>
        switch role {
        case .drafter: stages = [.draft, .review, .challenge]
        case .editor: stages = [.edit, .fix]
        case .auditor: stages = [.audit]
        }
        var failed = run.calls.last { stages.contains($0.stage) && $0.seat == seat }?.state == .failed
        if let pause = run.pause, pause.seat == seat, stages.contains(pause.stage) { failed = true }
        return failed
    }
}

// MARK: - Run summary lines

public enum RoundtableRunSummary {
    private static func list(_ titles: [String]) -> String {
        titles.count <= 1 ? titles.joined() : titles.dropLast().joined(separator: ", ") + " and " + titles.last!
    }

    /// Who or what stopped a run that did not finish, in words taken from the stored state and error.
    public static func stopReason(run: TableRun) -> String? {
        switch run.shownState {
        case .complete, .paused: return nil
        case .cancelled: return "You cancelled this run."
        case .interrupted: return "This run was interrupted before it ended."
        case .usageLimit:
            return "A cap stopped this run" + (run.error.map { ": " + $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) } ?? "") + "."
        case .usageUnknown: return "This run stopped because a provider did not report its usage."
        case .failed: return "A failed call stopped this run."
        case .running: return "This run was interrupted before it ended."
        }
    }

    /// One line under the run strip for a run that ended without finishing: what stopped it, what is kept, what to do.
    /// `resumable` is true when the strip offers Resume run for this run.
    public static func terminalLine(run: TableRun, rows: [RoundtableStageRow], resumable: Bool) -> String? {
        guard let reason = stopReason(run: run) else { return nil }
        let kept = rows.filter { $0.status == .done }.map(\.title)
        let keptText = kept.isEmpty ? "Nothing was finished." : "Kept: " + list(kept) + "."
        let next = resumable ? "Resume run carries on, or Convene to start a new run." : "Convene to start a new run."
        return [reason, keptText, next].joined(separator: " ")
    }

    /// One line for a finished run with an answer.
    public static func finishedLine(run: TableRun) -> String? {
        guard run.state == .complete, run.edit != nil else { return nil }
        return "Next: read the answer, copy or export it, or Convene to start a new run."
    }

    /// The first words of the stored question, to tell runs of one session apart.
    public static func questionSnippet(run: TableRun, limit: Int = 32) -> String {
        let flat = run.question.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard flat.count > limit else { return flat }
        let cut = flat.prefix(limit)
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
    }

    /// "2 challenge rounds", only from the stored challenge rounds.
    public static func challengeNote(run: TableRun) -> String? {
        run.challenge.isEmpty ? nil : "\(run.challenge.count) challenge round" + (run.challenge.count == 1 ? "" : "s")
    }

    /// Failed calls worded from the record: a call that was cut off by the owner's cancel says so, instead of the
    /// generic "the table made a call it did not plan".
    public static func failureLines(run: TableRun, receipt: TableReceipt) -> [String] {
        receipt.failures.enumerated().map { index, failure in
            if stoppedByOwner(run: run, failureIndex: index) {
                return "A call was stopped when you cancelled the run. Its usage is unknown. Nothing to do."
            }
            return failure.sentence + " " + failure.action
        }
    }

    /// Whether the receipt's failure at `failureIndex` is a call the owner's Cancel cut off: the run is cancelled and
    /// the matching failed call carries no error code of its own.
    private static func stoppedByOwner(run: TableRun, failureIndex index: Int) -> Bool {
        let failed = run.calls.filter { $0.state == .failed }
        return run.state == .cancelled && failed.indices.contains(index) && failed[index].errorCode == nil
    }

    /// True when the receipt lists failed calls and every one of them was cut off by the owner's Cancel.
    public static func failuresAllStoppedByOwner(run: TableRun, receipt: TableReceipt) -> Bool {
        !receipt.failures.isEmpty && receipt.failures.indices.allSatisfy { stoppedByOwner(run: run, failureIndex: $0) }
    }

    /// The receipt's heading over its failed calls: "Stopped by you" when the owner's Cancel cut off every one,
    /// otherwise "Failed calls".
    public static func failureHeading(run: TableRun, receipt: TableReceipt) -> String {
        failuresAllStoppedByOwner(run: run, receipt: receipt) ? "Stopped by you" : "Failed calls"
    }
}

// MARK: - Number words

public enum RoundtableNumber {
    /// "100 000": groups of three digits with a no-break space, as the approval sheet's caps read.
    public static func grouped(_ value: Int) -> String {
        let digits = String(abs(value))
        var out = ""
        for (offset, ch) in digits.reversed().enumerated() {
            if offset > 0, offset % 3 == 0 { out.append("\u{00A0}") }
            out.append(ch)
        }
        return (value < 0 ? "-" : "") + String(out.reversed())
    }

    /// Seconds under a minute, whole minutes when exact, otherwise "1 min 30 s".
    public static func duration(seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) s" }
        let minutes = seconds / 60, rest = seconds % 60
        return rest == 0 ? "\(minutes) min" : "\(minutes) min \(rest) s"
    }

    /// "at least 3 600; some calls did not report usage", or the plain figure when every call reported.
    public static func tokens(_ total: Int, usageUnknown: Bool) -> String {
        usageUnknown ? "at least \(grouped(total)); some calls did not report usage" : grouped(total)
    }
}

// MARK: - Claims panel

public struct RoundtableClaimSummary: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public var mark: ClaimMark
        public var name: String
        public var count: Int
        public var id: String { mark.rawValue }
    }
    public var rows: [Row]
    public var total: Int
    /// Disagreements the editor kept in the margin. They are notes, not a fifth mark.
    public var marginNotes: Int

    /// Hidden before the edit stage: there are no claims until the editor has written them.
    public static func make(run: TableRun?) -> RoundtableClaimSummary? {
        guard let run, let result = TableResultModel(run: run) else { return nil }
        let order: [ClaimMark] = [.verifiedSource, .reasoned, .agreedUnverified, .notVerified]
        let rows = order.map { mark in Row(mark: mark, name: TableResultModel.label(mark), count: result.claims.filter { $0.mark == mark }.count) }
        return RoundtableClaimSummary(rows: rows, total: result.claims.count, marginNotes: result.marginNotes.count)
    }
}

// MARK: - Budget

public enum RoundtableBudget {
    /// The caps the approval sheet shows, as one line each. Before and during a run only; no figure for "spent so far".
    public static func capLines(limits: TableLimits, euro: (Double) -> String) -> [(label: String, value: String)] {
        var lines = [("Calls", "up to \(limits.maxCalls)"),
                     ("Per call", RoundtableNumber.duration(seconds: limits.perCallSeconds)),
                     ("In total", RoundtableNumber.duration(seconds: limits.totalSeconds)),
                     ("Tokens", "stop at " + RoundtableNumber.grouped(limits.tokenStop))]
        lines.append(("OpenRouter cap", limits.maxCostUSD.map(euro) ?? "no dollar cost"))
        return lines
    }

    /// One short sentence of the caps for the line next to Resume run.
    public static func capSummary(limits: TableLimits, euro: (Double) -> String) -> String {
        "up to \(limits.maxCalls) calls, " + RoundtableNumber.duration(seconds: limits.totalSeconds) + " in total, stop at "
            + RoundtableNumber.grouped(limits.tokenStop) + " tokens" + (limits.maxCostUSD.map { ", OpenRouter cap " + euro($0) } ?? "")
    }
}
