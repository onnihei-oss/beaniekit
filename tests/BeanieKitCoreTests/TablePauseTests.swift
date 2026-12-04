import XCTest
@testable import BeanieKitCore

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
}
private actor Sleeps {
    var seconds: [Int] = []
    func add(_ value: Int) { seconds.append(value) }
}
private actor Checkpoints {
    var invalid: [String] = []
    func add(_ run: TableRun) { do { try run.validate() } catch { invalid.append("\(run.state): \(error.localizedDescription)") } }
}

final class TablePauseTests: XCTestCase {
    private let question = "How do we ship the game?"
    private let session = UUID()
    private let quota = TableCallError(code: "quotaOrBilling", message: "out of credit")

    /// Throws `error` for every call matching `where`; everything else is the standard fixture reply.
    private func failing(_ error: TableCallError, where match: @escaping @Sendable (TableCallRequest) -> Bool,
                         base: @escaping TableFake.Handler = TableFake.standard()) -> TableFake {
        TableFake({ req in
            if match(req) { throw error }
            return try base(req)
        })
    }
    private func run(_ setup: TableSetup, _ fake: TableFake, resume: TableRun? = nil, choice: TableResumeChoice? = nil,
                     engine: ((TableCalling, @escaping @Sendable (TableRun) async -> Void) -> TableEngine)? = nil) async throws -> TableRun {
        let plan = try TablePlan(sessionID: session, question: question, setup: setup, resume: resume, choice: choice)
        let checkpoints = Checkpoints()
        let table = engine?(fake, { await checkpoints.add($0) }) ?? TableEngine(client: fake, checkpoint: { await checkpoints.add($0) }, costEstimate: TableFix.priced)
        let result = await table.execute(plan: plan)
        let invalid = await checkpoints.invalid
        XCTAssertTrue(invalid.isEmpty, "the engine wrote a run its own validate() rejects: \(invalid)")
        return result
    }
    private var noChallenge: TableSetup { TableFix.balanced(rounds: 0) }

    // MARK: Pause

    func testQuotaPausesKeepsFinishedDraftsAndMakesNoFurtherCalls() async throws {
        let fake = failing(quota) { $0.stage == .draft && $0.seat.id == TableFix.sol.id }
        let paused = try await run(noChallenge, fake)
        XCTAssertEqual(paused.state, .paused)
        XCTAssertEqual(paused.shownState, .paused)
        let pause = try XCTUnwrap(paused.pause)
        XCTAssertEqual(pause.seat, TableFix.sol.id)
        XCTAssertEqual(pause.stage, .draft)
        XCTAssertEqual(pause.code, "quotaOrBilling")
        XCTAssertTrue(pause.canDropSeat)
        XCTAssertEqual(Set(paused.drafts.map(\.seat)), [TableFix.opus.id, TableFix.kimi.id])
        let requests = await fake.requests
        XCTAssertEqual(requests.count, 3, "three drafts were dispatched together and nothing after the pause")
        XCTAssertEqual(paused.reviews.count, 0)
        XCTAssertEqual(paused.calls.first { $0.seat == TableFix.sol.id }?.errorCode, "quotaOrBilling")
        let receipt = TableRender.markdown(paused)
        XCTAssertTrue(receipt.contains("Paused at draft"), receipt)
        XCTAssertNoThrow(try paused.validate())
    }

