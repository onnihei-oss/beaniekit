import XCTest
@testable import BeanieKitCore

/// Scripted fake provider boundary: records every request, never touches a provider.
actor TableFake: TableCalling {
    typealias Handler = @Sendable (TableCallRequest) throws -> TableCallReply
    private var handler: Handler
    private(set) var requests: [TableCallRequest] = []
    private var localInflight = 0
    private(set) var maxLocalInflight = 0

    /// Per-request delay in nanoseconds (default 3 ms); a cancelled call ends early.
    private var delay: @Sendable (TableCallRequest) -> UInt64

    init(_ handler: @escaping Handler = TableFake.standard(), delay: @escaping @Sendable (TableCallRequest) -> UInt64 = { _ in 3_000_000 }) {
        self.handler = handler; self.delay = delay
    }
    func use(_ next: @escaping Handler) { handler = next }
    func count(_ stage: TableStage) -> Int { requests.filter { $0.stage == stage }.count }
    func prompts(_ stage: TableStage) -> [String] { requests.filter { $0.stage == stage }.map(\.prompt) }

    func call(_ request: TableCallRequest) async throws -> TableCallReply {
        requests.append(request)
        if request.seat.provider == .ollama { localInflight += 1; maxLocalInflight = max(maxLocalInflight, localInflight) }
        defer { if request.seat.provider == .ollama { localInflight -= 1 } }
        try await Task.sleep(nanoseconds: delay(request))
        return try handler(request)
    }

    static func groups(_ pattern: String, _ text: String) -> [[String]] {
        let regex = try! NSRegularExpression(pattern: pattern)
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            (1..<m.numberOfRanges).map { ns.substring(with: m.range(at: $0)) }
        }
    }
    static func reply(_ text: String, _ request: TableCallRequest, tokens: Int? = 10) -> TableCallReply {
        TableCallReply(text: text, reportedModel: request.seat.model, inputTokens: tokens.map { $0 / 2 }, outputTokens: tokens.map { $0 - $0 / 2 })
    }

    /// Valid replies for every stage. Reviews rank by `preference` (best model first); the gate stays closed.
    static func standard(_ preference: [String] = TableFix.pref) -> Handler {
        return { req in
            let p = req.prompt
            switch req.stage {
            case .draft:
                let name = req.seat.model
                var d = DraftPayload(answer: "Answer from [[\(name)]]", claims: [DraftClaim(text: "Claim from \(name)", central: true, topic: "t1")],
                                     risks: ["a risk"])
                if p.contains("Mode: brainstorm") { d.ideas = [TableIdea(title: "Idea \(name)", pitch: "pitch")] }
                return reply(TableFix.json(d), req)
            case .review:
                let shown = groups(#"DRAFT ([A-Z])\n[A-Z]\.0 Answer: Answer from \[\[([^\]]+)\]\]"#, p)
                let ranked = shown.sorted { (preference.firstIndex(of: $0[1]) ?? 99) < (preference.firstIndex(of: $1[1]) ?? 99) }.map { $0[0] }
                return reply(TableFix.json(ReviewPayload(ranking: ranked, summary: "fine")), req)
            case .edit, .fix:
                var e = EditPayload(spine: p.contains("report its label in `spine`") ? "A" : nil,
                                    title: req.stage == .fix ? "Fixed" : "Final", answer: "Final answer",
                                    sections: [EditSection(heading: "Plan", body: "Body")],
                                    claims: [EditClaim(text: "Merged claim", support: ["A.1", "B.1"])])
                if p.contains("Mode: brainstorm") {
                    e.ideas = [TableIdea(title: "Fused idea", pitch: "pitch", from: ["A.1"])]
                    e.shortlist = ["Fused idea"]; e.pick = EditPick(title: "Fused idea", reasons: "because")
                }
                return reply(TableFix.json(e), req)
            case .audit:
                return reply(TableFix.json(AuditPayload()), req)
            case .challenge:
                let ref = groups(#"(?m)^([A-Z]\.\d+): "#, p).first?[0] ?? "A.1"
                if p.contains("You hold the challenge role") {
                    let item = GavelChallenge(ref: ref, challenge: "Why is this true?", press: true)
                    return reply(TableFix.json(p.contains("Decide for each rebutted claim") ? GavelPayload(rulings: [item]) : GavelPayload(challenges: [item])), req)
                }
                return reply(TableFix.json(AuthorResponsePayload(responses: [AuthorResponse(ref: ref, stance: .rebut, text: "Because evidence")])), req)
            case .charter, .gate, .evidence:
                throw TableCallError(code: "unexpected", message: "no call expected for \(req.stage)")
            }
        }
    }
}

/// Records every checkpoint and checks that the engine never writes a run its own validate() rejects.
private actor Snapshots {
    var runs: [TableRun] = []
    var invalid: [String] = []
    func add(_ run: TableRun) {
        runs.append(run)
        do { try run.validate() } catch { invalid.append("\(run.state) calls \(run.calls.count): \(error.localizedDescription)") }
    }
}

final class TableEngineTests: XCTestCase {
    private func execute(_ setup: TableSetup, _ fake: TableFake, question: String = "How do we ship the game?",
                         resume: TableRun? = nil, session: UUID = UUID()) async throws -> TableRun {
        let plan = try TablePlan(sessionID: session, question: question, setup: setup, resume: resume)
        let snapshots = Snapshots()
        let run = await TableEngine(client: fake, checkpoint: { await snapshots.add($0) }, costEstimate: TableFix.priced).execute(plan: plan)
        let invalid = await snapshots.invalid
        XCTAssertTrue(invalid.isEmpty, "the engine wrote a run its own validate() rejects: \(invalid)")
        return run
    }
    private func stages(_ run: TableRun) -> [TableStage: Int] {
        run.calls.reduce(into: [:]) { $0[$1.stage, default: 0] += 1 }
    }
    private func skipReason(_ run: TableRun, _ stage: TableStage) -> String? { run.skipped.first { $0.stage == stage }?.reason }

    // MARK: Pinned call counts (R9)

    func testBalancedClosedGateMakesEightCalls() async throws {
        let fake = TableFake()
        let run = try await execute(TableFix.balanced(), fake)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        let requests = await fake.requests
        XCTAssertEqual(requests.count, 8)
        XCTAssertEqual(run.calls.count, 8)
        XCTAssertEqual(stages(run), [.draft: 3, .review: 3, .edit: 1, .audit: 1])
        XCTAssertEqual(run.gate?.open, false)
        XCTAssertTrue(skipReason(run, .challenge)?.hasPrefix("gate closed") == true, skipReason(run, .challenge) ?? "")
        XCTAssertEqual(skipReason(run, .evidence), "evidence check arrives in M2/M4")
        XCTAssertEqual(run.spine, TableFix.opus.id)
        XCTAssertEqual(run.borda?[TableFix.opus.id], 2)
        XCTAssertNil(run.tieBreak)
        XCTAssertEqual(run.editor, TableFix.astra.id, "first pool seat from a family other than anthropic")
        XCTAssertEqual(run.auditor, TableFix.hydrogen.id)
        XCTAssertFalse(run.codeChecks.contains { $0.contains("does not match") || $0.contains("unresolved") }, "\(run.codeChecks)")
        XCTAssertEqual(run.marks, [.agreedUnverified])
        XCTAssertNoThrow(try run.validate())
        XCTAssertEqual(Set(run.calls.map(\.index)), Set(0..<8))
        XCTAssertTrue(run.calls.allSatisfy { $0.state == .succeeded && $0.tokens == 10 })
    }

    func testBalancedOpenGateWithOneChallengedAuthorMakesTenCalls() async throws {
        let base = TableFake.standard()
        let fake = TableFake { req in
            // Sol (second place) files a high objection against opus's claim: the gate opens.
            if req.stage == .review, req.seat.id == TableFix.sol.id {
                let shown = TableFake.groups(#"DRAFT ([A-Z])\n[A-Z]\.0 Answer: Answer from \[\[([^\]]+)\]\]"#, req.prompt)
                let opusLabel = shown.first { $0[1] == "claude-opus-5-5" }![0]
                var review: ReviewPayload = try TableJSON.parse(try base(req).text)
                review.objections = [ReviewObjection(ref: "\(opusLabel).1", kind: .factual, severity: .high, text: "This is wrong")]
                return TableFake.reply(TableFix.json(review), req)
            }
            return try base(req)
        }
        let run = try await execute(TableFix.balanced(rounds: 1), fake)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        let requests = await fake.requests
        XCTAssertEqual(requests.count, 10)
        XCTAssertEqual(stages(run), [.draft: 3, .review: 3, .challenge: 2, .edit: 1, .audit: 1])
        XCTAssertEqual(run.gate?.open, true)
        XCTAssertEqual(run.gavel, TableFix.sol.id, "strongest drafter outside the spine author's family")
        XCTAssertEqual(run.challenge.count, 1)
        XCTAssertEqual(run.challenge[0].items.count, 1)
        XCTAssertEqual(run.challenge[0].items[0].key, ClaimKey(seat: TableFix.opus.id, index: 1))
        XCTAssertEqual(run.challenge[0].responses.first?.stance, .rebut)
        XCTAssertNil(skipReason(run, .challenge))
        let editPrompt = await fake.prompts(.edit)[0]
        XCTAssertTrue(editPrompt.contains("REBUTTED"))
        XCTAssertNoThrow(try run.validate())
    }

    func testFastTwoSeatMakesFiveCallsAndFixedEditorPicksSpine() async throws {
        let fake = TableFake()
        let run = try await execute(TableFix.fast(), fake)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        XCTAssertEqual(stages(run), [.draft: 2, .review: 2, .edit: 1])
        XCTAssertEqual(run.calls.count, 5)
        XCTAssertNil(run.borda)
        XCTAssertNil(skipReason(run, .gate), "the gate is recorded, not skipped")
        XCTAssertEqual(run.gate?.reasons.last, "recorded only (two seats; no challenge)")
        XCTAssertTrue(run.notes.contains("Gate: recorded only (two seats; no challenge)"))
        XCTAssertFalse(TableRender.markdown(run).contains("Skipped gate"))
        XCTAssertEqual(skipReason(run, .challenge), "tier has no challenge")
        XCTAssertEqual(skipReason(run, .audit), "code checks only")
        XCTAssertEqual(run.editor, TableFix.sonnet.id)
        XCTAssertEqual(run.spine, run.editLabels["A"], "the editor reported label A as the spine")
        let editPrompt = await fake.prompts(.edit)[0]
        XCTAssertTrue(editPrompt.contains("Pick the stronger draft as the spine and report its label in `spine`"))
        XCTAssertNoThrow(try run.validate())
    }

    func testPrivateTierRunsLocalSeatsOneAtATime() async throws {
        let fake = TableFake()
        let run = try await execute(TableFix.privateTier(), fake)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        XCTAssertEqual(run.calls.count, 5)
        let maxLocal = await fake.maxLocalInflight
        XCTAssertEqual(maxLocal, 1, "Ollama seats never overlap")
        XCTAssertEqual(run.calls.map(\.provider).filter { $0 != .ollama }.count, 0)
    }

    // MARK: Prompts and visibility

    func testReviewersNeverSeeTheirOwnDraftButSeeTheOthers() async throws {
        let fake = TableFake()
        _ = try await execute(TableFix.balanced(), fake)
        let reviews = await fake.requests.filter { $0.stage == .review }
        XCTAssertEqual(reviews.count, 3)
        for request in reviews {
            let own = "[[\(request.seat.model)]]"
            XCTAssertFalse(request.prompt.contains(own), "\(request.seat.model) saw its own draft")
            let others = TableFix.balanced().drafters.filter { $0.id != request.seat.id }
            for other in others { XCTAssertTrue(request.prompt.contains("[[\(other.model)]]")) }
            XCTAssertTrue(request.prompt.contains("Planning only; no tools, files, browsing or delegation."))
            XCTAssertTrue(request.prompt.contains("`<label>.<k>`"))
            XCTAssertFalse(request.prompt.contains("DRAFT C"), "a reviewer of a three-seat table sees two drafts")
        }
    }

    func testEditorFamilyDiffersFromSpineAuthorFamilyForEverySpine() async throws {
        let setup = TableFix.balanced()
        for spine in setup.drafters {
            var preference = TableFix.pref.filter { $0 != spine.model }; preference.insert(spine.model, at: 0)
            let fake = TableFake(TableFake.standard(preference))
            let run = try await execute(setup, fake)
            XCTAssertEqual(run.state, .complete, run.error ?? "")
            XCTAssertEqual(run.spine, spine.id)
            let editor = setup.editorPool.first { $0.id == run.editor }
            XCTAssertNotNil(editor)
            XCTAssertNotEqual(editor?.family, spine.family)
            let request = await fake.requests.first { $0.stage == .edit }
            XCTAssertEqual(request?.seat.id, run.editor)
        }
    }

    func testSpineGraftPromptNamesTheSpineLabel() async throws {
        let fake = TableFake()
        let run = try await execute(TableFix.balanced(), fake)
        let prompt = await fake.prompts(.edit)[0]
        let label = run.editLabels.first { $0.value == TableFix.opus.id }!.key
        XCTAssertTrue(prompt.contains("Use draft \(label) as the spine; graft improvements from the others; keep source tags like [B.3] on inserted material; turn unresolved contradictions into margin notes."))
        XCTAssertEqual(Set(run.editLabels.keys), ["A", "B", "C"])
    }

    func testBrainstormUsesTheFusePrompt() async throws {
        let fake = TableFake()
        let run = try await execute(TableFix.balanced(mode: .brainstorm), fake)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        XCTAssertEqual(run.calls.count, 8)
        let prompt = await fake.prompts(.edit)[0]
        XCTAssertTrue(prompt.contains("merge all idea lists into one deduplicated list that keeps the range; 5 to 10 ideas, a shortlist, and one pick with reasons"))
        XCTAssertFalse(prompt.contains("as the spine; graft"))
        XCTAssertNotNil(run.edit?.pick)
        let draftPrompt = await fake.prompts(.draft)[0]
        XCTAssertTrue(draftPrompt.contains("`ideas`"))
    }

    func testBrainstormPerspectiveAndLensReachOnlyTheRightPrompts() async throws {
        var setup = TableFix.balanced(mode: .brainstorm)
        setup.drafters[0].perspective = "A cautious product manager"
        setup.drafters[0].lens = TableLens(id: "simplicity", version: 1, title: "Simplicity editor", promptText: "Cut everything not needed.")
        let fake = TableFake()
        _ = try await execute(setup, fake)
        let drafts = await fake.requests.filter { $0.stage == .draft }
        let mine = drafts.first { $0.seat.id == setup.drafters[0].id }!
        XCTAssertTrue(mine.prompt.contains("A cautious product manager") && mine.prompt.contains("Cut everything not needed."))
        XCTAssertFalse(drafts.first { $0.seat.id == setup.drafters[1].id }!.prompt.contains("cautious"))
        var plan = TableFix.balanced(mode: .plan)
        plan.drafters[0].perspective = "A cautious product manager"
        let planFake = TableFake()
        _ = try await execute(plan, planFake)
        let planPrompts = await planFake.prompts(.draft)
        XCTAssertFalse(planPrompts.contains { $0.contains("cautious") }, "perspective is Brainstorm only")
    }

    func testConstraintsFromTheBriefReachEveryDraftPrompt() async throws {
        let fake = TableFake()
        _ = try await execute(TableFix.balanced(), fake, question: "Ship it.\nConstraint: no new dependencies")
        let prompts = await fake.prompts(.draft)
        XCTAssertEqual(prompts.count, 3)
        for prompt in prompts { XCTAssertTrue(prompt.contains("- Constraint: no new dependencies")) }
    }

    // MARK: Repair

    func testInvalidJsonGetsOneRepairThenSucceeds() async throws {
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .draft, req.seat.id == TableFix.sol.id, !req.prompt.contains("Return only the corrected JSON object.") {
                return TableFake.reply("Sure! Here is my plan, no JSON though.", req)
            }
            return try base(req)
        }
        let run = try await execute(TableFix.balanced(), fake)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        XCTAssertEqual(run.calls.count, 9, "one extra call for the repair")
        XCTAssertEqual(run.calls.filter(\.repair).count, 1)
        let failed = run.calls.filter { $0.state == .failed }
        XCTAssertEqual(failed.count, 1)
        XCTAssertTrue(failed[0].error?.contains("Unusable reply") == true)
        let repairPrompt = await fake.requests.first { $0.prompt.contains("Return only the corrected JSON object.") }!.prompt
        XCTAssertTrue(repairPrompt.contains("No JSON object found in the reply."))
        XCTAssertTrue(repairPrompt.hasPrefix("Planning only;"), "repair prompt = original prompt + error")
        XCTAssertEqual(run.drafts.count, 3)
    }

    func testRepairThatFailsPausesTheRunAndKeepsSiblingDrafts() async throws {
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .draft, req.seat.id == TableFix.sol.id { return TableFake.reply("{ not valid", req) }
            return try base(req)
        }
        let run = try await execute(TableFix.balanced(), fake)
        XCTAssertEqual(run.state, .paused, "an invalid reply after its repair pauses; it no longer fails the run")
        XCTAssertEqual(run.pause?.code, "invalidReply"); XCTAssertEqual(run.pause?.seat, TableFix.sol.id)
        XCTAssertTrue(run.pause?.message.contains("after one repair") == true, run.pause?.message ?? "")
        XCTAssertEqual(Set(run.drafts.map(\.seat)), [TableFix.opus.id, TableFix.kimi.id])
        XCTAssertEqual(run.calls.count, 4, "3 drafts + 1 repair, nothing after")
        let reviewCalls = await fake.count(.review)
        XCTAssertEqual(reviewCalls, 0)
        XCTAssertTrue(run.calls.filter { $0.seat == TableFix.sol.id }.allSatisfy { $0.state == .failed })
        XCTAssertNoThrow(try run.validate())
    }

    func testParallelDraftFailureLetsSiblingsFinishAndKeepsTheirDrafts() async throws {
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .draft, req.seat.id == TableFix.kimi.id {
                throw TableCallError(code: "quotaOrBilling", message: "credit exhausted", retryAfterSeconds: 3600)
            }
            return try base(req)
        }
        let run = try await execute(TableFix.balanced(), fake)
        XCTAssertEqual(run.state, .paused)
        XCTAssertEqual(Set(run.drafts.map(\.seat)), [TableFix.opus.id, TableFix.sol.id], "finished sibling drafts are kept")
        XCTAssertEqual(run.calls.count, 3, "a provider error is not repaired")
        let failed = run.calls.first { $0.state == .failed }
        XCTAssertEqual(failed?.errorCode, "quotaOrBilling")
        XCTAssertEqual(failed?.seat, TableFix.kimi.id)
        XCTAssertTrue(run.error?.contains("quotaOrBilling") == true)
        XCTAssertEqual(run.calls.filter { $0.state == .succeeded }.count, 2)
    }

    // MARK: Audit and fix

    func testHighAuditFindingTriggersExactlyOneFixCall() async throws {
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .audit {
                return TableFake.reply(TableFix.json(AuditPayload(findings: [AuditFinding(kind: .constraint, severity: .high, text: "Breaks the budget", fix: "Cut scope")])), req)
            }
            return try base(req)
        }
        let run = try await execute(TableFix.balanced(), fake)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        XCTAssertEqual(run.calls.count, 9)
        XCTAssertEqual(stages(run)[.fix], 1)
        XCTAssertEqual(stages(run)[.audit], 1, "the audit is not rerun")
        XCTAssertTrue(run.fixApplied)
        XCTAssertEqual(run.edit?.title, "Fixed")
        let fix = await fake.requests.first { $0.stage == .fix }!
        XCTAssertEqual(fix.seat.id, run.editor)
        XCTAssertTrue(fix.prompt.contains("Breaks the budget"))
    }

    func testLowAuditFindingsDoNotTriggerAFix() async throws {
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .audit {
                return TableFake.reply(TableFix.json(AuditPayload(findings: [AuditFinding(kind: .charter, severity: .low, text: "Minor", fix: "")])), req)
            }
            return try base(req)
        }
        let run = try await execute(TableFix.balanced(), fake)
        XCTAssertEqual(run.calls.count, 8)
        XCTAssertFalse(run.fixApplied)
    }

    // MARK: Caps, usage

    func testCallCapStopsBeforeTheCall() async throws {
        // A fresh plan must fit its worst case, so the cap is met through a resume with a lowered limit.
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .draft, req.seat.id == TableFix.kimi.id { throw TableCallError(code: "quotaOrBilling", message: "out of credit") }
            return try base(req)
        }
        let session = UUID()
        let first = try await execute(TableFix.balanced(), fake, session: session)
        XCTAssertEqual(first.calls.count, 3)
        await fake.use(base)
        let before = await fake.requests.count
        let run = try await execute(TableFix.balanced(maxCalls: 4), fake, resume: first, session: session)
        XCTAssertEqual(run.state, .usageLimit)
        XCTAssertTrue(run.error?.contains("Call limit of 4") == true, run.error ?? "")
        let after = await fake.requests.count
        XCTAssertEqual(after - before, 1, "the call that would pass the cap is never made")
        XCTAssertEqual(run.calls.count, 4)
        XCTAssertEqual(run.drafts.count, 3)
        XCTAssertNil(run.edit)
    }

    func testTokenStopAndCostCapStopBeforeTheNextCall() async throws {
        var tokenSetup = TableFix.balanced(); tokenSetup.limits.tokenStop = 1000
        let heavy = TableFake { req in TableFake.reply(try TableFake.standard()(req).text, req, tokens: 1500) }
        let tokenRun = try await execute(tokenSetup, heavy)
        XCTAssertEqual(tokenRun.state, .usageLimit)
        XCTAssertTrue(tokenRun.error?.contains("Token stop") == true, tokenRun.error ?? "")
        let reviews = await heavy.count(.review)
        XCTAssertEqual(reviews, 0)

        var costSetup = TableFix.balanced(); costSetup.limits.maxCostUSD = 0.01
        let costly = TableFake { req in
            var r = try TableFake.standard()(req); r.costUSD = 0.02; return r
        }
        let costRun = try await execute(costSetup, costly)
        XCTAssertEqual(costRun.state, .usageLimit)
        XCTAssertTrue(costRun.error?.contains("Cost cap") == true, costRun.error ?? "")
        let costReviews = await costly.count(.review)
        XCTAssertEqual(costReviews, 0)
    }

    func testReplyWithoutTokensStopsAsUsageUnknownAndKeepsTheOutput() async throws {
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .draft, req.seat.id == TableFix.kimi.id { return TableFake.reply(try base(req).text, req, tokens: nil) }
            return try base(req)
        }
        let run = try await execute(TableFix.balanced(), fake)
        XCTAssertEqual(run.state, .usageUnknown)
        XCTAssertNotNil(run.drafts.first { $0.seat == TableFix.kimi.id }, "the reply was valid and is kept")
        let reviews = await fake.count(.review)
        XCTAssertEqual(reviews, 0)
        XCTAssertNil(run.calls.first { $0.seat == TableFix.kimi.id }?.tokens)
    }

    func testDeadlineStopsBeforeTheNextCall() async throws {
        // A fake clock that jumps past the total budget after the first draft stage.
        final class Clock: @unchecked Sendable {
            private let lock = NSLock(); private var t = 100.0
            func tick(_ d: Double) { lock.lock(); t += d; lock.unlock() }
            func read() -> Double { lock.lock(); defer { lock.unlock() }; return t }
        }
        let clock = Clock()
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .draft { clock.tick(400) }
            return try base(req)
        }
        var setup = TableFix.balanced(); setup.limits.totalSeconds = 600
        let plan = try TablePlan(sessionID: UUID(), question: "Q", setup: setup)
        let run = await TableEngine(client: fake, now: { clock.read() }, costEstimate: TableFix.priced).execute(plan: plan)
        XCTAssertEqual(run.state, .usageLimit)
        XCTAssertTrue(run.error?.contains("Time limit") == true, run.error ?? "")
        let reviews = await fake.count(.review)
        XCTAssertEqual(reviews, 0)
    }

    // MARK: Resume (R2)

    func testResumeAfterFailedCallMakesNoRepeatCallsForFinishedStages() async throws {
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .edit { throw TableCallError(code: "timedOut", message: "The call timed out") }
            return try base(req)
        }
        let session = UUID()
        let first = try await execute(TableFix.balanced(), fake, session: session)
        XCTAssertEqual(first.state, .paused, "a timeout pauses with the finished stages kept")
        XCTAssertEqual(first.drafts.count, 3); XCTAssertEqual(first.reviews.count, 3); XCTAssertNotNil(first.gate)
        XCTAssertNil(first.edit)
        let before = await fake.requests.count
        XCTAssertEqual(before, 7)

        await fake.use(base)
        let second = try await execute(TableFix.balanced(), fake, resume: first, session: session)
        XCTAssertEqual(second.state, .complete, second.error ?? "")
        let after = await fake.requests
        XCTAssertEqual(after.dropFirst(before).map(\.stage), [.edit, .audit], "only the missing stages ran")
        XCTAssertEqual(second.runID, first.runID)
        XCTAssertEqual(second.calls.count, 9)
        XCTAssertEqual(second.calls.map(\.index), Array(0..<9), "call indexes stay monotonic across resume")
        XCTAssertEqual(second.calls[6].errorCode, "timedOut", "the failed call stays on the record")
        XCTAssertEqual(second.skipped.filter { $0.stage == .challenge }.count, 1, "skip reasons are not duplicated")
        XCTAssertNoThrow(try second.validate())
    }

    func testResumeContinuesPartialDraftsAndCountsPriorCallsAgainstCaps() async throws {
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .draft, req.seat.id == TableFix.kimi.id { throw TableCallError(code: "quotaOrBilling", message: "out of credit") }
            return try base(req)
        }
        let session = UUID()
        let first = try await execute(TableFix.balanced(), fake, session: session)
        XCTAssertEqual(first.drafts.count, 2)
        await fake.use(base)
        let before = await fake.requests.count
        // The same plan with the cap lowered below the prior calls: nothing may be called.
        var tight = TableFix.balanced(); tight.limits.maxCalls = 3
        let capped = try await execute(tight, fake, resume: first, session: session)
        XCTAssertEqual(capped.state, .usageLimit)
        let afterCap = await fake.requests.count
        XCTAssertEqual(afterCap, before)
        let resumed = try await execute(TableFix.balanced(), fake, resume: first, session: session)
        XCTAssertEqual(resumed.state, .complete, resumed.error ?? "")
        let newRequests = await fake.requests.dropFirst(before)
        XCTAssertEqual(newRequests.filter { $0.stage == .draft }.map(\.seat.id), [TableFix.kimi.id], "only the missing draft is requested")
        XCTAssertEqual(newRequests.filter { $0.stage == .review }.count, 3)
    }

    func testRunLoadedAsRunningIsInterruptedAndCanBeResumed() async throws {
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .edit { throw TableCallError(code: "timedOut", message: "x") }
            return try base(req)
        }
        let session = UUID()
        var stale = try await execute(TableFix.balanced(), fake, session: session)
        stale.state = .running
        stale.calls[stale.calls.count - 1].state = .running
        XCTAssertEqual(stale.shownState, .interrupted)
        await fake.use(base)
        let resumed = try await execute(TableFix.balanced(), fake, resume: stale, session: session)
        XCTAssertEqual(resumed.state, .complete, resumed.error ?? "")
        XCTAssertTrue(resumed.calls[6].error?.contains("Interrupted") == true)
    }

    func testOversizePlanIsRefusedBeforeAnyCall() async throws {
        let fake = TableFake()
        let four = TableSetup(mode: .plan, tier: .deep, drafters: [TableFix.opus, TableFix.sol, TableFix.kimi, TableFix.carbon],
                              editorPool: [TableFix.fable, TableFix.astra], challengeRounds: 2, limits: TableLimits(maxCalls: 48))
        XCTAssertThrowsError(try TablePlan(sessionID: UUID(), question: String(repeating: "q", count: 16_000), setup: four))
        let requests = await fake.requests
        XCTAssertTrue(requests.isEmpty)
    }

    // MARK: Checkpoints and rendering

    func testCheckpointsAfterEveryCallAndStageAndProgressIsQueryable() async throws {
        let snapshots = Snapshots()
        let fake = TableFake()
        let plan = try TablePlan(sessionID: UUID(), question: "Q", setup: TableFix.balanced())
        let engine = TableEngine(client: fake, checkpoint: { await snapshots.add($0) }, costEstimate: TableFix.priced)
        let run = await engine.execute(plan: plan)
        let all = await snapshots.runs
        XCTAssertGreaterThanOrEqual(all.count, 8 * 2, "once when a call starts and once when it ends, plus stages")
        XCTAssertEqual(all.last, run)
        XCTAssertEqual(all.first?.state, .running)
        XCTAssertTrue(all.contains { $0.calls.contains { $0.state == .running } }, "a running call is visible mid-flight")
        let progress = await engine.progress(runID: run.runID)
        XCTAssertEqual(progress, run)
        let other = await engine.progress(runID: UUID())
        XCTAssertNil(other)
    }

    func testMarkdownDocumentAndReceipt() async throws {
        let fake = TableFake()
        let run = try await execute(TableFix.balanced(), fake)
        let doc = TableRender.markdown(run)
        XCTAssertTrue(doc.hasPrefix("# Final\n\nFinal answer"), "the answer comes first")
        XCTAssertTrue(doc.contains("## Plan\n\nBody"))
        XCTAssertTrue(doc.contains("## Claim marks"))
        XCTAssertTrue(doc.contains("Merged claim (agreed, unverified)"))
        XCTAssertTrue(doc.contains("## Receipt"))
        XCTAssertTrue(doc.contains("- Calls: 8 (claude 2, codex 3, openrouter 3)"), doc)
        XCTAssertTrue(doc.contains("- Tokens: 80"))
        XCTAssertTrue(doc.contains("- Cost: $0.0000"))
        XCTAssertTrue(doc.contains("- Skipped challenge: gate closed: drafts agreed on central claims"))
        XCTAssertTrue(doc.contains("- Skipped evidence: evidence check arrives in M2/M4"))
        var failed = run; failed.edit = nil; failed.state = .failed; failed.error = "boom"
        XCTAssertTrue(TableRender.markdown(failed).hasPrefix("# No document"))
    }

    func testTableSessionRequestsCarryEffortAndBounds() async throws {
        var setup = TableFix.balanced()
        setup.drafters[1].effort = .low
        let fake = TableFake()
        _ = try await execute(setup, fake)
        let requests = await fake.requests
        XCTAssertEqual(requests.first { $0.stage == .draft && $0.seat.id == setup.drafters[0].id }?.effort, .medium)
        XCTAssertEqual(requests.first { $0.stage == .draft && $0.seat.id == setup.drafters[1].id }?.effort, .low, "R5: per-seat override")
        XCTAssertEqual(requests.first { $0.stage == .review }?.effort, .low)
        XCTAssertEqual(requests.first { $0.stage == .edit }?.effort, .high)
        XCTAssertEqual(requests.first { $0.stage == .audit }?.effort, .low)
        XCTAssertEqual(requests.first { $0.stage == .draft }?.maxReplyBytes, 16_000)
        XCTAssertEqual(requests.first { $0.stage == .edit }?.maxReplyBytes, 40_000)
        XCTAssertTrue(requests.allSatisfy { $0.timeoutSeconds >= 1 && $0.timeoutSeconds <= setup.limits.perCallSeconds && $0.jsonSchema == nil })
        XCTAssertTrue(requests.allSatisfy { $0.prompt.utf8.count <= TablePlan.maxPromptBytes })
    }
}

