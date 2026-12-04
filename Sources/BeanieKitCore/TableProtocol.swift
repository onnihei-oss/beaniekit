import Foundation

// Roundtable protocol v2 ("Table"): types, bounds and parsing.
// Rules come from docs/roundtable/M1_DESIGN.md, with section 9 (revisions) overriding.
// Nothing here touches the Classic team types.

// MARK: - Enums

public enum TableProvider: String, Codable, CaseIterable, Sendable { case claude, codex, ollama, openrouter }
public enum TableMode: String, Codable, CaseIterable, Sendable { case plan, review, brainstorm, research, decide }
public enum TableTier: String, Codable, CaseIterable, Sendable { case fast, balanced, deep, `private` }
public enum TableStage: String, Codable, CaseIterable, Sendable {
    case charter, draft, review, gate, challenge, evidence, edit, audit, fix
}
public enum Effort: String, Codable, CaseIterable, Sendable { case low, medium, high }
/// How the editor combines the drafts: one draft as the spine with grafts from the others, or a fusion of all of them.
public enum TableCombine: String, Codable, CaseIterable, Sendable { case spineGraft, fuse }

// MARK: - Seats

/// A frozen copy of a lens file: only the prompt text travels with the seat.
public struct TableLens: Codable, Equatable, Sendable {
    public var id: String
    public var version: Int
    public var title: String
    public var promptText: String
    public init(id: String, version: Int, title: String, promptText: String) {
        self.id = id; self.version = version; self.title = title; self.promptText = promptText
    }
}

public struct TableSeat: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var provider: TableProvider
    public var model: String
    public var digest: String?
    public var bytes: Int64?
    public var family: String
    /// Index floor used to pick the "strongest" seat (static table in M1).
    public var strength: Int
    public var lens: TableLens?
    /// Brainstorm perspective sampling only.
    public var perspective: String?
    /// R5: overrides the role default effort.
    public var effort: Effort?

    public init(id: UUID = UUID(), provider: TableProvider, model: String, digest: String? = nil, bytes: Int64? = nil,
                family: String? = nil, strength: Int? = nil, lens: TableLens? = nil,
                perspective: String? = nil, effort: Effort? = nil) {
        self.id = id; self.provider = provider; self.model = model; self.digest = digest; self.bytes = bytes
        self.family = family ?? Self.defaultFamily(provider: provider, model: model)
        self.strength = strength ?? Self.defaultStrength(model: model)
        self.lens = lens; self.perspective = perspective; self.effort = effort
    }

    /// R10: table seats have their own allowlist; `TeamModel.validate()` is unchanged.
    public func validate() throws {
        let slashAllowed = provider == .ollama || provider == .openrouter
        guard !model.isEmpty, model.utf8.count <= 128,
              model.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                  || [45, 46, 58, 95].contains($0) || (slashAllowed && $0 == 47) }),
              model.first?.isLetter == true || model.first?.isNumber == true else {
            throw SessionStoreError.invalid("Invalid table seat model identifier.")
        }
        guard !family.isEmpty, family.utf8.count <= 64, (0...100).contains(strength),
              (perspective?.utf8.count ?? 0) <= 240,
              (lens?.promptText.utf8.count ?? 0) <= 4000, (lens?.title.utf8.count ?? 0) <= 200,
              (lens?.id.utf8.count ?? 0) <= 100 else {
            throw SessionStoreError.invalid("Invalid table seat settings.")
        }
        switch provider {
        case .ollama:
            guard let digest, digest.count == 64, digest.allSatisfy({ $0.isASCII && $0.isHexDigit }),
                  let bytes, bytes > 1_048_576 else {
                throw SessionStoreError.invalid("Local table seats need installed weight metadata.")
            }
        case .claude:
            guard digest == nil, bytes == nil,
                  ["claude-fable-", "claude-opus-", "claude-sonnet-", "claude-haiku-"].contains(where: { model.hasPrefix($0) }) else {
                throw SessionStoreError.invalid("Claude table seats must use an explicit Fable, Opus, Sonnet or Haiku model id.")
            }
        case .codex:
            guard digest == nil, bytes == nil, model.hasPrefix("gpt-") else {
                throw SessionStoreError.invalid("Codex table seats must use an explicit gpt- model id.")
            }
        case .openrouter:
            guard digest == nil, bytes == nil else { throw SessionStoreError.invalid("Invalid OpenRouter table seat.") }
            guard !model.lowercased().contains(":free") else {
                throw SessionStoreError.invalid("Free-tier models log prompts and never run.")
            }
            let parts = model.split(separator: "/", omittingEmptySubsequences: false)
            // OpenRouter's own router ("openrouter/auto") picks a model by itself; a seat names one model.
            guard parts.first.map({ $0.lowercased() != "openrouter" }) ?? true else {
                throw SessionStoreError.invalid("The OpenRouter Auto Router is not allowed; name one model.")
            }
            let ok: (Substring) -> Bool = { part in
                !part.isEmpty && part.utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0) }
            }
            guard parts.count == 2, parts.allSatisfy(ok) else {
                throw SessionStoreError.invalid("OpenRouter seats need a vendor/model id of lower-case letters, digits, . _ -.")
            }
        }
    }

    /// Family table from PLAN_V3 (roster). Correlated errors are strongest inside a family.
    public static func defaultFamily(provider: TableProvider, model: String) -> String {
        let m = model.lowercased()
        switch provider {
        case .claude: return "anthropic"
        case .codex: return "openai"
        case .ollama:
            if m.hasPrefix("qwen") { return "qwen" }
            if m.hasPrefix("gemma") { return "google" }
            if m.hasPrefix("deepseek") { return "deepseek" }
            if m.hasPrefix("llama") { return "meta" }
            return "local-" + String(m.prefix { $0 != ":" && $0 != "/" }.prefix(40))
        case .openrouter:
            let vendor = String(m.prefix { $0 != "/" })
            switch vendor {
            case "google": return "google"
            case "moonshotai": return "moonshot"
            case "qwen": return "qwen-cloud"
            case "deepseek": return "deepseek"
            case "meta", "meta-llama": return "meta"
            case "anthropic": return "anthropic"
            case "openai": return "openai"
            default: return vendor.isEmpty ? "unknown" : vendor
            }
        }
    }

    public static func defaultStrength(model: String) -> Int {
        let m = model.lowercased()
        let table: [(String, Int)] = [
            ("fable", 65), ("gpt-6.2-astra", 62), ("gemini-4-carbon", 60), ("opus", 59), ("gpt-6.2-sol", 57),
            ("gemini-4-hydrogen", 54), ("sonnet", 50), ("kimi", 46), ("qwen4-max", 43), ("muse-ember", 36),
            ("haiku", 35), ("deepseek", 33)]
        return table.first { m.contains($0.0) }?.1 ?? 30
    }
}

