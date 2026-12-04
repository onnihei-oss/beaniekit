import Foundation

// Fixture mode for the table interface: a scripted provider boundary, an in-memory-style registry and fake
// local models. It never touches a provider, the Keychain or Application Support. Used by unit tests and by the
// native UI tests (`BEANIEKIT_FIXTURE_TABLE=1`, with `BEANIEKIT_FIXTURE_TABLE_PAUSE=1` to pause at call 2).

public enum TableFixture {
    public static let environmentKey = "BEANIEKIT_FIXTURE_TABLE"
    public static let pauseKey = "BEANIEKIT_FIXTURE_TABLE_PAUSE"
    public static let delayKey = "BEANIEKIT_FIXTURE_TABLE_DELAY_MS"

    public static func isEnabled(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment[environmentKey] == "1"
    }

    /// Two installed local models with plausible weights, so the Private tier can be suggested.
    public static let localModels: [LocalModel] = [
        LocalModel(name: "qwen3.5:35b", digest: String(repeating: "ab", count: 32), bytes: 21_000_000_000, localWeights: true),
        LocalModel(name: "gemma4:26b", digest: String(repeating: "cd", count: 32), bytes: 17_000_000_000, localWeights: true),
    ]

    /// A reachable, local-only Ollama holding the two models above.
    public static var localReadiness: LocalReadiness {
        var readiness = LocalReadiness()
        readiness.models = localModels; readiness.ollama = "Service reachable"; readiness.cloudDisabled = true
        return readiness
    }

    /// A throwaway registry file in the temporary directory, seeded from the plan's roster.
    /// The fixture never touches the network: a fixed rate.
    public static let euroRate = EuroRate(eurPerUSD: 0.92, date: "2026-11-20")

    public static func makeRegistry() throws -> ModelRegistry {
        try ModelRegistry(fileURL: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("beaniekit-table-fixture-\(UUID().uuidString)/registry.sqlite"))
    }

    /// The scripted client, optionally wrapped so the owner's call index 2 reports an empty quota.
    public static func client(pause: Bool, delayNanos: UInt64 = 150_000_000) -> any TableCalling {
        let scripted = TableFixtureClient(delayNanos: delayNanos)
        guard pause else { return scripted }
        return FaultInjectingClient(wrapping: scripted, atCallIndex: 2,
                                    error: TableCallError(code: "quotaOrBilling", message: "Fixture: this seat has run out of quota."))
    }
}

/// Deterministic replies, valid for every stage. The two strongest drafters disagree on one central claim, so the
/// gate opens in Balanced and Deep and the challenge stage runs.
public struct TableFixtureClient: TableCalling {
    public var delayNanos: UInt64
    public init(delayNanos: UInt64 = 150_000_000) { self.delayNanos = delayNanos }

    private static let claimVariants = [
        "Build the smallest playable slice first and cut everything it does not need.",
        "Prototype the whole loop end to end before choosing the final structure.",
        "Pick one risky assumption and test it with the cheapest possible build.",
        "Keep the first version small enough to finish in two weeks.",
    ]