    func testModelAndLocalUnavailableAndLongRateLimitPause() async throws {
        for (code, retry) in [("modelUnavailable", nil), ("localUnavailable", nil), ("rateLimited", 120), ("rateLimited", nil)] as [(String, Int?)] {
            let sleeps = Sleeps()
            let error = TableCallError(code: code, message: "no", retryAfterSeconds: retry)
            let fake = failing(error) { $0.stage == .edit }
            let paused = try await run(noChallenge, fake, engine: { client, hook in
                TableEngine(client: client, checkpoint: hook, costEstimate: TableFix.priced, sleeper: { await sleeps.add($0) })
            })
            XCTAssertEqual(paused.state, .paused, "\(code) \(String(describing: retry))")
            XCTAssertEqual(paused.pause?.stage, .edit)
            XCTAssertEqual(paused.pause?.retryAfterSeconds, retry)
            XCTAssertEqual(paused.pause?.canDropSeat, false, "the editor is not a drafter")
            XCTAssertEqual(paused.drafts.count, 3)
            XCTAssertEqual(paused.reviews.count, 3)
            XCTAssertNotNil(paused.gate)
            let slept = await sleeps.seconds
            XCTAssertTrue(slept.isEmpty)
        }
    }

    /// Workstream B: a seat failure at call 1 (auth, timeout) pauses, keeps the other draft, and the run completes
    /// after "continue without it", with one draft left and nothing redone.
    func testSeatFailureAtTheFirstCallPausesKeepsTheOtherDraftAndCompletesWithoutIt() async throws {
        for error in [TableCallError(code: "authenticationRejected", message: "signed out"),
                      TableCallError(code: "timedOut", message: "The call timed out after 120 seconds.")] {
            let paused = try await run(TableFix.fast(), failing(error) { $0.stage == .draft && $0.seat.id == TableFix.sol.id })
            XCTAssertEqual(paused.state, .paused, error.code); XCTAssertEqual(paused.pause?.code, error.code)
            XCTAssertEqual(paused.pause?.canDropSeat, true, "one other drafter and the editor remain")
            XCTAssertEqual(paused.drafts.map(\.seat), [TableFix.deepseek.id], "the other draft is kept")
            let second = TableFake()
            let done = try await run(TableFix.fast(), second, resume: paused, choice: .dropSeat)
            XCTAssertEqual(done.state, .complete, done.error ?? "")
            let stages = await second.requests.map(\.stage)
            XCTAssertFalse(stages.contains(.draft), "the kept draft is not redone")
            XCTAssertFalse(stages.contains(.review), "one draft left: nothing to review")
            XCTAssertTrue(stages.contains(.edit))
            XCTAssertEqual(done.spine, TableFix.deepseek.id)
            XCTAssertTrue(done.skipped.contains { $0.stage == .review })
            XCTAssertEqual(done.substitutions.map(\.kind), [.drop]); XCTAssertNil(done.substitutions.first?.role)
        }
    }

    func testInvalidReplyAfterRepairPausesAndCompletesWithoutTheSeat() async throws {
        let base = TableFake.standard()
        let bad = TableFake { req in
            if req.stage == .draft, req.seat.id == TableFix.sol.id { return TableFake.reply("{ not valid", req) }
            return try base(req)
        }
        let paused = try await run(TableFix.fast(), bad)
        XCTAssertEqual(paused.state, .paused); XCTAssertEqual(paused.pause?.code, "invalidReply")
        XCTAssertEqual(paused.calls.filter { $0.seat == TableFix.sol.id }.count, 2, "the call and its one repair")
        XCTAssertEqual(paused.drafts.map(\.seat), [TableFix.deepseek.id])
        let done = try await run(TableFix.fast(), TableFake(), resume: paused, choice: .dropSeat)
        XCTAssertEqual(done.state, .complete, done.error ?? "")
    }

    func testRequestErrorsStillFailTheRun() async throws {
        for code in ["requestRejected", "configurationRejected", "buildBudget"] {
            let result = try await run(noChallenge, failing(TableCallError(code: code, message: "x")) { $0.stage == .draft && $0.seat.id == TableFix.sol.id })
            XCTAssertEqual(result.state, .failed, code); XCTAssertNil(result.pause)
        }
    }