// MARK: - M1 gate fixes

extension TableEngineTests {
    private static let labelPattern = #"DRAFT ([A-Z])\n[A-Z]\.0 Answer: Answer from \[\[([^\]]+)\]\]"#

    /// A fake whose reviewers object (high) to claim 1 of the first draft they were shown, opening the gate for rule (b)
    /// against whichever draft wins; `objectionText` receives the label of the other shown draft.
    private func gateOpening(base: @escaping TableFake.Handler = TableFake.standard(), objectionText: @escaping @Sendable (String) -> String = { _ in "Wrong" }) -> TableFake.Handler {
        return { req in
            guard req.stage == .review else { return try base(req) }
            let shown = TableFake.groups(Self.labelPattern, req.prompt)
            var review: ReviewPayload = try TableJSON.parse(try base(req).text)
            review.objections = shown.enumerated().map { i, entry in
                ReviewObjection(ref: "\(entry[0]).1", kind: .factual, severity: .high,
                                text: objectionText(shown.indices.contains(1 - i) ? shown[1 - i][0] : entry[0]))
            }
            return TableFake.reply(TableFix.json(review), req)
        }
    }
    private func deep() -> TableSetup {
        TableSetup(mode: .plan, tier: .deep, drafters: [TableFix.opus, TableFix.sol, TableFix.kimi, TableFix.carbon],
                   editorPool: [TableFix.fable, TableFix.astra], auditorPool: [TableFix.hydrogen], challengeRounds: 2,
                   limits: TableLimits(maxCalls: 48))
    }