// MARK: - Limits and setup

public struct TableLimits: Codable, Equatable, Sendable {
    public var maxCalls: Int
    public var perCallSeconds: Int
    public var totalSeconds: Int
    public var tokenStop: Int
    public var maxCostUSD: Double?
    public init(maxCalls: Int = 12, perCallSeconds: Int = 180, totalSeconds: Int = 1800,
                tokenStop: Int = 400_000, maxCostUSD: Double? = nil) {
        self.maxCalls = maxCalls; self.perCallSeconds = perCallSeconds; self.totalSeconds = totalSeconds
        self.tokenStop = tokenStop; self.maxCostUSD = maxCostUSD
    }
    public func validate() throws {
        guard (2...48).contains(maxCalls), (30...600).contains(perCallSeconds), (60...3600).contains(totalSeconds),
              (1000...2_000_000).contains(tokenStop), maxCostUSD.map({ $0.isFinite && $0 >= 0 }) ?? true else {
            throw SessionStoreError.invalid("Invalid table limits.")
        }
    }
}

/// Per-role default effort (design §3); `TableSeat.effort` overrides it.
public struct TableEfforts: Codable, Equatable, Sendable {
    public var drafts: Effort = .medium
    public var reviews: Effort = .low
    public var editor: Effort = .high
    public var audit: Effort = .low
    public init(drafts: Effort = .medium, reviews: Effort = .low, editor: Effort = .high, audit: Effort = .low) {
        self.drafts = drafts; self.reviews = reviews; self.editor = editor; self.audit = audit
    }
}

public struct TableSetup: Codable, Equatable, Sendable {
    public var version = 1
    public var mode: TableMode
    public var tier: TableTier
    public var drafters: [TableSeat]
    /// Ordered by preference; the engine takes the first whose family differs from the spine author's.
    public var editorPool: [TableSeat]
    /// Two-seat tables: editor = `editorPool[0]`, family rule waived, the editor also picks the spine.
    public var fixedEditor: Bool
    /// First whose family differs from the editor's; empty means code checks only.
    public var auditorPool: [TableSeat]
    /// Drafter holding the challenge role; nil means auto.
    public var gavel: UUID?
    public var challengeRounds: Int
    public var highStakes: Bool
    public var allowSameFamily: Bool
    public var efforts: TableEfforts
    public var limits: TableLimits
    /// Nil means the mode default: fuse for brainstorm, spine + graft otherwise.
    public var combine: TableCombine?
    /// The owner's "Private project" chip when this setup was made. Stored so the chip comes back with the session.
    public var privateProject: Bool?

    /// The combine mode in force: the override, else the mode default.
    public var effectiveCombine: TableCombine { combine ?? (mode == .brainstorm ? .fuse : .spineGraft) }

    public init(mode: TableMode, tier: TableTier, drafters: [TableSeat], editorPool: [TableSeat],
                fixedEditor: Bool = false, auditorPool: [TableSeat] = [], gavel: UUID? = nil,
                challengeRounds: Int = 0, highStakes: Bool = false, allowSameFamily: Bool = false,
                efforts: TableEfforts = TableEfforts(), limits: TableLimits = TableLimits(), combine: TableCombine? = nil) {
        self.combine = combine
        self.mode = mode; self.tier = tier; self.drafters = drafters; self.editorPool = editorPool
        self.fixedEditor = fixedEditor; self.auditorPool = auditorPool; self.gavel = gavel
        self.challengeRounds = challengeRounds; self.highStakes = highStakes
        self.allowSameFamily = allowSameFamily; self.efforts = efforts; self.limits = limits
    }

    public var twoSeat: Bool { drafters.count == 2 }
    public var allSeats: [TableSeat] { drafters + editorPool + auditorPool }

    public func effort(for stage: TableStage, seat: TableSeat) -> Effort {
        if let own = seat.effort { return own }
        switch stage {
        case .draft: return efforts.drafts
        case .review, .challenge: return efforts.reviews
        case .edit, .fix: return efforts.editor
        case .audit: return efforts.audit
        case .charter, .gate, .evidence: return efforts.reviews
        }
    }

    public func validate() throws {
        guard version == 1, (2...4).contains(drafters.count), Set(drafters.map(\.id)).count == drafters.count,
              (1...6).contains(editorPool.count), auditorPool.count <= 6,
              Set(editorPool.map(\.id)).count == editorPool.count, Set(auditorPool.map(\.id)).count == auditorPool.count,
              (0...2).contains(challengeRounds) else {
            throw SessionStoreError.invalid("A table needs two to four drafters, an editor and valid challenge rounds.")
        }
        for seat in allSeats { try seat.validate() }
        var definitions: [UUID: TableSeat] = [:]
        for seat in allSeats {
            if let known = definitions[seat.id], known != seat {
                throw SessionStoreError.invalid("The same seat id is used for two different seat definitions.")
            }
            definitions[seat.id] = seat
        }
        try limits.validate()
        if !allowSameFamily, Set(drafters.map(\.family)).count != drafters.count {
            throw SessionStoreError.invalid("Two drafters share a model family; allow same-family seats explicitly.")
        }
        if twoSeat {
            guard fixedEditor else { throw SessionStoreError.invalid("Two-seat tables use a fixed editor that picks the spine.") }
            guard challengeRounds == 0 else { throw SessionStoreError.invalid("Two-seat tables have no challenge rounds.") }
        }
        if let gavel, !drafters.contains(where: { $0.id == gavel }) {
            throw SessionStoreError.invalid("The gavel must be one of the drafters.")
        }
        if tier == .private, allSeats.contains(where: { $0.provider != .ollama }) {
            throw SessionStoreError.invalid("The Private tier seats only local models.")
        }
        // R8: every drafter could become the spine, so an editor from another family must exist for each.
        if !fixedEditor, !allowSameFamily {
            for drafter in drafters where !editorPool.contains(where: { $0.family != drafter.family }) {
                throw SessionStoreError.invalid("No eligible editor from a family other than \(drafter.family).")
            }
        }
    }
}