    func testAFailedEditorOrAuditorIsDroppedOnlyFromThatRole() async throws {
        // The editor fails: continuing without it uses the next eligible editor and keeps every draft.
        var twoEditors = noChallenge
        twoEditors.editorPool = [TableFix.seat(.openrouter, "google/gemini-4-carbon", 90), TableFix.seat(.openrouter, "deepseek/deepseek-v4.1-flash", 91)]
        XCTAssertNoThrow(try twoEditors.validate())
        let edit = try await run(twoEditors, failing(quota) { $0.stage == .edit })
        XCTAssertEqual(edit.pause?.stage, .edit)
        XCTAssertEqual(edit.pause?.canDropSeat, true, "the pool has another eligible editor")
        let edited = try await run(twoEditors, TableFake(), resume: edit, choice: .dropSeat)
        XCTAssertEqual(edited.state, .complete, edited.error ?? "")
        XCTAssertEqual(edited.drafts.count, edit.drafts.count, "drafts are kept")
        XCTAssertEqual(edited.substitutions.first?.role, .editor)
        XCTAssertNotEqual(edited.editor, edit.pause?.seat)
        // The auditor fails: continuing without it ends with code checks only.
        let audit = try await run(noChallenge, failing(quota) { $0.stage == .audit })
        XCTAssertEqual(audit.pause?.canDropSeat, true)
        let done = try await run(noChallenge, TableFake(), resume: audit, choice: .dropSeat)
        XCTAssertEqual(done.state, .complete, done.error ?? "")
        XCTAssertEqual(done.substitutions.first?.role, .auditor)
    }

    /// Review item 1: a billed reply with no reported cost stops the run (usage unknown); it never pauses for a retry.
    func testUsageUnknownStopsInsteadOfPausing() async throws {
        let result = try await run(noChallenge, failing(TableCallError(code: "usageUnknown", message: "no cost")) { $0.stage == .draft && $0.seat.id == TableFix.sol.id })
        XCTAssertEqual(result.state, .usageUnknown); XCTAssertNil(result.pause)
    }

    /// Review note 12: a pause asked for before the run starts applies to its first call.
    func testAPauseRequestedBeforeTheRunStartsIsKept() async throws {
        let plan = try TablePlan(sessionID: session, question: question, setup: noChallenge)
        let fake = TableFake()
        let engine = TableEngine(client: fake, costEstimate: TableFix.priced)
        await engine.requestPause(runID: plan.id)
        let result = await engine.execute(plan: plan)
        XCTAssertEqual(result.state, .paused); XCTAssertEqual(result.error, TableEngine.ownerPauseMessage)
        let count = await fake.requests.count
        XCTAssertEqual(count, 0)
        // The flag ends with the run: a resume runs normally.
        let done = await engine.execute(plan: try TablePlan(sessionID: session, question: question, setup: noChallenge, resume: result))
        XCTAssertEqual(done.state, .complete, done.error ?? "")
    }

    func testSpineLabelsAreReadLeniently() {
        for raw in ["A", "a", " Draft A", "DRAFT A.", "(A)", "draft: a", "Label A"] { XCTAssertEqual(TableGate.spineLabel(raw), "A", raw) }
        XCTAssertEqual(TableGate.spineLabel("Draft AB"), "DRAFT AB", "anything else stays as written and fails validation")
    }

    // MARK: Resume choices

    func testResumeWaitDoesNotRepeatFinishedCalls() async throws {
        let first = failing(quota) { $0.stage == .draft && $0.seat.id == TableFix.sol.id }
        let paused = try await run(noChallenge, first)
        let second = TableFake()
        let done = try await run(noChallenge, second, resume: paused, choice: .wait)
        XCTAssertEqual(done.state, .complete, done.error ?? "")
        XCTAssertNil(done.pause)
        let draftCalls = await second.count(.draft), allCalls = await second.requests.count
        XCTAssertEqual(draftCalls, 1, "only the paused seat drafts again")
        XCTAssertEqual(allCalls, 1 + 3 + 1 + 1, "one draft, three reviews, edit, audit")
        XCTAssertEqual(done.drafts.count, 3)
        XCTAssertEqual(done.waits.count, 1)
        XCTAssertEqual(done.waits.first?.reason, "owner")
        XCTAssertFalse(done.partiallySubstituted)
        XCTAssertEqual(done.calls.count, 3 + allCalls, "earlier calls stay in the run, including the failed one")
        XCTAssertTrue(TableRender.markdown(done).contains("- Wait: gpt-6.2-sol at draft"))
    }

