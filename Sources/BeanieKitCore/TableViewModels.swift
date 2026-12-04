import Foundation

// Plain value types the table interface reads. They derive everything from a TableRun and never call anything.

// MARK: - Stage strip

public enum TableStageStatus: Equatable, Sendable {
    case pending, active, done, failed
    case skipped(String)
}

public struct TableStageRow: Identifiable, Equatable, Sendable {
    public var stage: TableStage
    public var title: String
    public var status: TableStageStatus
    /// Challenge only runs when the gate opens, so the strip shows it in brackets.
    public var optional: Bool
    public var id: String { stage.rawValue }

    private static let order: [TableStage] = [.draft, .review, .challenge, .edit, .audit]
    private static let titles: [TableStage: String] = [.draft: "Drafts", .review: "Review", .challenge: "Challenge", .edit: "Edit", .audit: "Audit"]

    /// `live` is true only while this process is driving the run. A run stored as `running` that nobody is driving
    /// was interrupted, so its unfinished stage reads as failed instead of working.
    public static func rows(run: TableRun?, setup: TableSetup?, live: Bool = true) -> [TableStageRow] {
        func key(_ stage: TableStage) -> TableStage { stage == .fix ? .edit : stage }
        let lastReached = run.flatMap { run in order.lastIndex { stage in run.calls.contains { key($0.stage) == stage } } }
        return order.enumerated().map { index, stage in
            var status = TableStageStatus.pending
            if let run {
                let calls = run.calls.filter { key($0.stage) == stage }
                if let skip = run.skipped.first(where: { $0.stage == stage }) { status = .skipped(skip.reason) }
                else if live, calls.contains(where: { $0.state == .running }) { status = .active }
                else if !calls.isEmpty, let lastReached {
                    if index < lastReached || run.state == .complete { status = .done }
                    else if run.state == .running { status = live ? .active : .failed }
                    else if calls.contains(where: { $0.state == .failed }) { status = .failed }
                    else { status = .done }
                }
            } else if let setup {
                if stage == .challenge, setup.challengeRounds == 0 { status = .skipped("This tier has no challenge stage.") }
                if stage == .audit, setup.auditorPool.isEmpty { status = .skipped("No auditor seat: code checks only.") }
            }
            return TableStageRow(stage: stage, title: titles[stage] ?? stage.rawValue, status: status, optional: stage == .challenge)
        }
    }
}

// MARK: - Seat state while running

public struct TableSeatActivity: Equatable, Sendable {
    public var working: Set<UUID>
    public var failed: Set<UUID>

    /// `live` is false for a run loaded from disk: a call still marked running then has nobody working on it.
    public init(run: TableRun?, live: Bool = true) {
        guard let run else { working = []; failed = []; return }
        working = live ? Set(run.calls.filter { $0.state == .running }.map(\.seat)) : []
        var latest: [UUID: TableCall] = [:]
        for call in run.calls { latest[call.seat] = call }
        var bad = Set(latest.values.filter { $0.state == .failed }.map(\.seat))
        if let pause = run.pause { bad.insert(pause.seat) }
        failed = bad.subtracting(working)
    }
}

// MARK: - Receipt

public struct TableReceipt: Equatable, Sendable {
    public var state: String
    public var calls: [(provider: TableProvider, count: Int)]
    public var claudeMessages: Int
    public var codexMessages: Int
    public var openRouterUSD: Double
    public var seconds: Double
    public var tokens: Int
    public var usageUnknown: Bool
    public var skipped: [String]
    public var waits: [String]
    public var swaps: [String]
    public var partiallySubstituted: Bool
    public var leftMac: [String]
    /// Each failed call with its plain sentence, what to do, and the technical text.
    public var failures: [TableFailureText]

    public static func == (a: TableReceipt, b: TableReceipt) -> Bool {
        a.state == b.state && a.calls.map { "\($0.provider)\($0.count)" } == b.calls.map { "\($0.provider)\($0.count)" }
            && a.claudeMessages == b.claudeMessages && a.codexMessages == b.codexMessages && a.openRouterUSD == b.openRouterUSD
            && a.seconds == b.seconds && a.tokens == b.tokens && a.usageUnknown == b.usageUnknown && a.skipped == b.skipped
            && a.waits == b.waits && a.swaps == b.swaps && a.partiallySubstituted == b.partiallySubstituted && a.leftMac == b.leftMac
    }