    private func groups(_ pattern: String, _ text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            (1..<m.numberOfRanges).map { ns.substring(with: m.range(at: $0)) }
        }
    }
    private func json<T: Encodable>(_ value: T) -> String {
        String(decoding: (try? JSONEncoder().encode(value)) ?? Data("{}".utf8), as: UTF8.self)
    }
    private func reply(_ text: String, _ request: TableCallRequest) -> TableCallReply {
        let paid = request.seat.provider == .openrouter
        return TableCallReply(text: text, reportedModel: request.seat.model, inputTokens: 1_200, outputTokens: 600,
                              costUSD: paid ? 0.004 : nil)
    }

    public func call(_ request: TableCallRequest) async throws -> TableCallReply {
        if delayNanos > 0 { try await Task.sleep(nanoseconds: delayNanos) }
        let p = request.prompt
        switch request.stage {
        case .draft:
            let model = request.seat.model
            // Derived from the model name's bytes (hashValue changes between launches).
            let index = model.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) % 9973 } % Self.claimVariants.count
            var draft = DraftPayload(
                answer: "Draft by [[\(model)]]: start small, prove the core idea, then widen scope in steps.",
                claims: [DraftClaim(text: Self.claimVariants[index], central: true, topic: "t1"),
                         DraftClaim(text: "Write down what done looks like before building anything.", central: false, topic: nil)],
                alternatives: ["Wait and gather more evidence first"],
                risks: ["The first slice may teach less than expected"],
                openQuestions: ["Who needs to approve the scope?"])
            if p.contains("Mode: brainstorm") {
                draft.ideas = [TableIdea(title: "Idea from \(model)", pitch: "A small, testable version of the same thought.")]
            }
            return reply(json(draft), request)
        case .review:
            let shown = groups(#"DRAFT ([A-Z])\n[A-Z]\.0 Answer: Draft by \[\[([^\]]+)\]\]"#, p)
            let ranked = shown.sorted { TableSeat.defaultStrength(model: $0[1]) > TableSeat.defaultStrength(model: $1[1]) }
            var review = ReviewPayload(ranking: ranked.map { $0[0] }, summary: "Reasonable overall.")
            // The second strongest seat at the table disagrees with the strongest draft on its first claim.
            let everyone = (shown.map { $0[1] } + [request.seat.model])
                .sorted { TableSeat.defaultStrength(model: $0) > TableSeat.defaultStrength(model: $1) }
            if everyone.count >= 2, everyone[1] == request.seat.model, let top = ranked.first, top[1] == everyone[0] {
                review.objections = [ReviewObjection(ref: "\(top[0]).1", kind: .factual, severity: .high,
                                                     text: "A throwaway slice hides the real cost; test the whole loop first.")]
            }
            return reply(json(review), request)
        case .challenge:
            let ref = groups(#"(?m)^([A-Z]\.\d+): "#, p).first?[0] ?? "A.1"
            if p.contains("You hold the challenge role") {
                let item = GavelChallenge(ref: ref, challenge: "What evidence shows a small slice is enough?", press: true)
                return reply(json(p.contains("Decide for each rebutted claim") ? GavelPayload(rulings: [item]) : GavelPayload(challenges: [item])), request)
            }
            return reply(json(AuthorResponsePayload(responses: [
                AuthorResponse(ref: ref, stance: .dissent, text: "A small slice still shows whether the core loop works; the full loop can follow.")])), request)
        case .edit, .fix:
            let notes = groups(#"Reviewer \d+ on ([A-Z]\.\d+) \["#, p) + groups(#"([A-Z]\.\d+) challenged:"#, p)
            let labels = groups(#"DRAFT ([A-Z])\n"#, p).map { $0[0] }
            let support = labels.prefix(2).map { "\($0).1" }
            var edit = EditPayload(
                spine: p.contains("report its label in `spine`") ? (labels.first ?? "A") : nil,
                title: request.stage == .fix ? "Fixed plan" : "Ship a small slice first",
                answer: "Build the smallest playable slice first, then widen scope one step at a time. Test the whole loop early so the cost of the first slice is visible.",
                sections: [
                    EditSection(heading: "Recommended approach",
                                body: "Choose one small slice that exercises the whole loop end to end. Keep it deliberately plain, so every hour goes into the part that proves or disproves the idea. Write down what done looks like before the first line is written, and stop when that line is reached."),
                    EditSection(heading: "Milestones and first step",
                                body: "Day one: write the one-sentence goal and the acceptance check. Week one: build the slice. Week two: review it with one outside reader and decide whether to widen scope, change direction or stop. Each milestone has a single owner and a date."),
                    EditSection(heading: "Main risks",
                                body: "A throwaway slice can hide the real cost of the full loop. The drafts disagree on this, so the disagreement is kept in the margin. A second risk is scope creep: every addition needs a reason that points back to the goal."),
                    EditSection(heading: "Tests and acceptance",
                                body: "The slice passes when a stranger can finish the core task without help in under ten minutes. Record what confused them. If the same point confuses two people, change the slice before widening scope."),
                ],
                claims: [
                    EditClaim(text: "A small vertical slice shows the cost of the whole loop early.", support: Array(support)),
                    EditClaim(text: "Scope should widen only after the slice passes its acceptance check.", support: Array(support.prefix(1))),
                    EditClaim(text: "Plans that skip an acceptance check overrun more often.", support: Array(support.prefix(1)),
                              sources: [TableSource(url: "https://example.org/fixture-study", quote: "Fixture source, not a real study.")]),
                ],
                risks: ["The slice may hide the true cost of the full loop", "Scope may creep back in during the second week"],
                alternatives: ["Prototype the whole loop first, then cut it down"])
            if let ref = notes.first?[0] {
                edit.marginNotes = [EditMarginNote(claim: ref, dissent: "A throwaway slice hides the real cost; test the whole loop first.",
                                                   by: "the second strongest reviewer", evidence: "The reviewer cited past projects where the slice was thrown away.",
                                                   ruling: "Kept the slice, and added an early whole-loop test to the acceptance check.")]
            }
            if p.contains("Mode: brainstorm") {
                edit.ideas = [TableIdea(title: "Fused idea", pitch: "A small, testable version of the shared thought.", from: ["\(labels.first ?? "A").1"])]
                edit.shortlist = ["Fused idea"]; edit.pick = EditPick(title: "Fused idea", reasons: "It is the cheapest to test.")
            }
            return reply(json(edit), request)
        case .audit:
            return reply(json(AuditPayload()), request)
        case .charter, .gate, .evidence:
            throw TableCallError(code: "unexpected", message: "No call is expected for \(request.stage).")
        }
    }
}

/// Reads and saves only. Any call is refused, so a service made for reading a session's runs can never reach a provider.
public struct TableNoCallClient: TableCalling {
    public init() {}
    public func call(_ request: TableCallRequest) async throws -> TableCallReply {
        throw TableCallError(code: "notApproved", message: "No run was approved; no model was called.")
    }
}