    func testPlainResumeWithoutChoiceCountsAsWaiting() async throws {
        let paused = try await run(noChallenge, failing(quota) { $0.stage == .audit })
        let done = try await run(noChallenge, TableFake(), resume: paused)
        XCTAssertEqual(done.state, .complete, done.error ?? "")
        XCTAssertEqual(done.waits.count, 1)
    }

    func testDropSeatInDraftStageContinuesWithTwoDrafters() async throws {
        let paused = try await run(noChallenge, failing(quota) { $0.stage == .draft && $0.seat.id == TableFix.sol.id })
        let second = TableFake()
        let done = try await run(noChallenge, second, resume: paused, choice: .dropSeat)
        XCTAssertEqual(done.state, .complete, done.error ?? "")
        XCTAssertEqual(Set(done.drafts.map(\.seat)), [TableFix.opus.id, TableFix.kimi.id])
        XCTAssertEqual(Set(done.reviews.map(\.reviewer)), [TableFix.opus.id, TableFix.kimi.id])
        XCTAssertEqual(Set((done.borda ?? [:]).keys), [TableFix.opus.id, TableFix.kimi.id], "Borda over the two remaining seats")
        XCTAssertEqual(done.spine, TableFix.opus.id)
        let seats = await second.requests.map(\.seat.id)
        XCTAssertFalse(seats.contains(TableFix.sol.id), "the dropped seat is never called again")
        XCTAssertEqual(done.substitutions.count, 1)
        XCTAssertEqual(done.substitutions.first?.kind, .drop)
        XCTAssertFalse(done.partiallySubstituted)
        XCTAssertTrue(TableRender.markdown(done).contains("- Dropped seat: gpt-6.2-sol at draft"))
        XCTAssertNoThrow(try done.validate())
    }

    func testDropSeatInReviewStageDiscardsItsDraftAndRanksOverTheRest() async throws {
        let paused = try await run(noChallenge, failing(quota) { $0.stage == .review && $0.seat.id == TableFix.sol.id })
        XCTAssertEqual(paused.state, .paused)
        XCTAssertEqual(paused.pause?.stage, .review)
        XCTAssertEqual(paused.drafts.count, 3)
        XCTAssertEqual(paused.reviews.count, 2)
        let second = TableFake()
        let done = try await run(noChallenge, second, resume: paused, choice: .dropSeat)
        XCTAssertEqual(done.state, .complete, done.error ?? "")
        XCTAssertEqual(Set(done.drafts.map(\.seat)), [TableFix.opus.id, TableFix.kimi.id], "the dropped seat's finished draft is discarded")
        XCTAssertEqual(Set(done.reviews.map(\.reviewer)), [TableFix.opus.id, TableFix.kimi.id])
        XCTAssertEqual(Set((done.borda ?? [:]).keys), [TableFix.opus.id, TableFix.kimi.id])
        let reviewCalls = await second.count(.review)
        XCTAssertEqual(reviewCalls, 0, "both remaining reviewers had already reviewed")
        XCTAssertEqual(done.editLabels.count, 2)
    }

    func testDropSeatFromFourDraftersKeepsThreeAndRunsFullBorda() async throws {
        let fourth = TableFix.seat(.openrouter, "deepseek/deepseek-v4.1-flash", 6)
        let setup = TableSetup(mode: .plan, tier: .deep, drafters: [TableFix.opus, TableFix.sol, TableFix.kimi, fourth],
                               editorPool: [TableFix.fable, TableFix.astra], auditorPool: [TableFix.hydrogen], challengeRounds: 0,
                               limits: TableLimits(maxCalls: 40))
        let paused = try await run(setup, failing(quota) { $0.stage == .draft && $0.seat.id == fourth.id })
        let done = try await run(setup, TableFake(), resume: paused, choice: .dropSeat)
        XCTAssertEqual(done.state, .complete, done.error ?? "")
        XCTAssertEqual(done.borda?.count, 3)
        XCTAssertEqual(done.reviews.count, 3)
    }

