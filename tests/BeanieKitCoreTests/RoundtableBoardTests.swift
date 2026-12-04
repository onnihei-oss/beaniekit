import XCTest
@testable import BeanieKitCore

/// bk2 S5: the read-only derivations behind the Workbench Table view, checked against runs the fixture engine produces.
@MainActor
final class RoundtableBoardTests: XCTestCase {
    private func workspace() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Roundtable board \(UUID())")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        return root
    }
    private func finishedRun(tier: TableTier = .balanced, pause: Bool = false) async throws -> (TableController, URL) {
        let root = try workspace()
        let library = RoundtableLibrary(root: root)
        library.editInputs(prompt: "How should we ship the first playable?", mode: "quick", objective: "plan")
        let table = TableController(environment: .fixture(pause: pause, delayNanos: 0))
        table.tierChoice = .tier(tier)
        await table.suggestTable(); await table.convene(library: library); table.approve()
        for _ in 0..<400 {
            if let run = table.run, [.complete, .paused].contains(run.state), !table.isRunning { return (table, root) }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTFail("run did not finish"); return (table, root)
    }

    func testNineStagesInTheEnginesOrder() {
        XCTAssertEqual(RoundtableStageRow.order, [.charter, .draft, .review, .gate, .challenge, .evidence, .edit, .audit, .fix])
        XCTAssertEqual(Set(RoundtableStageRow.order), Set(TableStage.allCases), "no stage is folded or left out")
        let rows = RoundtableStageRow.rows(run: nil, setup: nil, live: false)
        XCTAssertEqual(rows.map(\.title), ["Charter", "Draft", "Review", "Gate", "Challenge", "Evidence", "Edit", "Audit", "Fix"])
        XCTAssertTrue(rows.allSatisfy { $0.status == .pending })
    }

    func testBeforeARunATierWithoutChallengeShowsItSkipped() async throws {
        let (table, root) = try await finishedRun(tier: .fast); defer { try? FileManager.default.removeItem(at: root) }
        let rows = RoundtableStageRow.rows(run: nil, setup: table.setup, live: false)
        if table.setup?.challengeRounds == 0 {
            if case .skipped = rows.first(where: { $0.stage == .challenge })!.status {} else { XCTFail("challenge should read as skipped") }
        }
    }

    func testAFinishedRunIsDoneAndSkipsKeepTheirReasons() async throws {
        let (table, root) = try await finishedRun(); defer { try? FileManager.default.removeItem(at: root) }
        let run = try XCTUnwrap(table.run)
        XCTAssertEqual(run.state, .complete)
        let rows = RoundtableStageRow.rows(run: run, setup: run.setup, live: false)
        XCTAssertEqual(rows.first { $0.stage == .charter }?.status, .done)
        for stage in [TableStage.draft, .review, .gate, .challenge, .edit, .audit] {
            XCTAssertEqual(rows.first { $0.stage == stage }?.status, .done, "\(stage)")
        }
        if case .skipped = rows.first(where: { $0.stage == .evidence })!.status {} else { XCTFail("the engine skips evidence") }
        XCTAssertTrue(RoundtableStageRow.skipNotes(rows).contains("Evidence: There is no evidence check in this version."))
        XCTAssertNil(RoundtableStageRow.current(rows), "nothing is left to do on a finished run")
    }

    func testAStageWithARunningCallIsActiveOnlyWhileLive() async throws {
        let (table, root) = try await finishedRun(); defer { try? FileManager.default.removeItem(at: root) }
        var run = try XCTUnwrap(table.run)
        run.state = .running
        let index = try XCTUnwrap(run.calls.lastIndex { $0.stage == .audit })
        run.calls[index].state = .running
        run.calls.removeAll { $0.stage == .fix }
        run.skipped.removeAll { $0.stage == .fix }
        let live = RoundtableStageRow.rows(run: run, setup: run.setup, live: true)
        XCTAssertEqual(live.first { $0.stage == .audit }?.status, .active)
        XCTAssertEqual(RoundtableStageRow.current(live)?.stage, .audit)
        XCTAssertEqual(live.first { $0.stage == .edit }?.status, .done)
        XCTAssertEqual(live.first { $0.stage == .fix }?.status, .pending)
        let dead = RoundtableStageRow.rows(run: run, setup: run.setup, live: false)
        XCTAssertEqual(dead.first { $0.stage == .audit }?.status, .failed, "an interrupted run never reads as working")
        XCTAssertFalse(dead.contains { $0.status == .active })
    }

    func testChallengeCounterAppearsOnlyWithChallengeRounds() async throws {
        let (table, root) = try await finishedRun(); defer { try? FileManager.default.removeItem(at: root) }
        var run = try XCTUnwrap(table.run)
        XCTAssertFalse(run.challenge.isEmpty, "the fixture drafters disagree, so the gate opens")
        XCTAssertEqual(RoundtableScreenText.challengeCounter(run: run), "challenge round 1 of \(run.setup.challengeRounds)")
        run.challenge = []
        XCTAssertNil(RoundtableScreenText.challengeCounter(run: run))
        XCTAssertNil(RoundtableScreenText.challengeCounter(run: nil))
    }

    func testHeadlineNamesTheWorkingStageOrTheOutcome() async throws {
        let (table, root) = try await finishedRun(); defer { try? FileManager.default.removeItem(at: root) }
        let run = try XCTUnwrap(table.run)
        let rows = RoundtableStageRow.rows(run: run, setup: run.setup, live: false)
        XCTAssertEqual(RoundtableScreenText.headline(run: nil, live: false, rows: rows), "NO RUN YET")
        XCTAssertEqual(RoundtableScreenText.headline(run: run, live: false, rows: rows), "FINISHED")
        var working = run; working.state = .running
        let liveRows = RoundtableStageRow.rows(run: working, setup: working.setup, live: true)
        XCTAssertFalse(RoundtableScreenText.headline(run: working, live: true, rows: liveRows).isEmpty)
        XCTAssertEqual(RoundtableScreenText.headline(run: working, live: false, rows: rows), "INTERRUPTED")
    }

    func testSeatReadoutUsesRealCallsOnly() async throws {
        let (table, root) = try await finishedRun(); defer { try? FileManager.default.removeItem(at: root) }
        let run = try XCTUnwrap(table.run)
        let drafter = try XCTUnwrap(run.setup.drafters.first)
        XCTAssertEqual(RoundtableSeatReadout.state(seat: drafter.id, run: run, working: false, failed: false), .done)
        XCTAssertEqual(RoundtableSeatReadout.state(seat: drafter.id, run: run, working: true, failed: false), .working)
        XCTAssertEqual(RoundtableSeatReadout.state(seat: drafter.id, run: run, working: false, failed: true), .failed)
        XCTAssertEqual(RoundtableSeatReadout.state(seat: nil, run: run, working: false, failed: false), .empty)
        XCTAssertEqual(RoundtableSeatReadout.state(seat: drafter.id, run: nil, working: false, failed: false), .ready)
        XCTAssertEqual(RoundtableSeatReadout.state(seat: UUID(), run: run, working: false, failed: false), .ready, "a seat with no calls after a finished run")
        var early = run; early.state = .running
        XCTAssertEqual(RoundtableSeatReadout.state(seat: UUID(), run: early, working: false, failed: false), .waiting)
        // Cost is the sum of reported call costs: nil for a seat whose calls report none.
        for seat in run.setup.drafters {
            let reported = run.calls.filter { $0.seat == seat.id }.compactMap(\.costUSD)
            let cost = RoundtableSeatReadout.costUSD(seat: seat.id, run: run)
            if reported.isEmpty { XCTAssertNil(cost) } else { XCTAssertEqual(cost ?? -1, reported.reduce(0, +), accuracy: 1e-9) }
            XCTAssertEqual(RoundtableSeatReadout.callCount(seat: seat.id, run: run), run.calls.filter { $0.seat == seat.id }.count)
        }
        XCTAssertNil(RoundtableSeatReadout.costUSD(seat: nil, run: run))
        XCTAssertEqual(RoundtableSeatReadout.words(.waiting), "waiting its turn")
    }

    func testClaimsExistOnlyAfterTheEditAndUseTheFourRealMarks() async throws {
        let (table, root) = try await finishedRun(); defer { try? FileManager.default.removeItem(at: root) }
        var run = try XCTUnwrap(table.run)
        let summary = try XCTUnwrap(RoundtableClaimSummary.make(run: run))
        XCTAssertEqual(summary.rows.map(\.mark), [.verifiedSource, .reasoned, .agreedUnverified, .notVerified])
        XCTAssertEqual(summary.rows.map(\.name), ["Verified source", "Reasoned", "Agreed, not verified", "Not verified"])
        XCTAssertEqual(summary.rows.reduce(0) { $0 + $1.count }, summary.total)
        XCTAssertEqual(summary.total, run.edit?.claims.count)
        XCTAssertEqual(summary.marginNotes, run.edit?.marginNotes.count, "dissent stays a margin note, not a fifth mark")
        run.edit = nil
        XCTAssertNil(RoundtableClaimSummary.make(run: run), "no claims panel before the edit stage")
        XCTAssertNil(RoundtableClaimSummary.make(run: nil))
    }

    func testBudgetLinesAreTheCapsNotASpentFigure() {
        let lines = RoundtableBudget.capLines(limits: TableLimits(maxCalls: 12, perCallSeconds: 180, totalSeconds: 1800, tokenStop: 400_000, maxCostUSD: 0.5),
                                              euro: { String(format: "%.2f eur", $0) })
        XCTAssertEqual(lines.map(\.label), ["Calls", "Per call", "In total", "Tokens", "OpenRouter cap"])
        XCTAssertEqual(lines.first?.value, "up to 12")
        XCTAssertEqual(lines.first { $0.label == "Tokens" }?.value, "stop at 400\u{00A0}000")
        XCTAssertEqual(lines.first { $0.label == "In total" }?.value, "30 min")
        XCTAssertEqual(lines.last?.value, "0.50 eur")
        XCTAssertFalse(lines.contains { $0.label.lowercased().contains("spent") })
        XCTAssertEqual(RoundtableBudget.capLines(limits: TableLimits(), euro: { _ in "x" }).last?.value, "no dollar cost")
    }

    // MARK: Fix round 1

    func testEditorAndAuditorResolveFromTheStoredRunAfterItEnds() async throws {
        let (table, root) = try await finishedRun(); defer { try? FileManager.default.removeItem(at: root) }
        var run = try XCTUnwrap(table.run)
        XCTAssertFalse(table.isRunning)
        let pool = TableSeat(provider: .claude, model: "claude-pool-first")
        run.setup.editorPool = [pool] + run.setup.editorPool
        let editor = try XCTUnwrap(run.setup.editorPool.last)
        run.editor = editor.id
        XCTAssertEqual(RoundtableSeatResolver.storedSeat(role: .editor, run: run)?.id, editor.id, "the run's editor, not the first pool entry")
        XCTAssertNotEqual(RoundtableSeatResolver.storedSeat(role: .editor, run: run)?.id, pool.id)
        XCTAssertNil(RoundtableSeatResolver.storedSeat(role: .drafter(0), run: run))
        XCTAssertNil(RoundtableSeatResolver.storedSeat(role: .editor, run: nil))
        run.editor = nil
        XCTAssertNil(RoundtableSeatResolver.storedSeat(role: .editor, run: run), "no stored editor: the Table view keeps the pool rule")
        if let auditor = run.setup.auditorPool.first {
            run.auditor = auditor.id
            XCTAssertEqual(RoundtableSeatResolver.storedSeat(role: .auditor, run: run)?.id, auditor.id)
        }
    }

    func testSeatsAfterAnEndedRunAreNotReachedNotWaiting() async throws {
        let (table, root) = try await finishedRun(); defer { try? FileManager.default.removeItem(at: root) }
        var run = try XCTUnwrap(table.run)
        run.calls = []
        for state in [TableRunState.cancelled, .failed, .usageLimit, .usageUnknown, .interrupted] {
            run.state = state
            XCTAssertEqual(RoundtableSeatReadout.state(seat: UUID(), run: run, working: false, failed: false, live: false), .notReached, "\(state)")
        }
        run.state = .running
        XCTAssertEqual(RoundtableSeatReadout.state(seat: UUID(), run: run, working: false, failed: false, live: false), .notReached, "stored as running, nobody drives it")
        XCTAssertEqual(RoundtableSeatReadout.state(seat: UUID(), run: run, working: false, failed: false, live: true), .waiting)
        run.state = .paused
        XCTAssertEqual(RoundtableSeatReadout.state(seat: UUID(), run: run, working: false, failed: false, live: false), .notYet)
        XCTAssertEqual(RoundtableSeatReadout.words(.notYet), "not reached yet")
        XCTAssertEqual(RoundtableSeatReadout.words(.notReached), "not reached")
        // A call cut off by the owner's Cancel is saved as failed; the seat says who stopped it.
        run.state = .cancelled
        XCTAssertEqual(RoundtableSeatReadout.state(seat: UUID(), run: run, working: false, failed: true, live: false), .stopped)
        XCTAssertEqual(RoundtableSeatReadout.words(.stopped), "stopped by you")
        run.state = .failed
        XCTAssertEqual(RoundtableSeatReadout.state(seat: UUID(), run: run, working: false, failed: true, live: false), .failed)
    }

    func testTerminalRunLineSaysWhoStoppedItWhatIsKeptAndWhatToDo() async throws {
        let (table, root) = try await finishedRun(); defer { try? FileManager.default.removeItem(at: root) }
        var run = try XCTUnwrap(table.run)
        run.state = .cancelled; run.error = "Cancelled. An in-flight call may still consume usage."
        run.edit = nil; run.audit = nil
        run.calls.removeAll { [.edit, .audit, .fix].contains($0.stage) }
        let rows = RoundtableStageRow.rows(run: run, setup: run.setup, live: false)
        let line = try XCTUnwrap(RoundtableRunSummary.terminalLine(run: run, rows: rows, resumable: false))
        XCTAssertTrue(line.hasPrefix("You cancelled this run."), line)
        XCTAssertTrue(line.contains("Kept: Charter"), line)
        XCTAssertTrue(line.hasSuffix("Convene to start a new run."), line)
        XCTAssertFalse(line.contains("Resume"))
        run.state = .usageLimit; run.error = "Call limit of 12 reached; stopped before the next call."
        let capped = try XCTUnwrap(RoundtableRunSummary.terminalLine(run: run, rows: rows, resumable: true))
        XCTAssertTrue(capped.contains("A cap stopped this run: Call limit of 12 reached"), capped)
        XCTAssertTrue(capped.contains("Resume run carries on"), capped)
        run.state = .complete
        XCTAssertNil(RoundtableRunSummary.terminalLine(run: run, rows: rows, resumable: false))
        run.state = .paused
        XCTAssertNil(RoundtableRunSummary.terminalLine(run: run, rows: rows, resumable: false))
    }

    func testFinishedRunHasANextStepLine() async throws {
        let (table, root) = try await finishedRun(); defer { try? FileManager.default.removeItem(at: root) }
        var run = try XCTUnwrap(table.run)
        XCTAssertEqual(RoundtableRunSummary.finishedLine(run: run), "Next: read the answer, copy or export it, or Convene to start a new run.")
        run.edit = nil
        XCTAssertNil(RoundtableRunSummary.finishedLine(run: run))
    }

    func testCancelledCallsAreNotWordedAsAnUnplannedCall() async throws {
        let (table, root) = try await finishedRun(); defer { try? FileManager.default.removeItem(at: root) }
        var run = try XCTUnwrap(table.run)
        var call = try XCTUnwrap(run.calls.first)
        call.state = .failed; call.error = "The operation couldn\u{2019}t be completed."; call.errorCode = nil
        run.calls = [call]; run.state = .cancelled
        let receipt = TableReceipt(run: run)
        XCTAssertTrue(receipt.failures.first?.sentence.contains("did not plan") == true, "the generic wording is what we avoid")
        let lines = RoundtableRunSummary.failureLines(run: run, receipt: receipt)
        XCTAssertEqual(lines, ["A call was stopped when you cancelled the run. Its usage is unknown. Nothing to do."])
        run.state = .failed
        XCTAssertTrue(RoundtableRunSummary.failureLines(run: run, receipt: TableReceipt(run: run)).first?.contains("did not plan") == true, "other runs keep the engine's words")
    }

    func testReceiptHeadingIsStoppedByYouOnlyWhenCancelCutOffEveryFailedCall() async throws {
        let (table, root) = try await finishedRun(); defer { try? FileManager.default.removeItem(at: root) }
        var run = try XCTUnwrap(table.run)
        var cut = try XCTUnwrap(run.calls.first)
        cut.state = .failed; cut.error = "The operation couldn\u{2019}t be completed."; cut.errorCode = nil
        run.calls = [cut]; run.state = .cancelled
        XCTAssertTrue(RoundtableRunSummary.failuresAllStoppedByOwner(run: run, receipt: TableReceipt(run: run)))
        XCTAssertEqual(RoundtableRunSummary.failureHeading(run: run, receipt: TableReceipt(run: run)), "Stopped by you")
        run.state = .failed
        XCTAssertFalse(RoundtableRunSummary.failuresAllStoppedByOwner(run: run, receipt: TableReceipt(run: run)))
        XCTAssertEqual(RoundtableRunSummary.failureHeading(run: run, receipt: TableReceipt(run: run)), "Failed calls", "a real failure stays red")
        run.state = .cancelled
        var real = cut; real.index = cut.index + 1; real.errorCode = "timedOut"
        run.calls = [cut, real]
        let mixed = TableReceipt(run: run)
        XCTAssertEqual(mixed.failures.count, 2)
        XCTAssertFalse(RoundtableRunSummary.failuresAllStoppedByOwner(run: run, receipt: mixed), "one real failure keeps Failed calls")
        XCTAssertEqual(RoundtableRunSummary.failureHeading(run: run, receipt: mixed), "Failed calls")
        run.calls = []
        XCTAssertFalse(RoundtableRunSummary.failuresAllStoppedByOwner(run: run, receipt: TableReceipt(run: run)), "no failures, no heading")
    }

    func testNumbersGroupAndDurationsDoNotTruncate() {
        XCTAssertEqual(RoundtableNumber.grouped(100_000), "100\u{00A0}000")
        XCTAssertEqual(RoundtableNumber.grouped(3600), "3\u{00A0}600")
        XCTAssertEqual(RoundtableNumber.grouped(950), "950")
        XCTAssertEqual(RoundtableNumber.duration(seconds: 45), "45 s")
        XCTAssertEqual(RoundtableNumber.duration(seconds: 1800), "30 min")
        XCTAssertEqual(RoundtableNumber.duration(seconds: 90), "1 min 30 s")
        XCTAssertEqual(RoundtableNumber.tokens(3600, usageUnknown: true), "at least 3\u{00A0}600; some calls did not report usage")
        XCTAssertEqual(RoundtableNumber.tokens(3600, usageUnknown: false), "3\u{00A0}600")
        let summary = RoundtableBudget.capSummary(limits: TableLimits(maxCalls: 12, perCallSeconds: 180, totalSeconds: 1800, tokenStop: 100_000, maxCostUSD: nil), euro: { _ in "x" })
        XCTAssertEqual(summary, "up to 12 calls, 30 min in total, stop at 100\u{00A0}000 tokens")
    }

    func testHistoryRowsCarryStoredDistinguishingFacts() async throws {
        let (table, root) = try await finishedRun(); defer { try? FileManager.default.removeItem(at: root) }
        var run = try XCTUnwrap(table.run)
        run.question = "How should we  ship the first playable build to the testers next week?"
        let snippet = RoundtableRunSummary.questionSnippet(run: run, limit: 32)
        XCTAssertEqual(snippet, "How should we ship the first…")
        XCTAssertEqual(RoundtableRunSummary.challengeNote(run: run), run.challenge.isEmpty ? nil : "\(run.challenge.count) challenge round" + (run.challenge.count == 1 ? "" : "s"))
        run.challenge = []
        XCTAssertNil(RoundtableRunSummary.challengeNote(run: run))
        run.question = "Short one"
        XCTAssertEqual(RoundtableRunSummary.questionSnippet(run: run), "Short one")
    }

    func testShortStageLabelsAreDistinctAndCoverEveryStage() {
        let shorts = RoundtableStageRow.order.map(RoundtableStageRow.shortTitle)
        XCTAssertEqual(Set(shorts).count, 9)
        XCTAssertTrue(shorts.allSatisfy { $0.count <= 4 })
    }
}