    // (a) parallel failure keeps finished siblings, persisted as each call completes

    func testParallelFailureWhileSiblingsAreSlowKeepsTheirDraftsAndStopsLaterStages() async throws {
        let base = TableFake.standard()
        let fake = TableFake({ req in
            if req.stage == .draft, req.seat.id == TableFix.kimi.id { throw TableCallError(code: "quotaOrBilling", message: "credit exhausted") }
            return try base(req)
        }, delay: { $0.seat.id == TableFix.kimi.id ? 0 : ($0.seat.id == TableFix.opus.id ? 20_000_000 : 200_000_000) })
        let snapshots = Snapshots()
        let plan = try TablePlan(sessionID: UUID(), question: "Q", setup: TableFix.balanced())
        let run = await TableEngine(client: fake, checkpoint: { await snapshots.add($0) }, costEstimate: TableFix.priced).execute(plan: plan)
        XCTAssertEqual(run.state, .paused)
        XCTAssertEqual(Set(run.drafts.map(\.seat)), [TableFix.opus.id, TableFix.sol.id])
        let reviews = await fake.count(.review)
        XCTAssertEqual(reviews, 0, "no later stage after a failed sibling")
        XCTAssertEqual(run.calls.count, 3)
        let all = await snapshots.runs
        XCTAssertTrue(all.contains { $0.drafts.count == 1 && $0.calls.contains { $0.state == .running } },
                      "the fast draft was checkpointed while the slow sibling was still running")
    }

