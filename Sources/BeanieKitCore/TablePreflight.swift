import Foundation

// Roundtable v2 preflight: what a table run is expected to cost before any call is made
// (docs/roundtable/M2_DESIGN.md section 4, PLAN_V3 "Money and usage").

public struct PreflightLine: Equatable, Sendable {
    public var provider: TableProvider
    public var model: String
    public var calls: Int
    public var inputTokens: Int
    public var outputTokens: Int
    public var usd: Double
}

public struct PreflightEstimate: Equatable, Sendable {
    public var lines: [PreflightLine]
    public var claudeMessages: Int
    public var codexMessages: [String: Int]
    public var openRouterUSD: Double
    /// Like `openRouterUSD` but including every challenge round, the conditional fix call and one repair per call.
    public var worstCaseOpenRouterUSD: Double
    public var expectedCalls: Int
    /// Every call (challenge rounds, the fix pass and the fallback audit included) with one repair each, like `TablePlan.worstCaseCalls`.
    public var worstCaseCalls: Int
    /// The same worst case by provider, so the owner sees the subscription messages it could use.
    public var worstCaseClaudeMessages: Int = 0
    public var worstCaseCodexMessages: Int = 0
    /// OpenRouter seats with no registry price: their cost is in no dollar figure here.
    public var unpricedSeats: Int = 0
    public var chinaHostedSeats: Int
    public var warnings: [String]
    public var line: String
    /// Estimated tokens the code context adds to each call (0 without context) and over the expected run.
    public var contextTokensPerCall: Int = 0
    public var contextTokensTotal: Int = 0
    public var codexTotal: Int { codexMessages.values.reduce(0, +) }
}

public enum TablePreflight {
    public static let chinaLine = "Hosted in China. Fine for project ideas; leave out personal or sensitive details."
    public static let monthlyBudgetUSD = 10.0
    public static let monthlyGuardFraction = 0.30

    public static func tierCapUSD(_ tier: TableTier) -> Double? {
        switch tier { case .fast: return 0.05; case .balanced: return 0.40; case .deep: return 1.50; case .private: return nil }
    }

    static func reasoningTokens(_ effort: Effort) -> Int {
        switch effort { case .low: return 500; case .medium: return 2_000; case .high: return 6_000 }
    }