// MARK: - Charter

public struct TableTopic: Codable, Equatable, Sendable {
    public var id: String
    public var text: String
    public init(id: String, text: String) { self.id = id; self.text = text }
}

public struct TableCharter: Codable, Equatable, Sendable {
    public var goal: String
    public var mode: TableMode
    public var constraints: [String]
    public var rubric: String
    public var topics: [TableTopic]

    /// Stage 0 is code only: the brief is the goal, constraint lines are lifted verbatim, and the
    /// rubric and topics come from a per-mode template (PLAN_V3, "Per mode" and Charter rows).
    public static func make(question: String, mode: TableMode) -> TableCharter {
        let prefixes = ["constraint:", "must:", "don't", "don\u{2019}t"]
        let constraints = unquoted(question).flatMap { $0.split(whereSeparator: \.isNewline) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in let low = line.lowercased(); return prefixes.contains { low.hasPrefix($0) } }
        let topics: [String], rubric: String
        switch mode {
        case .plan:
            topics = ["Recommended approach", "Milestones and first step", "Main risks", "Tests and acceptance"]
            rubric = "Recommendation, milestones, tests, risks"
        case .review:
            topics = ["Most severe findings", "Fixes", "What is fine"]
            rubric = "Findings by severity with fixes"
        case .brainstorm:
            topics = ["Range of ideas", "Shortlist", "The pick"]
            rubric = "5 to 10 ideas, shortlist, one pick with reasons"
        case .research:
            topics = ["Key findings", "Sources", "Contradictions and gaps"]
            rubric = "Findings, sources, contradictions, gaps"
        case .decide:
            topics = ["Options and criteria", "The choice", "What would change it"]
            rubric = "Decision matrix, choice, what would change it"
        }
        return TableCharter(goal: question.trimmingCharacters(in: .whitespacesAndNewlines), mode: mode,
                            constraints: Array(constraints.prefix(20)), rubric: rubric,
                            topics: topics.enumerated().map { TableTopic(id: "t\($0.offset + 1)", text: $0.element) })
    }

    /// The question's lines outside quoted source. Quoted source is the Work path's excerpt: a `SOURCE <label> · lines
    /// a–b of n` header (its hash lines may follow), then `BEGIN QUOTED SOURCE`, the excerpt and `END QUOTED SOURCE`. The
    /// header gives the excerpt's length, so exactly that many lines are skipped and a quoted line that reads
    /// `END QUOTED SOURCE` cannot end the quote early. A `BEGIN QUOTED SOURCE` without that header is ordinary text.
    static func unquoted(_ question: String) -> [String] {
        // Split on the LF scalar, as the excerpt's line count does: Swift's "\r\n" is one Character, not "\n".
        let lines = question.components(separatedBy: "\n")
        var kept: [String] = [], skip = 0, quoted = false, expected: Int?
        for line in lines {
            if skip > 0 { skip -= 1; continue }
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if quoted { if trimmed == "END QUOTED SOURCE" { quoted = false }; continue }
            if trimmed == "BEGIN QUOTED SOURCE", let count = expected { quoted = true; skip = count; expected = nil; continue }
            if trimmed.hasPrefix("SOURCE "), let range = trimmed.range(of: #"lines ([0-9]{1,5})–([0-9]{1,5}) of [0-9]{1,5}$"#, options: .regularExpression) {
                let numbers = trimmed[range].dropFirst("lines ".count).split(whereSeparator: { $0 == "–" || $0 == " " }).compactMap { Int($0) }
                if numbers.count >= 2, numbers[1] >= numbers[0] { expected = numbers[1] - numbers[0] + 1 }
            } else if !trimmed.isEmpty, !trimmed.hasPrefix("File SHA-256:"), !trimmed.hasPrefix("Excerpt SHA-256:") { expected = nil }
            kept.append(line)
        }
        return kept
    }

    public func validate() throws {
        guard !goal.isEmpty, goal.utf8.count <= 16_000, constraints.count <= 20,
              constraints.allSatisfy({ $0.utf8.count <= 4096 }), rubric.utf8.count <= 1024,
              (1...8).contains(topics.count),
              topics.enumerated().allSatisfy({ $0.element.id == "t\($0.offset + 1)" && $0.element.text.utf8.count <= 240 }) else {
            throw SessionStoreError.invalid("Invalid table charter.")
        }
    }
    public func topicID(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespaces).lowercased()
        return topics.contains { $0.id == trimmed } ? trimmed : nil
    }
}

// MARK: - Plan ticket (R2)

/// Ephemeral, like `LivePlan`: frozen setup, limits, question and charter. Never persisted;
/// every execution (first run or resume) needs a new one.
public struct TablePlan: Sendable {
    public static let maxPromptBytes = 120_000
    /// The larger limit a run with code context may use when every seat has a 200k-token window (provider checks match).
    /// The plan named folder context only; files context needs it too, because the fix prompt (drafts, the prior edit and
    /// findings) plus 24 KB of code passes 120,000 bytes for any table of three or more seats.
    public static let maxContextPromptBytes = 200_000
    public static let maxDraftContentBytes = 12_000
    public static let maxReviewBytes = 4_000