    // (b) identity never reaches a later prompt

    func testNoIdentityLeaksIntoReviewGavelAuthorEditAuditOrFixPrompts() async throws {
        let base = TableFake.standard()
        let neutral: TableFake.Handler = { req in
            switch req.stage {
            case .draft:
                return TableFake.reply(TableFix.json(DraftPayload(answer: "A neutral answer", claims: [DraftClaim(text: "A neutral claim", central: true, topic: "t1")])), req)
            case .review:
                let labels = TableFake.groups(#"DRAFT ([A-Z])\n"#, req.prompt).map { $0[0] }
                let review = ReviewPayload(ranking: labels, objections: labels.map {
                    ReviewObjection(ref: "\($0).1", kind: .factual, severity: .high, text: "Needs evidence, see \($0).1")
                }, summary: "Draft \(labels[0]) is thin")
                return TableFake.reply(TableFix.json(review), req)
            case .audit:
                return TableFake.reply(TableFix.json(AuditPayload(findings: [AuditFinding(kind: .charter, severity: .high, text: "Gap", fix: "Fill it")])), req)
            default: return try base(req)
            }
        }
        let fake = TableFake(neutral)
        let setup = deep()
        let run = try await execute(setup, fake)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        XCTAssertEqual(run.gate?.open, true)
        for stage in [TableStage.review, .challenge, .edit, .audit, .fix] {
            let prompts = await fake.prompts(stage)
            XCTAssertFalse(prompts.isEmpty, "\(stage)")
            for prompt in prompts {
                let low = prompt.lowercased()
                for seat in setup.allSeats {
                    for needle in [seat.model, seat.family, seat.provider.rawValue, seat.id.uuidString] {
                        XCTAssertFalse(low.contains(needle.lowercased()), "\(stage) prompt leaks \(needle)")
                    }
                }
            }
        }
    }

    func testReviewerSummariesAreDroppedAndObjectionLabelsAreRewrittenForTheEditor() async throws {
        let fake = TableFake(gateOpening(objectionText: { "conflicts with \($0).1 marker-ZZ, see Draft \($0)" }))
        let run = try await execute(TableFix.balanced(rounds: 0), fake)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        let prompt = await fake.prompts(.edit)[0]
        XCTAssertFalse(prompt.contains("fine"), "reviewer summary text must not reach the editor")
        let lines = prompt.split(separator: "\n").filter { $0.contains("marker-ZZ") }
        XCTAssertFalse(lines.isEmpty)
        // The reviewer's own label space differs from the editor's; every rewritten token must name the right seat.
        for review in run.reviews {
            for o in review.payload.objections {
                let other = review.labels.keys.sorted().first { $0 != o.ref.prefix(1) }!
                let expected = run.editLabels.first { $0.value == review.labels[other] }!.key
                XCTAssertTrue(prompt.contains("conflicts with \(expected).1 marker-ZZ, see Draft \(expected)"), "\(expected) missing from\n\(prompt)")
            }
        }
    }

    // (c) Deep two-round challenge: rebut, press, second reply

    func testDeepTwoRoundChallengeRebutPressSecondReply() async throws {
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .review, req.seat.id == TableFix.sol.id {
                let shown = TableFake.groups(Self.labelPattern, req.prompt)
                let opusLabel = shown.first { $0[1] == "claude-opus-5-5" }![0]
                var review: ReviewPayload = try TableJSON.parse(try base(req).text)
                review.objections = [ReviewObjection(ref: "\(opusLabel).1", kind: .factual, severity: .high, text: "This is wrong")]
                return TableFake.reply(TableFix.json(review), req)
            }
            return try base(req)
        }
        let run = try await execute(deep(), fake)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        XCTAssertEqual(run.challenge.map(\.round), [1, 2])
        XCTAssertTrue(run.challenge.allSatisfy { $0.gavelDone && $0.done && $0.items.count == 1 && $0.responses.count == 1 })
        XCTAssertEqual(run.challenge[1].items[0].key, run.challenge[0].items[0].key)
        XCTAssertEqual(stages(run)[.challenge], 4)
        XCTAssertEqual(run.calls.count, 14)
        let prompts = await fake.prompts(.challenge)
        XCTAssertTrue(prompts[2].contains("Decide for each rebutted claim") && prompts[2].contains("Author rebuttal: Because evidence"))
        XCTAssertTrue(prompts[3].contains("Challenge: Why is this true?"))
    }