    public init(run: TableRun) {
        state = run.shownState.rawValue
        var per: [TableProvider: Int] = [:]
        var models: [TableProvider: Set<String>] = [:]
        for call in run.calls { per[call.provider, default: 0] += 1; models[call.provider, default: []].insert(call.requestedModel) }
        calls = TableProvider.allCases.compactMap { provider in per[provider].map { (provider, $0) } }
        claudeMessages = per[.claude] ?? 0
        codexMessages = per[.codex] ?? 0
        openRouterUSD = run.calls.filter { $0.provider == .openrouter }.compactMap(\.costUSD).reduce(0, +)
        seconds = run.calls.map(\.seconds).reduce(0, +)
        tokens = run.calls.compactMap(\.tokens).reduce(0, +)
        usageUnknown = run.usageUnknown
        skipped = run.skipped.map { "\($0.stage.rawValue.capitalized): \($0.reason)" }
        waits = run.waits.map { "\($0.model) waited \($0.seconds) s at \($0.stage.rawValue) (\($0.reason))" }
        swaps = run.substitutions.map { sub in
            switch sub.kind {
            case .drop: return "\(sub.fromModel) dropped at \(sub.stage.rawValue)"
            case .swap: return "\(sub.fromModel) swapped for \(sub.replacement?.model ?? "another model") at \(sub.stage.rawValue)"
            }
        }
        // The key the owner actually has: the run's own state decides, never a default.
        let next: TableFailureText.NextKey
        if run.state == .paused { next = run.pause != nil ? .pauseOptions : .resumeRun }
        else if [.interrupted, .usageLimit, .usageUnknown, .failed].contains(run.shownState) { next = .resumeRun }
        else { next = .none }
        failures = run.calls.filter { $0.state == .failed }.map { call in
            let error = call.error ?? ""
            if call.errorCode == nil, error.hasPrefix("Interrupted") || error.contains("Cancelled") {
                return TableFailureText(sentence: "This call was stopped before a reply was recorded, so its usage is unknown.",
                                        action: "Nothing to do. The receipt counts it as usage unknown.", details: error)
            }
            let code = call.errorCode ?? (error.hasPrefix("Unusable reply") ? "invalidReply" : "unexpected")
            return TableFailureText.forCall(code: code, provider: call.provider, model: call.requestedModel, details: call.error ?? "", resetsAt: nil, next: next)
        }
        partiallySubstituted = run.partiallySubstituted
        var left: [String] = []
        if let n = per[.claude] { left.append("Anthropic, through your Claude subscription: \(n) call\(n == 1 ? "" : "s")") }
        if let n = per[.codex] { left.append("OpenAI, through your Codex login: \(n) call\(n == 1 ? "" : "s")") }
        if let n = per[.openrouter] {
            left.append("OpenRouter (\((models[.openrouter] ?? []).sorted().joined(separator: ", "))): \(n) call\(n == 1 ? "" : "s")")
        }
        if let n = per[.ollama] { left.append("Stayed on this Mac, local: \(n) call\(n == 1 ? "" : "s")") }
        if left.isEmpty { left.append("Nothing was sent") }
        leftMac = left
    }

    public func cost(rate: EuroRate?) -> String { TableMoney.text(usd: openRouterUSD, rate: rate) }
}

// MARK: - Result document

public struct TableResultModel: Equatable, Sendable {
    public struct Claim: Identifiable, Equatable, Sendable {
        public var id: Int
        public var text: String
        public var mark: ClaimMark
        public var sources: [TableSource]
        public var markLabel: String { TableResultModel.label(mark) }
    }
    public struct MarginNote: Identifiable, Equatable, Sendable {
        public var id: Int
        public var claimRef: String
        public var claimText: String
        public var by: String
        public var dissent: String
        public var evidence: String?
        public var ruling: String?
    }

    public var title: String
    public var answer: String
    public var sections: [EditSection]
    public var claims: [Claim]
    public var risks: [String]
    public var alternatives: [String]
    public var ideas: [TableIdea]
    public var shortlist: [String]
    public var pick: EditPick?
    public var sources: [TableSource]
    public var marginNotes: [MarginNote]
    public var partiallySubstituted: Bool

    public static func label(_ mark: ClaimMark) -> String {
        switch mark {
        case .verifiedSource: return "Verified source"
        case .reasoned: return "Reasoned"
        case .agreedUnverified: return "Agreed, not verified"
        case .notVerified: return "Not verified"
        }
    }

    public init?(run: TableRun) {
        guard let edit = run.edit else { return nil }
        title = edit.title.isEmpty ? "Table result" : edit.title
        answer = edit.answer; sections = edit.sections
        claims = edit.claims.enumerated().map { i, claim in
            Claim(id: i, text: claim.text, mark: run.marks.indices.contains(i) ? run.marks[i] : .reasoned, sources: claim.sources)
        }
        risks = edit.risks; alternatives = edit.alternatives
        ideas = edit.ideas ?? []; shortlist = edit.shortlist ?? []; pick = edit.pick
        var seen = Set<String>(), list: [TableSource] = []
        for claim in edit.claims { for source in claim.sources where seen.insert(source.url).inserted { list.append(source) } }
        sources = list
        marginNotes = edit.marginNotes.enumerated().map { i, note in
            MarginNote(id: i, claimRef: note.claim, claimText: Self.claimText(note.claim, run: run), by: note.by,
                       dissent: note.dissent, evidence: note.evidence, ruling: note.ruling)
        }
        partiallySubstituted = run.partiallySubstituted
    }

    /// The original draft claim a margin note points at (`B.2`), or the ref text when it cannot be resolved.
    static func claimText(_ ref: String, run: TableRun) -> String {
        var candidate = ref
        if TableRef.parse(ref) == nil,
           let match = ref.range(of: #"[A-Za-z]\.i?\d+"#, options: .regularExpression) { candidate = String(ref[match]) }
        guard let key = TableGate.resolve(candidate, labels: run.editLabels, drafts: run.drafts),
              let draft = run.drafts.first(where: { $0.seat == key.seat }) else { return ref }
        if key.idea { return draft.payload.ideas?[key.index - 1].title ?? ref }
        if key.index == 0 { return draft.payload.answer }
        return draft.payload.claims[key.index - 1].text
    }
}