    public let id: UUID
    public let sessionID: UUID
    public let question: String
    public let setup: TableSetup
    public let charter: TableCharter
    public let resume: TableRun?
    /// How a paused run continues (M2 pause-and-ask); nil on a first run or a plain resume.
    public let choice: TableResumeChoice?
    public let worstCaseCalls: Int
    public let worstCaseEditPromptBytes: Int
    /// The owner's code context, carried by every call; kept out of the question and the charter.
    public let codeContext: TableCodeContext?
    /// Registry context windows by model id, used only to decide the prompt limit.
    public let contextWindows: [String: Int]
    /// The per-prompt byte limit for this run: 200,000 with code context and only large-window seats, else 120,000.
    public let promptLimit: Int
    /// Notes the controller found before the run (for example, map-only files that changed); a new run starts with them.
    public var startNotes: [String] = []
    public var limits: TableLimits { setup.limits }

    public static let maxQuestionBytes = 8192

    public init(sessionID: UUID, question: String, setup: TableSetup, resume: TableRun? = nil,
                choice: TableResumeChoice? = nil, id: UUID = UUID(), codeContext: TableCodeContext? = nil,
                contextWindows: [String: Int] = [:]) throws {
        try setup.validate()
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, question.utf8.count <= Self.maxQuestionBytes else {
            throw SessionStoreError.invalid("Table questions must be 1 to 8,192 bytes.")
        }
        if let choice {
            guard let resume, resume.state == .paused, let pause = resume.pause else {
                throw SessionStoreError.invalid("A resume choice needs a paused run.")
            }
            switch choice {
            case .wait: break
            case .dropSeat:
                guard pause.canDropSeat else { throw SessionStoreError.invalid("The table cannot continue without this seat: no other seat can take its place.") }
            case .swap(let seat):
                try seat.validate()
                if setup.tier == .private, seat.provider != .ollama {
                    throw SessionStoreError.invalid("The Private tier seats only local models.")
                }
            }
        }
        if let resume {
            // Limits may be raised for a resume (a cap stop is the usual reason to resume); nothing else may change.
            var frozen = resume.setup; frozen.limits = setup.limits
            guard resume.sessionID == sessionID, resume.question == question, frozen == setup,
                  resume.state != .complete, resume.state != .cancelled else {
                throw SessionStoreError.invalid("This run cannot be resumed with a changed question, setup or state.")
            }
            guard resume.codeContext == codeContext else {
                throw SessionStoreError.invalid("This run cannot be resumed with a changed code context; it keeps the code it started with.")
            }
            try resume.validate()
        }
        var seats = setup.allSeats
        if case .swap(let seat)? = choice { seats.append(seat) }
        // A resume keeps the windows recorded when the run started; a newer registry may only add to them.
        let contextWindows = (resume?.contextWindows ?? [:]).merging(contextWindows) { max($0, $1) }
        let limit = try Self.checkContext(codeContext, seats: seats, windows: contextWindows)
        let charter = resume?.charter ?? TableCharter.make(question: question, mode: setup.mode)
        try charter.validate()
        let n = setup.drafters.count, challengeCalls = setup.challengeRounds * n
        // Every call may need one repair; the conditional fix pass counts as a call too.
        let calls = 2 * (n + n + challengeCalls + 1 + (setup.auditorPool.isEmpty ? 0 : 1) + 1)
        if resume == nil, calls > setup.limits.maxCalls {
            throw SessionStoreError.invalid(calls <= 48
                ? "Worst case is \(calls) calls including repairs and the fix pass, above the limit of \(setup.limits.maxCalls): raise the call limit to \(calls) or choose fewer seats."
                : "Worst case is \(calls) calls, more than any limit allows: choose fewer seats or challenge rounds.")
        }
        let estimate = try Self.promptEstimate(setup: setup, charter: charter, context: codeContext, limit: limit)
        self.id = id; self.sessionID = sessionID; self.question = question; self.setup = Self.capped(setup); self.charter = charter
        self.resume = resume; self.choice = choice; worstCaseCalls = calls; worstCaseEditPromptBytes = estimate
        self.codeContext = codeContext; self.contextWindows = contextWindows; promptLimit = limit
    }

    /// Validates the context against the seats and returns the prompt limit. Local seats take picked files only
    /// (8,000 bytes); the 200,000-byte limit needs code context and a 200k-token window on every seat.
    static func checkContext(_ context: TableCodeContext?, seats: [TableSeat], windows: [String: Int]) throws -> Int {
        guard let context else { return maxPromptBytes }
        try context.validate()
        if let refusal = context.refusal(for: seats) { throw SessionStoreError.invalid(refusal) }
        guard seats.allSatisfy({ $0.provider != .ollama && TableCodeContext.windowTokens($0, windows: windows) >= TableCodeContext.largeWindowTokens })
        else { return maxPromptBytes }
        return maxContextPromptBytes
    }

    /// The prompt limit a setup would get with this context, for the sheet; nil when the context is refused.
    public static func promptLimit(context: TableCodeContext?, seats: [TableSeat], windows: [String: Int]) -> Int? {
        try? checkContext(context, seats: seats, windows: windows)
    }

    /// A setup with an OpenRouter seat always carries a per-run cost cap: the owner's, else the tier's
    /// (Fast 0.05, Balanced 0.40, Deep 1.50, anything else 0.40).
    static func capped(_ setup: TableSetup) -> TableSetup {
        guard setup.limits.maxCostUSD == nil, setup.allSeats.contains(where: { $0.provider == .openrouter }) else { return setup }
        var next = setup
        next.limits.maxCostUSD = TablePreflight.tierCapUSD(setup.tier) ?? 0.40
        return next
    }