    func testRebuttalSourcesReachTheRoundTwoGavelAndTheEditor() async throws {
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .review, req.seat.id == TableFix.sol.id {
                let shown = TableFake.groups(Self.labelPattern, req.prompt)
                var review: ReviewPayload = try TableJSON.parse(try base(req).text)
                review.objections = [ReviewObjection(ref: "\(shown.first { $0[1] == "claude-opus-5-5" }![0]).1", kind: .factual, severity: .high, text: "Wrong")]
                return TableFake.reply(TableFix.json(review), req)
            }
            if req.stage == .challenge, !req.prompt.contains("You hold the challenge role") {
                let ref = TableFake.groups(#"(?m)^([A-Z]\.\d+): "#, req.prompt)[0][0]
                let answer = AuthorResponsePayload(responses: [AuthorResponse(ref: ref, stance: .rebut, text: "Because",
                                                                               sources: [TableSource(url: "https://example.org/proof", quote: "it holds")])])
                return TableFake.reply(TableFix.json(answer), req)
            }
            return try base(req)
        }
        let run = try await execute(deep(), fake)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        let gavelPrompts = await fake.prompts(.challenge)
        XCTAssertTrue(gavelPrompts[2].contains("https://example.org/proof \"it holds\""))
        let edit = await fake.prompts(.edit)[0]
        XCTAssertTrue(edit.contains("https://example.org/proof"))
    }