    /// `contextBytes` is the code context block every call carries (`TableCodeContext.byteCount`); it is added to each
    /// call's input, so the cost and the cap warning count it.
    public static func estimate(setup: TableSetup, registry: [RegistryModel], monthSpentUSD: Double,
                                keyLimitRemainingUSD: Double?, euroRate: EuroRate? = nil, contextBytes: Int = 0) -> PreflightEstimate {
        let context = TableCodeContext.tokens(bytes: contextBytes)
        let n = setup.drafters.count
        let editor = setup.editorPool.first
        // The engine skips the audit ("code checks only") when no auditor is from another family than the editor.
        let auditor = editor.flatMap { e in TableGate.auditor(setup: setup, editor: e) }
        var warnings: [String] = []
        let prices = Dictionary(registry.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var missing = Set<String>()

        struct Acc { var model: String; var provider: TableProvider; var calls = 0; var input = 0; var output = 0; var usd = 0.0 }
        // The same model id under two providers is two lines.
        func key(_ seat: TableSeat) -> String { seat.provider.rawValue + "|" + seat.model }
        var order: [String] = []
        var expected: [String: Acc] = [:]
        var extra: [String: Acc] = [:]   // challenge rounds and fix: worst case only
        func add(_ seat: TableSeat, stage: TableStage, input base: Int, output: Int, worstOnly: Bool) {
            let input = base + context
            let out = output + reasoningTokens(setup.effort(for: stage, seat: seat))
            var usd = 0.0
            if seat.provider == .openrouter {
                if let m = prices[seat.model] {
                    usd = (Double(input) * m.promptUSDPerMTok + Double(out) * m.completionUSDPerMTok) / 1_000_000
                } else { missing.insert(seat.model) }
            }
            let k = key(seat)
            if !order.contains(k) { order.append(k) }
            if worstOnly {
                var a = extra[k] ?? Acc(model: seat.model, provider: seat.provider)
                a.calls += 1; a.input += input; a.output += out; a.usd += usd; extra[k] = a
            } else {
                var a = expected[k] ?? Acc(model: seat.model, provider: seat.provider)
                a.calls += 1; a.input += input; a.output += out; a.usd += usd; expected[k] = a
            }
        }

        for seat in setup.drafters { add(seat, stage: .draft, input: 2_000, output: 1_600, worstOnly: false) }
        for seat in setup.drafters { add(seat, stage: .review, input: (n - 1) * 2_200, output: 400, worstOnly: false) }
        if let editor { add(editor, stage: .edit, input: n * 2_200 + n * 500, output: 3_000, worstOnly: false) }
        // With code context the audit reply may be longer (AuditPayload.maxContextReplyBytes); the fix prompt carries it.
        let hasContext = contextBytes > 0
        let findings = TableCodeContext.tokens(bytes: TablePlan.findingsBytes(hasContext: hasContext))
        let auditOutput = hasContext ? 1_500 : 400
        if let auditor { add(auditor, stage: .audit, input: 4_000, output: auditOutput, worstOnly: false) }
        // No other-family auditor now, but a pool: a substituted editor could still make the audit run, and the plan counts it.
        else if let fallback = setup.auditorPool.first, editor != nil { add(fallback, stage: .audit, input: 4_000, output: auditOutput, worstOnly: true) }
        for _ in 0..<setup.challengeRounds { for seat in setup.drafters { add(seat, stage: .challenge, input: 3_000, output: 500, worstOnly: true) } }
        if let editor { add(editor, stage: .fix, input: n * 2_200 + n * 500 + findings, output: 3_000, worstOnly: true) }

        let lines = order.map { k -> PreflightLine in
            let a = expected[k] ?? Acc(model: extra[k]?.model ?? "", provider: extra[k]?.provider ?? .openrouter)
            return PreflightLine(provider: a.provider, model: a.model, calls: a.calls, inputTokens: a.input, outputTokens: a.output, usd: a.usd)
        }.filter { $0.calls > 0 }
        let claude = lines.filter { $0.provider == .claude }.reduce(0) { $0 + $1.calls }
        var codex: [String: Int] = [:]
        for l in lines where l.provider == .codex { codex[l.model, default: 0] += l.calls }
        let usd = lines.reduce(0) { $0 + $1.usd }
        let expectedCalls = lines.reduce(0) { $0 + $1.calls }
        // Any call may need one repair that resends its prompt (TableEngine.call; TablePlan counts 2x), so the worst case doubles.
        func worst(_ provider: TableProvider) -> Int {
            2 * (lines.filter { $0.provider == provider }.reduce(0) { $0 + $1.calls } + extra.values.filter { $0.provider == provider }.reduce(0) { $0 + $1.calls })
        }
        let worstUSD = 2 * (usd + extra.values.reduce(0) { $0 + $1.usd })
        let worstCalls = 2 * (expectedCalls + extra.values.reduce(0) { $0 + $1.calls })

        let usedModels = Set(lines.filter { $0.provider == .openrouter }.map(\.model))
        let china = usedModels.filter { prices[$0]?.chinaHosted == true }.count
        warnings += costWarnings(setup: setup, usd: usd, worstUSD: worstUSD, unpriced: missing.sorted(), monthSpentUSD: monthSpentUSD,
                                 keyLimitRemainingUSD: keyLimitRemainingUSD, euroRate: euroRate)
        if china > 0 { warnings.append(chinaLine) }
        warnings += localPromptWarnings(setup: setup, contextBytes: contextBytes)

        var line = summary(setup: setup, claude: claude, codex: codex, usd: usd, china: china, rate: euroRate,
                           worst: (worst(.claude), worst(.codex), worstUSD), unpriced: missing.count)
        if context > 0 { line += " · code context ~\(Self.thousands(context)) tokens per call" }
        return PreflightEstimate(lines: lines, claudeMessages: claude, codexMessages: codex, openRouterUSD: usd,
                                 worstCaseOpenRouterUSD: worstUSD, expectedCalls: expectedCalls, worstCaseCalls: worstCalls,
                                 worstCaseClaudeMessages: worst(.claude), worstCaseCodexMessages: worst(.codex), unpricedSeats: missing.count,
                                 chinaHostedSeats: china, warnings: warnings, line: line,
                                 contextTokensPerCall: context, contextTokensTotal: context * expectedCalls)
    }

    /// Unpriced seats, the run cap and the 30% monthly guard, each checked on the expected cost and then the worst case.
    static func costWarnings(setup: TableSetup, usd: Double, worstUSD: Double, unpriced: [String], monthSpentUSD: Double,
                             keyLimitRemainingUSD: Double?, euroRate: EuroRate?) -> [String] {
        var warnings: [String] = []
        for model in unpriced { warnings.append("No price known for \(model); its cost is not in the estimate, the run cap check or the 30% check.") }
        if let cap = setup.limits.maxCostUSD ?? tierCapUSD(setup.tier) {
            if usd > cap {
                warnings.append("Estimated OpenRouter cost ~" + TableMoney.text(usd: usd, rate: euroRate) + " is over the run cap of " + TableMoney.text(usd: cap, rate: euroRate) + ".")
            } else if worstUSD > cap {
                warnings.append("Worst case OpenRouter cost ~" + TableMoney.text(usd: worstUSD, rate: euroRate) + " (challenge, fix and repair calls) could pass the run cap of " + TableMoney.text(usd: cap, rate: euroRate) + "; the run stops at the cap.")
            }
        }
        let remaining = keyLimitRemainingUSD ?? max(0, monthlyBudgetUSD - monthSpentUSD)
        if usd > 0, usd > monthlyGuardFraction * remaining {
            warnings.append("This run (~" + TableMoney.text(usd: usd, rate: euroRate) + ") is more than 30% of the " + TableMoney.text(usd: remaining, rate: euroRate) + " OpenRouter credit left this month.")
        } else if worstUSD > 0, worstUSD > monthlyGuardFraction * remaining {
            warnings.append("The worst case of this run (~" + TableMoney.text(usd: worstUSD, rate: euroRate) + ") could be more than 30% of the " + TableMoney.text(usd: remaining, rate: euroRate) + " OpenRouter credit left this month.")
        }
        return warnings
    }

    /// The largest prompt a seat in this role may get, with `contextBytes` of code context: the same arithmetic as
    /// `TablePlan.promptEstimate`, per stage. The question is taken at its largest, so the figure is a worst case.
    static func worstCasePromptBytes(setup: TableSetup, seat: TableSeat, contextBytes: Int) -> Int {
        let n = setup.drafters.count, challengeCalls = setup.challengeRounds * n
        let charter = TableCharter.make(question: String(repeating: "x", count: TablePlan.maxQuestionBytes), mode: setup.mode)
        let charterBytes = TablePrompts.charterText(charter).utf8.count
        let context = contextBytes > 0 ? contextBytes + 2 : 0
        var worst = 0
        if setup.drafters.contains(seat) {
            // Draft, review (the other drafts) and challenge prompts.
            worst = max(worst, charterBytes + 2_000 + context,
                        charterBytes + 8_000 + max(0, n - 1) * TablePlan.maxDraftContentBytes + context,
                        charterBytes + 8_000 + 4_000 + context)
        }
        if setup.editorPool.contains(seat) {
            worst = max(worst, charterBytes + 8_000 + n * (TablePlan.maxDraftContentBytes + TablePlan.maxReviewBytes) + challengeCalls * 4_000 + context,
                        charterBytes + 8_000 + n * TablePlan.maxDraftContentBytes + EditPayload.maxReplyBytes
                            + TablePlan.findingsBytes(hasContext: contextBytes > 0) + context)
        }
        if setup.auditorPool.contains(seat) { worst = max(worst, charterBytes + 8_000 + EditPayload.maxReplyBytes + context) }
        return worst
    }

    /// A warning, not a refusal, for each Ollama seat whose worst-case prompt with code context could pass
    /// `LocalTableTurn.maxPromptBytes`. A call that really is too large still fails at call time with `promptTooLarge`.
    static func localPromptWarnings(setup: TableSetup, contextBytes: Int) -> [String] {
        guard contextBytes > 0 else { return [] }
        // One line per model: the same model may sit in several roles, and the largest prompt counts.
        var worstByModel: [String: Int] = [:], order: [String] = []
        for seat in setup.allSeats where seat.provider == .ollama {
            if worstByModel[seat.model] == nil { order.append(seat.model) }
            worstByModel[seat.model] = max(worstByModel[seat.model] ?? 0, worstCasePromptBytes(setup: setup, seat: seat, contextBytes: contextBytes))
        }
        var out: [String] = []
        for model in order {
            guard let worst = worstByModel[model], worst > LocalTableTurn.maxPromptBytes else { continue }
            out.append("\(model) is a local seat: with the code context its largest prompt could reach about \(worst.grouped) bytes, "
                + "over the local limit of \(LocalTableTurn.maxPromptBytes.grouped). The run will pause if a call passes it; nothing is refused now.")
        }
        return out
    }

    /// "18k" for 18,286; small numbers as they are.
    public static func thousands(_ n: Int) -> String { n >= 1000 ? "\((n + 500) / 1000)k" : "\(n)" }

    private static func summary(setup: TableSetup, claude: Int, codex: [String: Int], usd: Double, china: Int, rate: EuroRate?,
                                worst: (claude: Int, codex: Int, usd: Double), unpriced: Int) -> String {
        let seats = setup.drafters.count
        let name = setup.tier.rawValue.prefix(1).uppercased() + setup.tier.rawValue.dropFirst()
        if setup.tier == .private { return "\(name) · \(seats) local \(seats == 1 ? "drafter" : "drafters") · nothing leaves this Mac" }
        var parts = [name, "\(seats) \(seats == 1 ? "drafter" : "drafters")"]
        var messages: [String] = []
        if claude > 0 { messages.append("\(claude) Claude") }
        let codexCount = codex.values.reduce(0, +)
        if codexCount > 0 { messages.append("\(codexCount) Codex") }
        if !messages.isEmpty { parts.append("~" + messages.joined(separator: " + ") + " messages") }
        if usd > 0 { parts.append("OpenRouter ~" + TableMoney.text(usd: usd, rate: rate)) }
        if china > 0 { parts.append("\(china) China-hosted seat" + (china == 1 ? "" : "s")) }
        if unpriced > 0 { parts.append("no price for \(unpriced) seat" + (unpriced == 1 ? "" : "s")) }
        // The worst case (challenge, fix and one repair per call) where it can differ from the expected figures.
        var worstParts: [String] = []
        if worst.claude > 0 { worstParts.append("\(worst.claude) Claude") }
        if worst.codex > 0 { worstParts.append("\(worst.codex) Codex") }
        var worstText = worstParts.isEmpty ? "" : worstParts.joined(separator: " + ") + " messages"
        if usd > 0 { worstText += (worstText.isEmpty ? "" : ", ") + "OpenRouter up to " + TableMoney.text(usd: worst.usd, rate: rate) }
        if !worstText.isEmpty { parts.append("worst case " + worstText) }
        return parts.joined(separator: " · ")
    }
}