    /// What the fix prompt may carry of the audit findings: twenty findings of 600 bytes, or, with code context, the larger
    /// audit reply plus the numbering and tags the fix prompt adds to each of twenty findings.
    static func findingsBytes(hasContext: Bool) -> Int {
        hasContext ? AuditPayload.maxContextReplyBytes + 20 * 48 : 20 * 600
    }

    /// R1: drafters x 12 KB + reviewers x 4 KB + challenge calls x 4 KB + charter (+ fixed overhead) + code context; the
    /// fix prompt carries the drafts, the prior edit as JSON, up to twenty findings and the context. Throws when the larger
    /// exceeds the limit. A repair resends the whole prompt, so it is the same size.
    static func promptEstimate(setup: TableSetup, charter: TableCharter, context: TableCodeContext? = nil, limit: Int = maxPromptBytes) throws -> Int {
        let findingsBytes = Self.findingsBytes(hasContext: context != nil)
        let n = setup.drafters.count, challengeCalls = setup.challengeRounds * n
        let charterBytes = TablePrompts.charterText(charter).utf8.count
        let contextBytes = context.map { $0.byteCount + 2 } ?? 0
        let editEstimate = charterBytes + 8_000 + n * (maxDraftContentBytes + maxReviewBytes) + challengeCalls * 4_000 + contextBytes
        let fixEstimate = charterBytes + 8_000 + n * maxDraftContentBytes + EditPayload.maxReplyBytes + findingsBytes + contextBytes
        let estimate = max(editEstimate, fixEstimate)
        guard estimate <= limit else {
            let with = contextBytes > 0 ? ", including \(contextBytes - 2) bytes of code context" : ""
            throw SessionStoreError.invalid("Worst-case edit prompt is too large (\(estimate) bytes\(with), limit \(limit)); no call was made."
                + (contextBytes > 0 ? " Share less code, or choose fewer seats or challenge rounds." : ""))
        }
        return estimate
    }

    /// A fork: a NEW run (new run id, same session) that keeps the source run's charter, drafts, reviews, Borda/spine,
    /// gate and challenge outputs, with their calls marked `reused`, and runs only Edit, Audit and Fix with `setup`.
    /// The drafter seats (and the mode, tier, challenge rounds and gavel that shaped the kept stages) must be identical;
    /// the combine mode, editor and auditor pools, efforts and limits may differ.
    public init(fork source: TableRun, setup: TableSetup, id: UUID = UUID(), contextWindows: [String: Int] = [:]) throws {
        try setup.validate()
        guard source.edit != nil, source.gate != nil, source.drafts.count == source.setup.drafters.count else {
            throw SessionStoreError.invalid("Only a run that reached its edit can be forked.")
        }
        guard setup.drafters == source.setup.drafters, setup.mode == source.setup.mode, setup.tier == source.setup.tier,
              setup.challengeRounds == source.setup.challengeRounds, setup.gavel == source.setup.gavel else {
            throw SessionStoreError.invalid("A fork keeps the drafter seats; only the combine mode, editor and auditor may differ.")
        }
        let calls = 2 * (1 + (setup.auditorPool.isEmpty ? 0 : 1) + 1)
        guard calls <= setup.limits.maxCalls else {
            throw SessionStoreError.invalid("Worst case for a fork is \(calls) calls, above the limit of \(setup.limits.maxCalls).")
        }
        let contextWindows = (source.contextWindows ?? [:]).merging(contextWindows) { max($0, $1) }
        var run = TableRun(runID: id, sessionID: source.sessionID, question: source.question, setup: setup, charter: source.charter,
                           codeContext: source.codeContext)
        run.contextWindows = TableRun.windows(contextWindows, setup: setup, context: source.codeContext)
        run.state = .interrupted
        // Only the stages the fork keeps are reused; the base's own edit, audit and fix calls are not part of this run.
        let kept: Set<TableStage> = [.charter, .draft, .review, .gate, .challenge, .evidence]
        run.calls = source.calls.filter { kept.contains($0.stage) }.map { var call = $0; call.reused = true; return call }
        run.drafts = source.drafts; run.reviews = source.reviews; run.borda = source.borda; run.spine = source.spine
        run.tieBreak = source.tieBreak; run.gate = source.gate; run.gavel = source.gavel; run.challenge = source.challenge
        run.evidence = source.evidence
        run.skipped = source.skipped.filter { [.charter, .draft, .review, .gate, .challenge, .evidence].contains($0.stage) }
        run.waitLog = source.waitLog; run.substitutionLog = source.substitutionLog; run.substitutedFlag = source.substitutedFlag
        run.notes = ["Forked from run \(source.runID.uuidString); the earlier stages are reused."]
        try run.validate()
        // The source run's stored context, never a reread of the files.
        let limit = try Self.checkContext(source.codeContext, seats: setup.allSeats, windows: contextWindows)
        let estimate = try Self.promptEstimate(setup: setup, charter: source.charter, context: source.codeContext, limit: limit)
        self.id = id; self.sessionID = source.sessionID; self.question = source.question; self.setup = setup
        self.charter = source.charter; self.resume = run; self.choice = nil
        worstCaseCalls = calls; worstCaseEditPromptBytes = estimate
        codeContext = source.codeContext; self.contextWindows = contextWindows; promptLimit = limit
    }
}

// MARK: - Provider call boundary

public struct TableCallRequest: Sendable, Equatable {
    public var runID: UUID
    public var sessionID: UUID
    public var callIndex: Int
    public var stage: TableStage
    public var seat: TableSeat
    public var prompt: String
    public var effort: Effort
    public var maxReplyBytes: Int
    public var timeoutSeconds: Int
    public var jsonSchema: String?
    /// The engine's worst-case USD for this call (OpenRouter only); the build budget reserves it before dispatch.
    public var estimatedCostUSD: Double?
    public init(runID: UUID, sessionID: UUID, callIndex: Int, stage: TableStage, seat: TableSeat, prompt: String,
                effort: Effort, maxReplyBytes: Int, timeoutSeconds: Int, jsonSchema: String? = nil, estimatedCostUSD: Double? = nil) {
        self.estimatedCostUSD = estimatedCostUSD
        self.runID = runID; self.sessionID = sessionID; self.callIndex = callIndex; self.stage = stage; self.seat = seat
        self.prompt = prompt; self.effort = effort; self.maxReplyBytes = maxReplyBytes
        self.timeoutSeconds = timeoutSeconds; self.jsonSchema = jsonSchema
    }
}