    // (d) dissent needs a margin note

    func testSurvivingDissentWithoutAMarginNoteIsACodeCheck() async throws {
        let base = TableFake.standard()
        func makeFake(withNote: Bool) -> TableFake {
            TableFake(gateOpening(base: { req in
                if req.stage == .challenge, !req.prompt.contains("You hold the challenge role") {
                    let ref = TableFake.groups(#"(?m)^([A-Z]\.\d+): "#, req.prompt)[0][0]
                    return TableFake.reply(TableFix.json(AuthorResponsePayload(responses: [AuthorResponse(ref: ref, stance: .dissent, text: "I still disagree")])), req)
                }
                if req.stage == .edit, withNote {
                    // One note for every claim the prompt lists as challenged or contested-but-undebated.
                    let refs = TableFake.groups(#"(?m)^([A-Z]\.\d+)(?: challenged|: )"#, req.prompt).map { $0[0] }
                    var e: EditPayload = try TableJSON.parse(try base(req).text)
                    e.marginNotes = refs.map { EditMarginNote(claim: $0, dissent: "Author disagrees", by: "author") }
                    return TableFake.reply(TableFix.json(e), req)
                }
                return try base(req)
            }))
        }
        let missing = try await execute(TableFix.balanced(), makeFake(withNote: false))
        XCTAssertEqual(missing.state, .complete, missing.error ?? "")
        XCTAssertEqual(missing.challenge.first?.responses.first?.stance, .dissent)
        XCTAssertTrue(missing.codeChecks.contains { $0.hasPrefix("check: no margin note for contested claim") }, "\(missing.codeChecks)")
        let noted = try await execute(TableFix.balanced(), makeFake(withNote: true))
        XCTAssertFalse(noted.codeChecks.contains { $0.hasPrefix("check: no margin note") }, "\(noted.codeChecks)")
    }

    // (e) cancellation

    func testCancellationStopsFurtherCalls() async throws {
        let fake = TableFake(TableFake.standard(), delay: { _ in 300_000_000 })
        let plan = try TablePlan(sessionID: UUID(), question: "Q", setup: TableFix.balanced())
        let engine = TableEngine(client: fake, costEstimate: TableFix.priced)
        let task = Task { await engine.execute(plan: plan) }
        try await Task.sleep(nanoseconds: 80_000_000)
        task.cancel()
        let run = await task.value
        XCTAssertEqual(run.state, .cancelled)
        let requests = await fake.requests
        XCTAssertLessThanOrEqual(requests.count, 3)
        XCTAssertTrue(requests.allSatisfy { $0.stage == .draft })
        XCTAssertTrue(run.usageUnknown)
    }

    // (f) per-call timeout

    func testPerCallTimeoutFailsTheCallPausesTheRunAndMarksUsageUnknown() async throws {
        let base = TableFake.standard()
        let fake = TableFake(base, delay: { $0.seat.id == TableFix.kimi.id ? 20_000_000_000 : 3_000_000 })
        var setup = TableFix.balanced(); setup.limits.perCallSeconds = 30
        let plan = try TablePlan(sessionID: UUID(), question: "Q", setup: setup)
        // 10 ms per timer second: the 30 s call limit plus 5 s grace becomes 350 ms.
        let run = await TableEngine(client: fake, timerUnit: 10_000_000, costEstimate: TableFix.priced).execute(plan: plan)
        XCTAssertEqual(run.state, .paused); XCTAssertEqual(run.pause?.code, "timedOut")
        let slow = run.calls.first { $0.seat == TableFix.kimi.id }
        XCTAssertEqual(slow?.state, .failed)
        XCTAssertEqual(slow?.errorCode, "timedOut")
        XCTAssertNil(slow?.tokens)
        XCTAssertTrue(run.usageUnknown)
        XCTAssertTrue(TableRender.markdown(run).contains("some usage unknown"))
        XCTAssertEqual(Set(run.drafts.map(\.seat)), [TableFix.opus.id, TableFix.sol.id])
        let request = await fake.requests.first { $0.seat.id == TableFix.kimi.id }
        XCTAssertEqual(request?.timeoutSeconds, 30)
    }

    // Cost caps: tier cap on OpenRouter tables, noPrice refusal, shared output bound

    func testAPlanWithAnOpenRouterSeatAlwaysCarriesACostCap() throws {
        func cap(_ setup: TableSetup) throws -> Double? { try TablePlan(sessionID: UUID(), question: "Q", setup: setup).setup.limits.maxCostUSD }
        XCTAssertEqual(try cap(TableFix.fast()), 0.05)
        XCTAssertEqual(try cap(TableFix.balanced()), 0.40)
        var deep = TableFix.balanced(); deep.tier = .deep
        XCTAssertEqual(try cap(deep), 1.50)
        var own = TableFix.balanced(); own.limits.maxCostUSD = 0.12
        XCTAssertEqual(try cap(own), 0.12, "the owner's cap wins")
        var zero = TableFix.balanced(); zero.limits.maxCostUSD = 0
        XCTAssertEqual(try cap(zero), 0)
        let subscriptionsOnly = TableSetup(mode: .plan, tier: .balanced, drafters: [TableFix.opus, TableFix.sol], editorPool: [TableFix.sonnet],
                                           fixedEditor: true, limits: TableLimits(maxCalls: 12))
        XCTAssertNil(try cap(subscriptionsOnly), "no OpenRouter seat, no dollar cap")
        XCTAssertNil(try cap(TableFix.privateTier()))
    }

    func testTheTierCapStopsAnOpenRouterTableThatHadNoCapOfItsOwn() async throws {
        let plan = try TablePlan(sessionID: UUID(), question: "Q", setup: TableFix.fast())   // cap $0.05
        let base = TableFake.standard()
        let fake = TableFake { req in
            var reply = try base(req)
            if req.seat.provider == .openrouter { reply.costUSD = 0.04 }
            return reply
        }
        let run = await TableEngine(client: fake, costEstimate: { seat, _, _ in seat.provider == .openrouter ? 0.04 : 0 }).execute(plan: plan)
        XCTAssertEqual(run.state, .usageLimit, run.error ?? "")
        XCTAssertTrue(run.error?.contains("Cost cap of $0.05") == true || run.error?.contains("Cost cap reached") == true, run.error ?? "")
        let paid = await fake.requests.filter { $0.seat.provider == .openrouter }.count
        XCTAssertEqual(paid, 1, "one $0.04 call fit under $0.05; the next worst case did not")
    }

    func testAnOpenRouterSeatWithoutARegistryPriceIsRefusedBeforeDispatch() async throws {
        let plan = try TablePlan(sessionID: UUID(), question: "Q", setup: TableFix.balanced())
        let fake = TableFake()
        let run = await TableEngine(client: fake).execute(plan: plan)   // default estimate knows no price
        XCTAssertEqual(run.state, .failed)
        XCTAssertTrue(run.error?.contains("noPrice") == true, run.error ?? "")
        let providers = await fake.requests.map(\.seat.provider)
        XCTAssertFalse(providers.contains(.openrouter), "nothing was sent to an unpriced OpenRouter model")
        // A subscription-only table needs no price.
        let subs = TableSetup(mode: .plan, tier: .balanced, drafters: [TableFix.opus, TableFix.sol], editorPool: [TableFix.sonnet],
                              fixedEditor: true, limits: TableLimits(maxCalls: 12))
        let ok = await TableEngine(client: TableFake()).execute(plan: try TablePlan(sessionID: UUID(), question: "Q", setup: subs))
        XCTAssertEqual(ok.state, .complete, ok.error ?? "")
    }

    func testTheReservationUsesTheSameOutputBoundAsTheRequest() async throws {
        final class Seen: @unchecked Sendable {
            private let lock = NSLock(); private var values: [String: [Int]] = [:]
            func add(_ key: String, _ value: Int) { lock.lock(); values[key, default: []].append(value); lock.unlock() }
            var all: [String: [Int]] { lock.lock(); defer { lock.unlock() }; return values }
        }
        let seen = Seen()
        var setup = TableFix.balanced(rounds: 0)
        setup.efforts = TableEfforts(drafts: .high, reviews: .low, editor: .medium, audit: .low)
        let plan = try TablePlan(sessionID: UUID(), question: "Q", setup: setup)
        let estimate: @Sendable (TableSeat, Int, Int) -> Double? = { seat, _, tokens in
            if seat.provider == .openrouter { seen.add(seat.id == TableFix.kimi.id ? "kimiDraftOrReview" : "other", tokens) }
            return 0
        }
        let fake = TableFake()
        _ = await TableEngine(client: fake, costEstimate: estimate).execute(plan: plan)
        // Kimi drafts at high (10,000) and then reviews at low (3,000).
        XCTAssertEqual(seen.all["kimiDraftOrReview"], [10_000, 3_000])
        XCTAssertEqual(TableBudget.maxOutputTokens(stage: .draft, effort: .high), 10_000)
        XCTAssertEqual(TableBudget.maxOutputTokens(stage: .draft, effort: .medium), 8_000)
        XCTAssertEqual(TableBudget.maxOutputTokens(stage: .fix, effort: .low), 6_000)
        XCTAssertEqual(TableBudget.maxOutputTokens(stage: .audit, effort: .high), 3_000)
    }

    func testEstimatePassedToTheClientIsTheWorstCaseForOpenRouterOnly() async throws {
        let plan = try TablePlan(sessionID: UUID(), question: "Q", setup: TableFix.balanced(rounds: 0))
        let fake = TableFake()
        _ = await TableEngine(client: fake, costEstimate: { seat, _, _ in seat.provider == .openrouter ? 0.01 : 0.5 }).execute(plan: plan)
        let requests = await fake.requests
        XCTAssertTrue(requests.filter { $0.seat.provider == .openrouter }.allSatisfy { $0.estimatedCostUSD == 0.01 })
        XCTAssertTrue(requests.filter { $0.seat.provider != .openrouter }.allSatisfy { $0.estimatedCostUSD == nil })
    }

    // Single-use plans, checkpoint failures, fix provenance

    func testAPlanRunsOnceAndABusyEngineRefusesWithAFreshRunID() async throws {
        let fake = TableFake()
        let plan = try TablePlan(sessionID: UUID(), question: "Q", setup: TableFix.balanced())
        let engine = TableEngine(client: fake, costEstimate: TableFix.priced)
        let first = await engine.execute(plan: plan)
        XCTAssertEqual(first.state, .complete)
        let before = await fake.requests.count
        let again = await engine.execute(plan: plan)
        XCTAssertEqual(again.state, .failed)
        XCTAssertTrue(again.error?.contains("already used") == true, again.error ?? "")
        XCTAssertNotEqual(again.runID, first.runID)
        let after = await fake.requests.count
        XCTAssertEqual(before, after)

        let slow = TableFake(TableFake.standard(), delay: { _ in 80_000_000 })
        let busy = TableEngine(client: slow, costEstimate: TableFix.priced)
        let live = try TablePlan(sessionID: UUID(), question: "Q", setup: TableFix.balanced())
        let task = Task { await busy.execute(plan: live) }
        try await Task.sleep(nanoseconds: 30_000_000)
        let other = try TablePlan(sessionID: UUID(), question: "Q2", setup: TableFix.balanced())
        let refused = await busy.execute(plan: other)
        XCTAssertEqual(refused.state, .failed)
        XCTAssertEqual(refused.error, "another table run is active")
        XCTAssertNotEqual(refused.runID, live.id)
        let finished = await task.value
        XCTAssertEqual(finished.state, .complete)
    }

    func testFailedCheckpointStopsBeforeTheNextCallAndKeepsTheRunInMemory() async throws {
        struct Boom: Error {}
        let fake = TableFake()
        let plan = try TablePlan(sessionID: UUID(), question: "Q", setup: TableFix.balanced())
        let none = await TableEngine(client: fake, checkpoint: { _ in throw Boom() }, costEstimate: TableFix.priced).execute(plan: plan)
        XCTAssertEqual(none.state, .failed)
        XCTAssertTrue(none.error?.hasPrefix("Could not save the run; no further calls") == true, none.error ?? "")
        let noRequests = await fake.requests
        XCTAssertTrue(noRequests.isEmpty)

        let later = TableFake()
        let plan2 = try TablePlan(sessionID: UUID(), question: "Q", setup: TableFix.balanced())
        let partial = await TableEngine(client: later, checkpoint: { run in if run.drafts.count >= 1 { throw Boom() } }, costEstimate: TableFix.priced).execute(plan: plan2)
        XCTAssertEqual(partial.state, .failed)
        XCTAssertTrue(partial.error?.hasPrefix("Could not save the run; no further calls") == true, partial.error ?? "")
        XCTAssertFalse(partial.drafts.isEmpty, "the in-memory run is still returned")
        let reviews = await later.count(.review)
        XCTAssertEqual(reviews, 0)
    }

    func testFixReceivesTheEditAsJSONWithDraftsAndRecordsDroppedProvenance() async throws {
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .audit {
                return TableFake.reply(TableFix.json(AuditPayload(findings: [AuditFinding(kind: .constraint, severity: .high, text: "Breaks the budget", fix: "Cut")])), req)
            }
            if req.stage == .fix { return TableFake.reply(TableFix.json(EditPayload(title: "Fixed", answer: "Final answer", claims: [EditClaim(text: "Merged claim")])), req) }
            return try base(req)
        }
        let run = try await execute(TableFix.balanced(), fake)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        let fix = await fake.prompts(.fix)[0]
        XCTAssertTrue(fix.contains("CURRENT DOCUMENT (JSON):\n{"))
        XCTAssertTrue(fix.contains("\"support\":[\"A.1\",\"B.1\"]"))
        XCTAssertTrue(fix.contains("DRAFT A") && fix.contains("A.0 Answer:"))
        XCTAssertTrue(run.codeChecks.contains("fix dropped 2 provenance tags"), "\(run.codeChecks)")
    }

    func testASaveFailureKeepsItsSpecificReasonInTheHaltMessage() async throws {
        struct Full: LocalizedError { var errorDescription: String? { "A session holds at most fifty table runs. Nothing was saved." } }
        let plan = try TablePlan(sessionID: UUID(), question: "Q", setup: TableFix.balanced())
        let run = await TableEngine(client: TableFake(), checkpoint: { _ in throw Full() }, costEstimate: TableFix.priced).execute(plan: plan)
        XCTAssertEqual(run.state, .failed)
        XCTAssertTrue(run.error?.hasPrefix("Could not save the run; no further calls: ") == true, run.error ?? "")
        XCTAssertTrue(run.error?.contains("fifty table runs") == true, run.error ?? "")
        let text = try XCTUnwrap(TableFailureText.forRun(run))
        XCTAssertTrue(text.sentence.contains("50 runs"), text.sentence)
        XCTAssertTrue(text.action.contains("new session"), text.action)
    }

    func testDraftWordCountOutsideTheGuideIsAWarningNotAFailure() async throws {
        let base = TableFake.standard()
        let long = (0..<400).map { "word\($0)" }.joined(separator: " ")
        let fake = TableFake { req in
            if req.stage == .draft, req.seat.id == TableFix.opus.id {
                return TableFake.reply(TableFix.json(DraftPayload(answer: "Answer from [[claude-opus-5-5]] " + long, claims: [DraftClaim(text: "c", central: true, topic: "t1")])), req)
            }
            return try base(req)
        }
        let run = try await execute(TableFix.balanced(), fake)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        XCTAssertNil(run.calls.first { $0.seat == TableFix.opus.id && $0.stage == .draft }?.warning)
        XCTAssertNotNil(run.calls.first { $0.seat == TableFix.sol.id && $0.stage == .draft }?.warning)
        XCTAssertTrue(TableRender.markdown(run).contains("- Warning (call"))
    }

    func testUnknownLongTopicBecomesNullAndIsNotRejected() async throws {
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .draft, req.seat.id == TableFix.opus.id {
                return TableFake.reply(TableFix.json(DraftPayload(answer: "Answer from [[claude-opus-5-5]]",
                    claims: [DraftClaim(text: "c", central: true, topic: String(repeating: "t", count: 500))])), req)
            }
            return try base(req)
        }
        let run = try await execute(TableFix.balanced(), fake)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        XCTAssertNil(run.drafts.first { $0.seat == TableFix.opus.id }?.payload.claims[0].topic)
    }