    func testSwapMarksPartiallySubstitutedAndKeepsTheSeatSlot() async throws {
        let paused = try await run(noChallenge, failing(quota) { $0.stage == .draft && $0.seat.id == TableFix.sol.id })
        let replacement = TableFix.seat(.openrouter, "qwen/qwen4-max", 77)
        let second = TableFake()
        let done = try await run(noChallenge, second, resume: paused, choice: .swap(replacement))
        XCTAssertEqual(done.state, .complete, done.error ?? "")
        XCTAssertTrue(done.partiallySubstituted)
        XCTAssertEqual(done.drafts.count, 3)
        XCTAssertEqual(done.setup.allSeats, noChallenge.allSeats, "the frozen setup is never edited")
        XCTAssertEqual(done.setup.limits.maxCostUSD, 0.40, "an OpenRouter table carries the tier cap")
        XCTAssertEqual(done.substitutions.first?.kind, .swap)
        XCTAssertEqual(done.substitutions.first?.replacement?.model, "qwen/qwen4-max")
        XCTAssertEqual(done.substitutions.first?.replacement?.id, TableFix.sol.id, "the slot keeps its seat id")
        let later = done.calls.filter { $0.seat == TableFix.sol.id && $0.state == .succeeded }
        XCTAssertFalse(later.isEmpty)
        XCTAssertTrue(later.allSatisfy { $0.requestedModel == "qwen/qwen4-max" && $0.provider == .openrouter },
                      "later calls record the model that actually answered")
        XCTAssertTrue(TableRender.markdown(done).contains("Swapped seat: gpt-6.2-sol -> qwen/qwen4-max"))
        XCTAssertTrue(TableRender.markdown(done).contains("Partially substituted"))
    }

    func testSwapMayChooseAnyFamilyEvenOneAlreadyAtTheTable() async throws {
        let paused = try await run(noChallenge, failing(quota) { $0.stage == .draft && $0.seat.id == TableFix.sol.id })
        let sameFamily = TableFix.seat(.claude, "claude-sonnet-5-5", 78)
        let done = try await run(noChallenge, TableFake(), resume: paused, choice: .swap(sameFamily))
        XCTAssertEqual(done.state, .complete, done.error ?? "")
        XCTAssertTrue(done.partiallySubstituted)
    }

    func testSwappingTheAuditorDoesNotMarkThePartiallySubstituted() async throws {
        let paused = try await run(noChallenge, failing(TableCallError(code: "modelUnavailable", message: "gone")) { $0.stage == .audit })
        XCTAssertEqual(paused.pause?.stage, .audit)
        XCTAssertEqual(paused.pause?.canDropSeat, true, "a failed auditor can always be left out")
        let done = try await run(noChallenge, TableFake(), resume: paused, choice: .swap(TableFix.seat(.openrouter, "google/gemini-4-carbon", 79)))
        XCTAssertEqual(done.state, .complete, done.error ?? "")
        XCTAssertFalse(done.partiallySubstituted)
        XCTAssertEqual(done.substitutions.count, 1)
    }

    func testSwapTheEditorMarksPartiallySubstituted() async throws {
        let paused = try await run(noChallenge, failing(quota) { $0.stage == .edit })
        let done = try await run(noChallenge, TableFake(), resume: paused, choice: .swap(TableFix.seat(.openrouter, "google/gemini-4-carbon", 80)))
        XCTAssertEqual(done.state, .complete, done.error ?? "")
        XCTAssertTrue(done.partiallySubstituted)
        XCTAssertEqual(done.calls.last { $0.stage == .edit }?.requestedModel, "google/gemini-4-carbon")
    }