public struct TableCallReply: Sendable, Equatable {
    public var text: String
    public var reportedModel: String?
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var tokens: Int?
    public var costUSD: Double?
    public var limited: Bool
    public var warnings: [String]
    public init(text: String, reportedModel: String? = nil, inputTokens: Int? = nil, outputTokens: Int? = nil,
                tokens: Int? = nil, costUSD: Double? = nil, limited: Bool = false, warnings: [String] = []) {
        self.text = text; self.reportedModel = reportedModel; self.inputTokens = inputTokens
        self.outputTokens = outputTokens; self.tokens = tokens; self.costUSD = costUSD
        self.limited = limited; self.warnings = warnings
    }
    /// Reported total, or input + output when both are given; nil means usage is unknown.
    public var totalTokens: Int? {
        if let tokens { return tokens }
        if let inputTokens, let outputTokens { return inputTokens + outputTokens }
        return nil
    }
}

/// R11: `code` reuses `team_turn.py` errorCode values (`quotaOrBilling`, `timedOut`, ...).
public struct TableCallError: Error, Sendable, Equatable, LocalizedError {
    public var code: String
    public var message: String
    public var retryAfterSeconds: Int?
    /// Usage a billed-but-rejected reply still cost (OpenRouter); nil when the provider did not report it.
    public var costUSD: Double?
    public var inputTokens: Int?
    public var outputTokens: Int?
    /// When the provider said its limit resets, if it said (Codex usage limits).
    public var resetsAt: Date?
    public init(code: String, message: String, retryAfterSeconds: Int? = nil, costUSD: Double? = nil,
                inputTokens: Int? = nil, outputTokens: Int? = nil, resetsAt: Date? = nil) {
        self.code = code; self.message = message; self.retryAfterSeconds = retryAfterSeconds
        self.costUSD = costUSD; self.inputTokens = inputTokens; self.outputTokens = outputTokens; self.resetsAt = resetsAt
    }
    public var tokens: Int? {
        guard let inputTokens, let outputTokens else { return nil }
        return inputTokens + outputTokens
    }
    public var errorDescription: String? { message }
}

/// How the owner continues a paused run. The setup passed to the plan stays the original one: a changed
/// roster is only possible through `.dropSeat` and `.swap`, and both are recorded on the run.
public enum TableResumeChoice: Equatable, Sendable {
    /// Retry the paused seat as it was.
    case wait
    /// Continue without the paused drafter (two other drafters must remain).
    case dropSeat
    /// Replace the paused seat by this one, from any model family (the owner's explicit choice).
    case swap(TableSeat)
}

/// Why and where a run stopped to ask the owner (state `paused`).
public struct TablePause: Codable, Equatable, Sendable {
    public var seat: UUID
    public var model: String
    public var stage: TableStage
    public var code: String
    public var message: String
    public var retryAfterSeconds: Int?
    public var canDropSeat: Bool
    public var at: Date
    /// When the provider said its limit resets (parsed from its own message), if it said. Absent in older runs.
    public var resetsAt: Date?
    public init(seat: UUID, model: String, stage: TableStage, code: String, message: String,
                retryAfterSeconds: Int?, canDropSeat: Bool, at: Date, resetsAt: Date? = nil) {
        self.seat = seat; self.model = model; self.stage = stage; self.code = code; self.message = message
        self.retryAfterSeconds = retryAfterSeconds; self.canDropSeat = canDropSeat; self.at = at; self.resetsAt = resetsAt
    }
}

/// A recorded wait: a short rate limit waited out inside the run, or the owner choosing to keep waiting.
public struct TableWait: Codable, Equatable, Sendable {
    public var seat: UUID
    public var model: String
    public var stage: TableStage
    public var seconds: Int
    /// `rateLimited` for an in-run wait, `owner` for a resume with `.wait`.
    public var reason: String
    public var at: Date
    public init(seat: UUID, model: String, stage: TableStage, seconds: Int, reason: String, at: Date) {
        self.seat = seat; self.model = model; self.stage = stage; self.seconds = seconds; self.reason = reason; self.at = at
    }
}

/// A seat the owner dropped or swapped when the run paused. The run's `setup` is never edited; the engine
/// derives the active seats from these records, so a later resume still matches the frozen setup.
public struct TableSubstitution: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case drop, swap }
    /// For a drop: the one role given up. Nil drops the seat entirely (a drafter, as before).
    public enum Role: String, Codable, Sendable { case editor, auditor }
    public var kind: Kind
    public var seat: UUID
    public var fromProvider: TableProvider
    public var fromModel: String
    public var stage: TableStage
    /// The replacement for `.swap`; it takes over the old seat's id so drafts and reviews stay attached.
    public var replacement: TableSeat?
    public var at: Date
    public var role: Role?
    public init(kind: Kind, seat: UUID, fromProvider: TableProvider, fromModel: String, stage: TableStage,
                replacement: TableSeat?, at: Date, role: Role? = nil) {
        self.kind = kind; self.seat = seat; self.fromProvider = fromProvider; self.fromModel = fromModel
        self.stage = stage; self.replacement = replacement; self.at = at; self.role = role
    }
}

public protocol TableCalling: Sendable {
    func call(_ request: TableCallRequest) async throws -> TableCallReply
}

// MARK: - Run record