    func testResumeNeverRepeatsAParsedChallengeAnswerEvenWhenNothingInItWasUsable() async throws {
        let base = TableFake.standard()
        // The author answers a ref that is not one of its own; the validator rejects it twice, so use an unusable-but-valid reply instead.
        let fake = TableFake(gateOpening(base: { req in
            if req.stage == .challenge, !req.prompt.contains("You hold the challenge role") {
                return TableFake.reply(TableFix.json(AuthorResponsePayload(responses: [AuthorResponse(ref: TableFake.groups(#"(?m)^([A-Z]\.\d+): "#, req.prompt)[0][0], stance: .concede)])), req)
            }
            if req.stage == .edit { throw TableCallError(code: "timedOut", message: "x") }
            return try base(req)
        }))
        let session = UUID()
        let first = try await execute(TableFix.balanced(), fake, session: session)
        XCTAssertEqual(first.state, .paused)
        let challenges = await fake.count(.challenge)
        await fake.use(gateOpening())
        let second = try await execute(TableFix.balanced(), fake, resume: first, session: session)
        XCTAssertEqual(second.state, .complete, second.error ?? "")
        let after = await fake.count(.challenge)
        XCTAssertEqual(after, challenges, "gavel and author answers were persisted with their calls")
    }
}

final class TableLocalOrderTests: XCTestCase {
    func testLocalSeatsAreGroupedByModelAndCloudSeatsAreLeftOut() {
        let a1 = TableSeat(provider: .ollama, model: "a"), b = TableSeat(provider: .ollama, model: "b")
        let cloud = TableSeat(provider: .claude, model: "claude-haiku-5-5"), a2 = TableSeat(provider: .ollama, model: "a")
        XCTAssertEqual(TableEngine.localOrder([a1, b, cloud, a2]).map(\.id), [a1.id, a2.id, b.id])
        XCTAssertEqual(TableEngine.localOrder([b, a1]).map(\.id), [b.id, a1.id])
        XCTAssertTrue(TableEngine.localOrder([cloud]).isEmpty)
    }
}