    func testSecondPauseAfterAResumeIsStillResumable() async throws {
        let first = try await run(noChallenge, failing(quota) { $0.stage == .draft && $0.seat.id == TableFix.sol.id })
        let second = try await run(noChallenge, failing(quota) { $0.stage == .edit }, resume: first, choice: .swap(TableFix.seat(.codex, "gpt-6.2-astra", 81)))
        XCTAssertEqual(second.state, .paused)
        XCTAssertEqual(second.substitutions.count, 1)
        let done = try await run(noChallenge, TableFake(), resume: second, choice: .wait)
        XCTAssertEqual(done.state, .complete, done.error ?? "")
        XCTAssertEqual(done.substitutions.count, 1)
        XCTAssertEqual(done.waits.count, 1)
    }

    // MARK: Plan validation of choices

    func testChoiceValidation() async throws {
        let paused = try await run(noChallenge, failing(quota) { $0.stage == .draft && $0.seat.id == TableFix.sol.id })
        XCTAssertThrowsError(try TablePlan(sessionID: session, question: question, setup: noChallenge, choice: .wait), "no run to resume")
        var changed = noChallenge; changed.challengeRounds = 1
        XCTAssertThrowsError(try TablePlan(sessionID: session, question: question, setup: changed, resume: paused, choice: .wait),
                             "a changed setup is never accepted, even with a choice")
        XCTAssertThrowsError(try TablePlan(sessionID: session, question: question, setup: noChallenge, resume: paused,
                                           choice: .swap(TableSeat(provider: .claude, model: "bad model!"))))
        // The drafter that is also the only editor cannot be dropped.
        let lone = loneEditorSetup()
        let pausedLone = try await run(lone, failing(quota) { $0.stage == .draft && $0.seat.id == lone.drafters[0].id })
        XCTAssertEqual(pausedLone.pause?.canDropSeat, false)
        XCTAssertThrowsError(try TablePlan(sessionID: session, question: question, setup: lone, resume: pausedLone, choice: .dropSeat))
        // A completed run cannot be resumed with a choice.
        let complete = try await run(noChallenge, TableFake())
        XCTAssertThrowsError(try TablePlan(sessionID: session, question: question, setup: noChallenge, resume: complete, choice: .wait))
    }

    func testADroppedSeatIsAlsoOutOfEditorAndAuditorEligibility() async throws {
        let fourth = TableFix.seat(.openrouter, "deepseek/deepseek-v4.1-flash", 6)
        let setup = TableSetup(mode: .plan, tier: .deep, drafters: [TableFix.opus, TableFix.sol, TableFix.kimi, fourth],
                               editorPool: [fourth, TableFix.fable, TableFix.astra], auditorPool: [fourth, TableFix.hydrogen], challengeRounds: 0,
                               limits: TableLimits(maxCalls: 40))
        XCTAssertNoThrow(try setup.validate())
        let sub = TableSubstitution(kind: .drop, seat: fourth.id, fromProvider: .openrouter, fromModel: fourth.model, stage: .draft,
                                    replacement: nil, at: Date())
        let effective = TableEngine.effective(setup, [sub])
        XCTAssertEqual(effective.drafters.count, 3)
        XCTAssertFalse(effective.editorPool.contains { $0.id == fourth.id })
        XCTAssertFalse(effective.auditorPool.contains { $0.id == fourth.id })
        XCTAssertEqual(effective.editorPool.map(\.id), [TableFix.fable.id, TableFix.astra.id])
        XCTAssertTrue(TableEngine.canDrop(fourth.id, stage: .draft, from: setup))
        // The only editor cannot be dropped: nobody could edit afterwards.
        var lone = setup; lone.editorPool = [fourth]; lone.allowSameFamily = true
        XCTAssertFalse(TableEngine.canDrop(fourth.id, stage: .draft, from: lone))
        // End to end: after the drop the dropped model is never called as editor or auditor.
        let paused = try await run(setup, failing(quota) { $0.stage == .draft && $0.seat.id == fourth.id })
        XCTAssertEqual(paused.pause?.canDropSeat, true)
        let second = TableFake()
        let done = try await run(setup, second, resume: paused, choice: .dropSeat)
        XCTAssertEqual(done.state, .complete, done.error ?? "")
        let seats = await second.requests.map(\.seat.id)
        XCTAssertFalse(seats.contains(fourth.id))
    }