public struct ClaimKey: Codable, Hashable, Sendable {
    public var seat: UUID
    /// 0 = the draft's `answer`; claims are 1-based (R6). For ideas (`idea` true) the 1-based idea number.
    public var index: Int
    public var idea: Bool
    public init(seat: UUID, index: Int, idea: Bool = false) { self.seat = seat; self.index = index; self.idea = idea }
    private enum CodingKeys: String, CodingKey { case seat, index, idea }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seat = try c.decode(UUID.self, forKey: .seat); index = try c.decode(Int.self, forKey: .index)
        idea = try c.decodeIfPresent(Bool.self, forKey: .idea) ?? false
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(seat, forKey: .seat); try c.encode(index, forKey: .index)
        if idea { try c.encode(true, forKey: .idea) }
    }
}

public enum TableRunState: String, Codable, Sendable {
    case running, paused, interrupted, complete, failed, cancelled, usageLimit, usageUnknown
}

public struct TableCall: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable { case running, succeeded, failed }
    public var index: Int
    public var stage: TableStage
    public var seat: UUID
    public var provider: TableProvider
    public var requestedModel: String
    public var reportedModel: String?
    public var repair: Bool
    public var state: State
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var tokens: Int?
    public var costUSD: Double?
    public var seconds: Double
    public var error: String?
    /// `TableCallError.code` when the provider boundary failed.
    public var errorCode: String?
    /// Non-fatal observation, such as a draft outside the 300 to 1,800 word guide.
    public var warning: String?
    /// True for a call copied from the run this one was forked from: it never counts against caps, ledger or budget.
    public var reused: Bool?

    func validate() throws {
        func ok(_ v: Int?) -> Bool { v.map { (0...4_000_000_000).contains($0) } ?? true }
        guard (0...999).contains(index), ok(inputTokens), ok(outputTokens), ok(tokens),
              seconds.isFinite, (0...86_400).contains(seconds),
              costUSD.map({ $0.isFinite && (0...1000).contains($0) }) ?? true,
              (error?.utf8.count ?? 0) <= 4096, (reportedModel?.utf8.count ?? 0) <= 1024,
              (errorCode?.utf8.count ?? 0) <= 128, (warning?.utf8.count ?? 0) <= 512 else {
            throw SessionStoreError.invalid("Invalid table call record.")
        }
    }
}

public struct SeatDraft: Codable, Equatable, Sendable {
    public var seat: UUID
    public var payload: DraftPayload
}
public struct SeatReview: Codable, Equatable, Sendable {
    public var reviewer: UUID
    /// Label shown to this reviewer -> the seat whose draft it was.
    public var labels: [String: UUID]
    public var payload: ReviewPayload
}
public struct ContestedClaim: Codable, Equatable, Sendable {
    public var author: UUID
    public var key: ClaimKey
    public var text: String
    public var objector: UUID?
    public var objection: String
    /// "a", "b" or "c" (design section 5).
    public var rule: String
}
public struct GateDecision: Codable, Equatable, Sendable {
    public var open: Bool
    public var reasons: [String]
    public var contested: [ContestedClaim]
}
public struct ChallengeItem: Codable, Equatable, Sendable {
    public var key: ClaimKey
    public var challenge: String
    public var evidence: String?
}
public struct ChallengeResponse: Codable, Equatable, Sendable {
    public var key: ClaimKey
    public var author: UUID
    public var stance: TableStance
    public var text: String
    public var sources: [TableSource]
}
public struct ChallengeRound: Codable, Equatable, Sendable {
    public var round: Int
    public var gavel: UUID
    /// Label -> author seat, for the claims shown in this round.
    public var labels: [String: UUID]
    public var items: [ChallengeItem]
    public var gavelDone: Bool
    public var responses: [ChallengeResponse]
    public var done: Bool
    /// Authors whose reply was parsed (even if nothing in it was usable), so a resume never asks twice.
    public var answered: [UUID]? = nil
}
public struct StageSkip: Codable, Equatable, Sendable {
    public var stage: TableStage
    public var reason: String
}
/// Filled by the evidence stage in M2/M4; always empty in M1.
public struct EvidenceCheck: Codable, Equatable, Sendable {
    public var key: ClaimKey
    public var verified: Bool
    public var note: String?
}
public enum ClaimMark: String, Codable, Sendable { case verifiedSource, notVerified, agreedUnverified, reasoned }

public struct TableRun: Codable, Equatable, Sendable {
    public var version = 1
    public var runID: UUID
    public var sessionID: UUID
    public var question: String
    public var setup: TableSetup
    public var charter: TableCharter
    public var state: TableRunState
    public var calls: [TableCall]
    public var drafts: [SeatDraft]
    public var reviews: [SeatReview]
    public var borda: [UUID: Int]?
    public var spine: UUID?
    /// R13: how a Borda tie was broken.
    public var tieBreak: String?
    public var gate: GateDecision?
    public var gavel: UUID?
    public var challenge: [ChallengeRound]
    public var evidence: [EvidenceCheck]
    public var editor: UUID?
    public var editLabels: [String: UUID]
    public var edit: EditPayload?
    public var auditor: UUID?
    public var audit: AuditPayload?
    public var fixApplied: Bool
    public var marks: [ClaimMark]
    public var codeChecks: [String]
    public var skipped: [StageSkip]
    /// Builder-visible facts such as "same-family editor (owner allowed)".
    public var notes: [String]
    public var error: String?
    /// Set while the run is `paused`; cleared when it resumes.
    public var pause: TablePause?
    // Stored optionally so runs saved before pause-and-ask still decode.
    public var waitLog: [TableWait]?
    public var substitutionLog: [TableSubstitution]?
    public var substitutedFlag: Bool?
    /// The code the owner shared (absent in older runs and runs without context). Resume and fork reuse it as stored.
    public var codeContext: TableCodeContext?
    /// The registry context windows of this run's models when it started with code context, so a resume or fork gets
    /// the same prompt limit even if the registry is not loaded yet.
    public var contextWindows: [String: Int]?