    /// Two drafters where the first is also the only editor (same seat): dropping it would leave nobody to edit.
    private func loneEditorSetup() -> TableSetup {
        TableSetup(mode: .plan, tier: .fast, drafters: [TableFix.sol, TableFix.deepseek], editorPool: [TableFix.sol], fixedEditor: true,
                   limits: TableLimits(maxCalls: 12))
    }

    func testAnInvalidDropIsRefusedWithAnErrorNotTurnedIntoAWait() async throws {
        let fast = loneEditorSetup()
        var paused = try await run(fast, failing(quota) { $0.stage == .draft && $0.seat.id == TableFix.sol.id })
        XCTAssertEqual(paused.pause?.canDropSeat, false)
        paused.pause?.canDropSeat = true   // a caller that bypasses the plan's own check
        let plan = try TablePlan(sessionID: session, question: question, setup: fast, resume: paused, choice: .dropSeat)
        let second = TableFake()
        let table = TableEngine(client: second, costEstimate: TableFix.priced)
        let result = await table.execute(plan: plan)
        XCTAssertEqual(result.state, .failed)
        XCTAssertTrue(result.error?.contains("cannot continue without") == true, result.error ?? "")
        XCTAssertTrue(result.substitutions.isEmpty)
        XCTAssertTrue(result.waits.isEmpty, "no silent wait was recorded")
        let count = await second.requests.count
        XCTAssertEqual(count, 0)
    }

    func testPrivateTierCannotSwapToACloudModel() async throws {
        let setup = TableFix.privateTier()
        let paused = try await run(setup, failing(TableCallError(code: "localUnavailable", message: "model not loaded")) {
            $0.stage == .draft && $0.seat.id == TableFix.id(21)
        })
        XCTAssertEqual(paused.state, .paused)
        XCTAssertThrowsError(try TablePlan(sessionID: session, question: question, setup: setup, resume: paused,
                                           choice: .swap(TableFix.seat(.claude, "claude-sonnet-5-5", 90))))
        let local = TableFix.local("gemma4:26b", 91)
        XCTAssertNoThrow(try TablePlan(sessionID: session, question: question, setup: setup, resume: paused, choice: .swap(local)))
    }

    // MARK: Short rate limits