    public var waits: [TableWait] { get { waitLog ?? [] } set { waitLog = newValue.isEmpty ? nil : newValue } }
    public var substitutions: [TableSubstitution] { get { substitutionLog ?? [] } set { substitutionLog = newValue.isEmpty ? nil : newValue } }
    /// True when a drafter or the editor was swapped for a model the setup did not name.
    public var partiallySubstituted: Bool { get { substitutedFlag ?? false } set { substitutedFlag = newValue ? true : nil } }

    public init(runID: UUID, sessionID: UUID, question: String, setup: TableSetup, charter: TableCharter, codeContext: TableCodeContext? = nil) {
        self.runID = runID; self.sessionID = sessionID; self.question = question; self.setup = setup; self.codeContext = codeContext
        self.charter = charter; state = .running; calls = []; drafts = []; reviews = []; challenge = []
        evidence = []; editLabels = [:]; fixApplied = false; marks = []; codeChecks = []; skipped = []; notes = []
    }

    /// R2: a run loaded from disk in state `running` was interrupted.
    public var shownState: TableRunState { state == .running ? .interrupted : state }

    /// True when any started call has no token count (failed, timed out, cancelled or unreported).
    public var usageUnknown: Bool { calls.contains { $0.tokens == nil } }

    public func validate() throws {
        guard version == 1, !question.isEmpty, question.utf8.count <= TablePlan.maxQuestionBytes, calls.count <= 80,
              drafts.count <= 4, reviews.count <= 4, challenge.count <= 2, codeChecks.count <= 200,
              skipped.count <= 20, notes.count <= 40, evidence.isEmpty || evidence.count <= 100,
              waits.count <= 40, substitutions.count <= 20, (pause?.message.utf8.count ?? 0) <= 4096,
              (error?.utf8.count ?? 0) <= 4096, marks.count <= 60 else {
            throw SessionStoreError.invalid("Invalid table run.")
        }
        try setup.validate(); try charter.validate()
        let ids = Set(setup.drafters.map(\.id))
        guard Set(drafts.map(\.seat)).count == drafts.count, drafts.allSatisfy({ ids.contains($0.seat) }),
              Set(reviews.map(\.reviewer)).count == reviews.count, reviews.allSatisfy({ ids.contains($0.reviewer) }),
              zip(calls, calls.dropFirst()).allSatisfy({ $0.index < $1.index }),
              spine.map({ ids.contains($0) }) ?? true else {
            throw SessionStoreError.invalid("Table run records do not match its setup.")
        }
        for call in calls { try call.validate() }
        for draft in drafts { try draft.payload.validate() }
        for review in reviews { try review.payload.validate() }
        try edit?.validate(); try audit?.validate()
        for substitution in substitutions { try substitution.replacement?.validate() }
        try codeContext?.validate()
        guard (contextWindows?.count ?? 0) <= 40, contextWindows?.values.allSatisfy({ (0...100_000_000).contains($0) }) ?? true else {
            throw SessionStoreError.invalid("Invalid table run.")
        }
    }

    /// The windows of the models in `setup` (and swaps), kept only with code context.
    static func windows(_ windows: [String: Int], setup: TableSetup, context: TableCodeContext?) -> [String: Int]? {
        guard context != nil else { return nil }
        let models = Set(setup.allSeats.map(\.model))
        let kept = windows.filter { models.contains($0.key) && $0.value > 0 }
        return kept.isEmpty ? nil : kept
    }
}

// MARK: - JSON schemas (shown to models in prompts)

public enum TableSchema {
    public static func draft(mode: TableMode) -> String {
        let ideas = mode == .brainstorm ? ",\n  \"ideas\": [{\"title\": \"string\", \"pitch\": \"string\"}]" : ""
        return """
        {
          "answer": "string, your main answer in a few sentences",
          "claims": [{"text": "string", "central": true, "topic": "t1 or null", "sources": [{"url": "string", "quote": "string"}]}],
          "alternatives": ["string"],
          "risks": ["string"],
          "openQuestions": ["string"]\(ideas)
        }
        """
    }
    public static let review = """
    {
      "ranking": ["labels, best first, each label exactly once"],
      "objections": [{"ref": "B.2", "kind": "factual|feasibility|safety|tradeoff|preference", "severity": "high|medium|low", "text": "string"}],
      "conflicts": [{"a": "A.1", "b": "B.2", "note": "string"}],
      "padding": [{"draft": "B", "note": "string"}],
      "summary": "string"
    }
    """
    public static let gavelChallenges = """
    {"challenges": [{"ref": "B.2", "challenge": "string", "evidence": "string or null"}]}
    """
    public static let gavelRulings = """
    {"rulings": [{"ref": "B.2", "press": true, "challenge": "string"}]}
    """
    public static let authorResponse = """
    {"responses": [{"ref": "A.2", "stance": "concede|rebut|dissent", "text": "string", "sources": [{"url": "string", "quote": "string"}]}]}
    """
    public static func edit(mode: TableMode, reportsSpine: Bool) -> String {
        let spine = reportsSpine ? "  \"spine\": \"label of the draft you used as the spine\",\n" : ""
        let ideas = mode == .brainstorm
            ? ",\n  \"ideas\": [{\"title\": \"string\", \"pitch\": \"string\", \"from\": [\"A.1\"]}],\n  \"shortlist\": [\"string\"],\n  \"pick\": {\"title\": \"string\", \"reasons\": \"string\"}"
            : ""
        return """
        {
        \(spine)  "title": "string",
          "answer": "string",
          "sections": [{"heading": "string", "body": "string"}],
          "claims": [{"text": "string", "support": ["A.1", "B.3"], "sources": [{"url": "string", "quote": "string"}]}],
          "risks": ["string"],
          "alternatives": ["string"],
          "marginNotes": [{"claim": "A.2", "dissent": "string", "by": "string", "evidence": "string or null", "ruling": "string or null"}],
          "grafts": [{"from": "B.3", "note": "string"}]\(ideas)
        }
        """
    }
    public static let audit = """
    {"findings": [{"kind": "charter|contradiction|unsupported|constraint", "severity": "high|medium|low", "text": "string", "fix": "string"}]}
    """
}