    func testShortRateLimitWaitsOnceThenRetriesTheSameCall() async throws {
        let counter = Counter(), sleeps = Sleeps()
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .draft, req.seat.id == TableFix.sol.id, counter.next() == 1 {
                throw TableCallError(code: "rateLimited", message: "slow down", retryAfterSeconds: 30)
            }
            return try base(req)
        }
        let done = try await run(noChallenge, fake, engine: { client, hook in
            TableEngine(client: client, checkpoint: hook, costEstimate: TableFix.priced, sleeper: { await sleeps.add($0) })
        })
        XCTAssertEqual(done.state, .complete, done.error ?? "")
        let slept = await sleeps.seconds
        XCTAssertEqual(slept, [30])
        XCTAssertEqual(done.waits.count, 1)
        XCTAssertEqual(done.waits.first?.seconds, 30)
        XCTAssertEqual(done.waits.first?.reason, "rateLimited")
        XCTAssertEqual(done.calls.count, 9, "the retry counts as a call")
        XCTAssertEqual(done.calls.filter { $0.errorCode == "rateLimited" }.count, 1)
        XCTAssertEqual(done.calls.filter { $0.stage == .draft && $0.seat == TableFix.sol.id }.count, 2)
        XCTAssertTrue(TableRender.markdown(done).contains("(rateLimited)"))
    }

    func testRateLimitedAgainAfterTheWaitPauses() async throws {
        let sleeps = Sleeps()
        let fake = failing(TableCallError(code: "rateLimited", message: "slow", retryAfterSeconds: 30)) {
            $0.stage == .draft && $0.seat.id == TableFix.sol.id
        }
        let paused = try await run(noChallenge, fake, engine: { client, hook in
            TableEngine(client: client, checkpoint: hook, costEstimate: TableFix.priced, sleeper: { await sleeps.add($0) })
        })
        XCTAssertEqual(paused.state, .paused)
        XCTAssertEqual(paused.pause?.code, "rateLimited")
        XCTAssertEqual(paused.waits.count, 1)
        let slept = await sleeps.seconds
        XCTAssertEqual(slept, [30], "waited once only")
    }

    func testSixtySecondsIsStillAWait() async throws {
        let counter = Counter(), sleeps = Sleeps()
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .audit, counter.next() == 1 { throw TableCallError(code: "rateLimited", message: "x", retryAfterSeconds: 60) }
            return try base(req)
        }
        let done = try await run(noChallenge, fake, engine: { client, hook in
            TableEngine(client: client, checkpoint: hook, costEstimate: TableFix.priced, sleeper: { await sleeps.add($0) })
        })
        XCTAssertEqual(done.state, .complete, done.error ?? "")
        let slept = await sleeps.seconds
        XCTAssertEqual(slept, [60])
    }

    // MARK: Cost reservation

    func testReservationBlocksAParallelCallThatWouldOverflowTheCap() async throws {
        var setup = noChallenge; setup.limits.maxCostUSD = 0.10
        let fake = TableFake()
        let result = try await run(setup, fake, engine: { client, hook in
            TableEngine(client: client, checkpoint: hook, costEstimate: { _, _, _ in 0.06 })
        })
        XCTAssertEqual(result.state, .usageLimit)
        XCTAssertTrue(result.error?.contains("Cost cap") == true, result.error ?? "")
        let requests = await fake.requests
        XCTAssertEqual(requests.count, 1, "only one of the three parallel drafts fits under the cap")
        XCTAssertEqual(result.drafts.count, 1)
    }

    func testActualCostReplacesTheReservation() async throws {
        var setup = noChallenge; setup.limits.maxCostUSD = 0.20
        let base = TableFake.standard()
        let fake = TableFake { req in
            var reply = try base(req); reply.costUSD = 0.001; return reply
        }
        // Eight calls at a 0.06 worst case would reserve 0.48 if reservations were never released.
        let done = try await run(setup, fake, engine: { client, hook in
            TableEngine(client: client, checkpoint: hook, costEstimate: { _, _, _ in 0.06 })
        })
        XCTAssertEqual(done.state, .complete, done.error ?? "")
        XCTAssertEqual(done.calls.compactMap(\.costUSD).reduce(0, +), 0.008, accuracy: 1e-9)
    }

    func testFailedCallReleasesItsReservation() async throws {
        var setup = noChallenge; setup.limits.maxCostUSD = 0.10
        let counter = Counter()
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .edit, counter.next() == 1 { throw TableCallError(code: "rateLimited", message: "x", retryAfterSeconds: 1) }
            return try base(req)
        }
        // Only the editor has a worst case (0.06 of a 0.10 cap): a failed attempt that kept its reservation would block the retry.
        let done = try await run(setup, fake, engine: { client, hook in
            TableEngine(client: client, checkpoint: hook, costEstimate: { seat, _, _ in seat.id == TableFix.astra.id ? 0.06 : 0 },
                        sleeper: { _ in })
        })
        XCTAssertEqual(done.state, .complete, done.error ?? "")
    }
}
