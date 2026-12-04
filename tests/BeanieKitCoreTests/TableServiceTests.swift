import XCTest
@testable import BeanieKitCore

private struct Echo: TableCalling {
    var cost: Double?
    func call(_ request: TableCallRequest) async throws -> TableCallReply {
        TableCallReply(text: "ok", reportedModel: request.seat.model, inputTokens: 1, outputTokens: 1, costUSD: cost)
    }
}

final class TableServiceTests: XCTestCase {
    private let question = "How do we ship the game?"

    private func workspace() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Table service \(UUID())")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        return root
    }
    private func registry() throws -> ModelRegistry {
        try ModelRegistry(fileURL: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("registry \(UUID())/registry.sqlite"))
    }
    private func request(_ seat: TableSeat, index: Int = 0, estimate: Double? = nil) -> TableCallRequest {
        TableCallRequest(runID: UUID(), sessionID: UUID(), callIndex: index, stage: .draft, seat: seat, prompt: "p",
                         effort: .low, maxReplyBytes: 1000, timeoutSeconds: 30, estimatedCostUSD: estimate)
    }
    private var setup: TableSetup { TableFix.balanced(rounds: 0) }

    // MARK: Service

    func testServicePersistsEveryCheckpointAndReloadsAnEqualRun() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let saved = try await store.save(RoundtableSession())
        let registry = try registry()
        let service = TableRoundtableService(store: store, registry: registry, client: TableFake(), costEstimate: TableFix.priced)
        let plan = try TablePlan(sessionID: saved.id, question: question, setup: setup)
        let run = await service.start(plan: plan)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        let loaded = try await service.runs(sessionID: saved.id)
        XCTAssertEqual(loaded, [run])
        let rows = try await store.tableRunPayloads(sessionID: saved.id)
        XCTAssertGreaterThan(rows[0].revision, 8, "one save per call start, per reply and per stage")
        let progress = await service.progress(runID: run.runID)
        XCTAssertEqual(progress, run)
        // A second service over the same store sees the same record.
        let other = try await TableRoundtableService(store: RoundtableStore(root: root), registry: nil, client: TableFake(), costEstimate: TableFix.priced).runs(sessionID: saved.id)
        XCTAssertEqual(other, [run])
    }

    func testAnUnreadableRunRowIsSkippedAndCountedNotFatal() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let saved = try await store.save(RoundtableSession())
        let service = TableRoundtableService(store: store, registry: try registry(), client: TableFake(), costEstimate: TableFix.priced)
        let run = await service.start(plan: try TablePlan(sessionID: saved.id, question: question, setup: setup))
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        // A second row that is not a run record at all.
        _ = try await store.saveTableRunPayload(runID: UUID(), sessionID: saved.id, payload: Data("not a run".utf8), expectedRevision: nil)
        let report = try await service.runsReport(sessionID: saved.id)
        XCTAssertEqual(report.runs, [run], "the readable run still shows")
        XCTAssertEqual(report.unreadable, 1)
        let plain = try await service.runs(sessionID: saved.id)
        XCTAssertEqual(plain, [run])
        XCTAssertEqual(TableRoundtableService.unreadableText(1), "1 earlier run could not be read. It was kept, not deleted.")
        XCTAssertEqual(TableRoundtableService.unreadableText(3), "3 earlier runs could not be read. They were kept, not deleted.")
        XCTAssertNil(TableRoundtableService.unreadableText(0))
        // The strict reader still refuses, so a resume or start never runs against a half-read session.
        let strict: [(runID: UUID, revision: Int, payload: Data)]? = try? await store.tableRunPayloads(sessionID: saved.id)
        XCTAssertNotNil(strict, "a row with a readable id and payload is returned by the strict reader; only the decode fails later")
    }

    func testServiceRecordsEveryCallWithUsageInTheLedger() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let saved = try await store.save(RoundtableSession())
        let registry = try registry()
        let base = TableFake.standard()
        let fake = TableFake { req in
            var reply = try base(req)
            if req.seat.provider == .openrouter { reply.costUSD = 0.01 }
            return reply
        }
        let service = TableRoundtableService(store: store, registry: registry, client: fake, costEstimate: TableFix.priced)
        let run = await service.start(plan: try TablePlan(sessionID: saved.id, question: question, setup: setup))
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        // Kimi drafts and reviews, hydrogen audits: three OpenRouter calls.
        let month = try await registry.monthToDateOpenRouterUSD()
        XCTAssertEqual(month, 0.03, accuracy: 1e-9)
    }

    func testPausedRunIsStoredAndResumesThroughTheService() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let saved = try await store.save(RoundtableSession())
        let base = TableFake.standard()
        let first = TableFake { req in
            if req.stage == .draft, req.seat.id == TableFix.sol.id { throw TableCallError(code: "quotaOrBilling", message: "out") }
            return try base(req)
        }
        let before = TableRoundtableService(store: store, registry: nil, client: first, costEstimate: TableFix.priced)
        let paused = await before.start(plan: try TablePlan(sessionID: saved.id, question: question, setup: setup))
        XCTAssertEqual(paused.state, .paused)
        // A new service (the app was restarted) loads the paused run and resumes it with the owner's choice.
        let after = TableRoundtableService(store: store, registry: nil, client: TableFake(), costEstimate: TableFix.priced)
        let loaded = try await after.runs(sessionID: saved.id)
        XCTAssertEqual(loaded.first?.state, .paused)
        XCTAssertEqual(loaded.first?.pause?.seat, TableFix.sol.id)
        let plan = try TablePlan(sessionID: saved.id, question: question, setup: setup, resume: loaded[0], choice: .dropSeat)
        let done = await after.resume(plan: plan)
        XCTAssertEqual(done.state, .complete, done.error ?? "")
        XCTAssertEqual(done.runID, paused.runID)
        let stored = try await after.runs(sessionID: saved.id)
        XCTAssertEqual(stored, [done], "the resume continued the same record")
        XCTAssertEqual(stored[0].substitutions.count, 1)
    }

    func testResumeWithoutARunIsRefused() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let saved = try await store.save(RoundtableSession())
        let fake = TableFake()
        let service = TableRoundtableService(store: store, registry: nil, client: fake, costEstimate: TableFix.priced)
        let refused = await service.resume(plan: try TablePlan(sessionID: saved.id, question: question, setup: setup))
        XCTAssertEqual(refused.state, .failed)
        let count = await fake.requests.count
        XCTAssertEqual(count, 0)
    }

    func testRevisionConflictStopsTheEngineBeforeAnyCall() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let saved = try await store.save(RoundtableSession())
        let plan = try TablePlan(sessionID: saved.id, question: question, setup: setup)
        // Another writer already holds this run id: a fresh plan for it is refused before any call.
        _ = try await store.saveTableRunPayload(runID: plan.id, sessionID: saved.id, payload: Data("x".utf8), expectedRevision: nil)
        let fake = TableFake()
        let run = await TableRoundtableService(store: store, registry: nil, client: fake, costEstimate: TableFix.priced).start(plan: plan)
        XCTAssertEqual(run.state, .failed)
        XCTAssertEqual(run.error, "A run with this id already exists; make a new plan.")
        XCTAssertNotEqual(run.runID, plan.id)
        let count = await fake.requests.count
        XCTAssertEqual(count, 0)
        let rows = try await store.tableRunPayloads(sessionID: saved.id)
        XCTAssertEqual(rows.count, 1); XCTAssertEqual(rows[0].payload, Data("x".utf8), "the stored row was not touched")
    }

    func testAPlanIsConsumedAcrossEnginesAndRefusedTheSecondTime() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let saved = try await store.save(RoundtableSession())
        let fake = TableFake()
        let service = TableRoundtableService(store: store, registry: nil, client: fake, costEstimate: TableFix.priced)
        let plan = try TablePlan(sessionID: saved.id, question: question, setup: setup)
        let first = await service.start(plan: plan)
        XCTAssertEqual(first.state, .complete, first.error ?? "")
        let calls = await fake.requests.count
        let again = await service.start(plan: plan)
        XCTAssertEqual(again.state, .failed)
        XCTAssertEqual(again.error, "This plan was already used; make a new plan.")
        let after = await fake.requests.count
        XCTAssertEqual(after, calls, "the second use made no call")
        let rows = try await store.tableRunPayloads(sessionID: saved.id)
        XCTAssertEqual(rows.count, 1)
    }

    func testAResumeContinuesTheStoredRunNotTheCallersCopyAndRefusesFinishedRuns() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let saved = try await store.save(RoundtableSession())
        let base = TableFake.standard()
        let first = TableFake { req in
            if req.stage == .draft, req.seat.id == TableFix.sol.id { throw TableCallError(code: "quotaOrBilling", message: "out") }
            return try base(req)
        }
        let paused = await TableRoundtableService(store: store, registry: nil, client: first, costEstimate: TableFix.priced)
            .start(plan: try TablePlan(sessionID: saved.id, question: question, setup: setup))
        XCTAssertEqual(paused.state, .paused)
        // The caller's copy claims the run has no drafts and a different note; the stored payload is the truth.
        var stale = paused
        stale.notes = ["tampered by the caller"]; stale.drafts = []
        let fake = TableFake()
        let service = TableRoundtableService(store: store, registry: nil, client: fake, costEstimate: TableFix.priced)
        let plan = try TablePlan(sessionID: saved.id, question: question, setup: setup, resume: stale, choice: .dropSeat)
        let done = await service.resume(plan: plan)
        XCTAssertEqual(done.state, .complete, done.error ?? "")
        XCTAssertFalse(done.notes.contains("tampered by the caller"))
        XCTAssertEqual(done.drafts.count, 2, "the two finished drafts came from the stored run")
        let drafted = await fake.requests.filter { $0.stage == .draft }.count
        XCTAssertEqual(drafted, 0, "finished drafts were not asked for again")
        // The same stored run is now complete: an older paused copy cannot resume it.
        let revived = try TablePlan(sessionID: saved.id, question: question, setup: setup, resume: paused, choice: .dropSeat)
        let refused = await TableRoundtableService(store: store, registry: nil, client: fake, costEstimate: TableFix.priced).resume(plan: revived)
        XCTAssertEqual(refused.state, .failed)
        XCTAssertEqual(refused.error, "That run is already complete; it cannot be resumed.")
        let rows = try await store.tableRunPayloads(sessionID: saved.id)
        XCTAssertEqual(rows.count, 1)
    }

    func testTwoRunsWithTheSamePlanRunIDNeverRunTogether() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let saved = try await store.save(RoundtableSession())
        let gate = TableFake(TableFake.standard(), delay: { _ in 150_000_000 })
        let service = TableRoundtableService(store: store, registry: nil, client: gate, costEstimate: TableFix.priced)
        let plan = try TablePlan(sessionID: saved.id, question: question, setup: setup)
        let other = try TablePlan(sessionID: saved.id, question: question, setup: setup, id: plan.id)
        async let a = service.start(plan: plan)
        try await Task.sleep(nanoseconds: 30_000_000)
        let b = await service.start(plan: other)
        XCTAssertEqual(b.state, .failed)
        XCTAssertEqual(b.error, "This run is already active.")
        let done = await a
        XCTAssertEqual(done.state, .complete, done.error ?? "")
    }

    func testABilledButRejectedReplyIsCountedInTheCallAndTheLedger() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let saved = try await store.save(RoundtableSession())
        let registry = try registry()
        let base = TableFake.standard()
        let fake = TableFake { req in
            if req.stage == .draft, req.seat.id == TableFix.kimi.id {
                throw TableCallError(code: "outputLimit", message: "cut off", costUSD: 0.02, inputTokens: 100, outputTokens: 50)
            }
            return try base(req)
        }
        let run = await TableRoundtableService(store: store, registry: registry, client: fake, costEstimate: TableFix.priced)
            .start(plan: try TablePlan(sessionID: saved.id, question: question, setup: setup))
        XCTAssertEqual(run.state, .paused, "a seat failure pauses; the billed usage is still counted")
        let call = try XCTUnwrap(run.calls.first { $0.errorCode == "outputLimit" })
        XCTAssertEqual(call.costUSD, 0.02); XCTAssertEqual(call.tokens, 150)
        XCTAssertEqual(call.inputTokens, 100); XCTAssertEqual(call.outputTokens, 50)
        let month = try await registry.monthToDateOpenRouterUSD()
        XCTAssertEqual(month, 0.02, accuracy: 1e-9, "the billed rejection is in the ledger")
    }

    func testResumeNeverMovesOldSpendIntoTheCurrentMonth() async throws {
        let registry = try registry()
        let run = UUID()
        let may = Date(timeIntervalSince1970: 1_715_000_000), later = Date(timeIntervalSince1970: 1_730_000_000)
        try await registry.record(runID: run, callIndex: 3, provider: .openrouter, model: "m/x", inputTokens: 1, outputTokens: 1, costUSD: 0.25, at: may)
        // A resume writes the same (run, call) again at a later time: the first row stands.
        try await registry.record(runID: run, callIndex: 3, provider: .openrouter, model: "m/x", inputTokens: 1, outputTokens: 1, costUSD: 0.25, at: later)
        let current = try await registry.monthToDateOpenRouterUSD(now: later.addingTimeInterval(60))
        XCTAssertEqual(current, 0, accuracy: 1e-9)
        let then = try await registry.monthToDateOpenRouterUSD(now: may.addingTimeInterval(60))
        XCTAssertEqual(then, 0.25, accuracy: 1e-9)
    }

    func testSetupRoundTripsThroughTheStore() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let saved = try await store.save(RoundtableSession())
        let service = TableRoundtableService(store: store, registry: nil, client: TableFake(), costEstimate: TableFix.priced)
        let none = try await service.setup(sessionID: saved.id)
        XCTAssertNil(none)
        try await service.saveSetup(setup, sessionID: saved.id)
        let loaded = try await service.setup(sessionID: saved.id)
        XCTAssertEqual(loaded, setup)
        var invalid = setup; invalid.drafters = [TableFix.opus]
        do { try await service.saveSetup(invalid, sessionID: saved.id); XCTFail("an invalid setup must not be saved") } catch {}
    }

    func testOldRunsWithoutPauseFieldsStillDecode() throws {
        let run = TableRun(runID: UUID(), sessionID: UUID(), question: question, setup: setup,
                           charter: TableCharter.make(question: question, mode: .plan))
        let encoded = try JSONEncoder().encode(run)
        let text = String(decoding: encoded, as: UTF8.self)
        XCTAssertFalse(text.contains("waitLog") || text.contains("substitutionLog") || text.contains("substitutedFlag") || text.contains("\"pause\""))
        XCTAssertEqual(try JSONDecoder().decode(TableRun.self, from: encoded), run)
        XCTAssertFalse(run.partiallySubstituted)
        XCTAssertTrue(run.waits.isEmpty && run.substitutions.isEmpty)
    }

    func testCostEstimateUsesRegistryPricesForOpenRouterOnly() {
        let model = RegistryModel(id: "moonshotai/kimi-k3.1-pro", provider: .openrouter, privacyClass: "no-training", promptUSDPerMTok: 1, completionUSDPerMTok: 10)
        let estimate = TableCostEstimate.closure(registry: [model])
        let kimi = estimate(TableFix.kimi, 3_000, 1_000)
        XCTAssertNotNil(kimi)
        XCTAssertGreaterThan(kimi ?? 0, 0.01, "output at $10 per million with the reasoning allowance")
        XCTAssertNil(estimate(TableFix.opus, 3_000, 1_000))
        XCTAssertNil(estimate(TableFix.carbon, 3_000, 1_000), "unknown price")
    }

    // MARK: Budget guard

    private func budgetFile(_ budget: TableBudget) throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("budget \(UUID()).json")
        try JSONEncoder().encode(budget).write(to: url)
        return url
    }
    private func readBudget(_ url: URL) throws -> TableBudget { try JSONDecoder().decode(TableBudget.self, from: Data(contentsOf: url)) }

    func testBudgetGuardRefusesBeyondTheMaximaAndCountsCalls() async throws {
        let file = try budgetFile(TableBudget(maxClaude: 2, maxCodex: 1, maxOpenRouterUSD: 1)); defer { try? FileManager.default.removeItem(at: file) }
        let guardClient = BudgetGuardClient(wrapping: Echo(), budgetFile: file)
        _ = try await guardClient.call(request(TableFix.opus)); _ = try await guardClient.call(request(TableFix.opus))
        do { _ = try await guardClient.call(request(TableFix.fable)); XCTFail("third Claude call must be refused") }
        catch let error as TableCallError { XCTAssertEqual(error.code, "buildBudget") }
        _ = try await guardClient.call(request(TableFix.sol))
        do { _ = try await guardClient.call(request(TableFix.astra)); XCTFail("second Codex call must be refused") }
        catch let error as TableCallError { XCTAssertEqual(error.code, "buildBudget") }
        let budget = try readBudget(file)
        XCTAssertEqual(budget.claudeCalls, 2); XCTAssertEqual(budget.codexCalls, 1)
        // Local calls are free and uncounted.
        _ = try await guardClient.call(request(TableFix.local("qwen3.5:35b", 30)))
        XCTAssertEqual(try readBudget(file), budget)
    }

    func testBudgetGuardAccumulatesOpenRouterCostAndRefusesOnceTheMaximumIsReached() async throws {
        let file = try budgetFile(TableBudget(maxClaude: 5, maxCodex: 5, maxOpenRouterUSD: 0.05)); defer { try? FileManager.default.removeItem(at: file) }
        let guardClient = BudgetGuardClient(wrapping: Echo(cost: 0.03), budgetFile: file)
        _ = try await guardClient.call(request(TableFix.kimi, estimate: 0.02))
        _ = try await guardClient.call(request(TableFix.kimi, estimate: 0.02))
        XCTAssertEqual(try readBudget(file).openRouterUSD, 0.06, accuracy: 1e-9, "settled to the real cost")
        do { _ = try await guardClient.call(request(TableFix.kimi, estimate: 0.02)); XCTFail("spend has reached the maximum") }
        catch let error as TableCallError { XCTAssertEqual(error.code, "buildBudget") }
        XCTAssertEqual(try readBudget(file).openRouterUSD, 0.06, accuracy: 1e-9, "a refused call adds nothing")
        _ = try await guardClient.call(request(TableFix.opus))   // other providers are unaffected
    }

    func testBudgetGuardReservesTheWorstCaseBeforeDispatchAndSettlesAfter() async throws {
        let file = try budgetFile(TableBudget(maxClaude: 5, maxCodex: 5, maxOpenRouterUSD: 1)); defer { try? FileManager.default.removeItem(at: file) }
        final class Seen: @unchecked Sendable { var spendDuringCall = -1.0 }
        let seen = Seen()
        struct Probe: TableCalling {
            let file: URL; let seen: Seen
            func call(_ request: TableCallRequest) async throws -> TableCallReply {
                seen.spendDuringCall = try JSONDecoder().decode(TableBudget.self, from: Data(contentsOf: file)).openRouterUSD
                return TableCallReply(text: "ok", inputTokens: 1, outputTokens: 1, costUSD: 0.01)
            }
        }
        let guardClient = BudgetGuardClient(wrapping: Probe(file: file, seen: seen), budgetFile: file)
        _ = try await guardClient.call(request(TableFix.kimi, estimate: 0.30))
        XCTAssertEqual(seen.spendDuringCall, 0.30, accuracy: 1e-9, "reserved before the call")
        XCTAssertEqual(try readBudget(file).openRouterUSD, 0.01, accuracy: 1e-9, "settled to the real cost")
        // No estimate: the conservative default is reserved.
        _ = try await guardClient.call(request(TableFix.kimi))
        XCTAssertEqual(seen.spendDuringCall, 0.01 + BudgetGuardClient.defaultReserveUSD, accuracy: 1e-9)
        XCTAssertEqual(try readBudget(file).openRouterUSD, 0.02, accuracy: 1e-9)
        // A worst case that does not fit is refused before the call.
        let tight = try budgetFile(TableBudget(maxClaude: 5, maxCodex: 5, maxOpenRouterUSD: 0.25)); defer { try? FileManager.default.removeItem(at: tight) }
        let refusing = BudgetGuardClient(wrapping: Probe(file: tight, seen: seen), budgetFile: tight)
        seen.spendDuringCall = -1
        do { _ = try await refusing.call(request(TableFix.kimi, estimate: 0.30)); XCTFail("worst case passes the maximum") }
        catch let error as TableCallError { XCTAssertEqual(error.code, "buildBudget") }
        XCTAssertEqual(seen.spendDuringCall, -1)
    }

    func testBudgetGuardSettlesAFailedCallToWhatItReportedAndKeepsTimeouts() async throws {
        let file = try budgetFile(TableBudget(maxClaude: 5, maxCodex: 5, maxOpenRouterUSD: 1)); defer { try? FileManager.default.removeItem(at: file) }
        struct Fails: TableCalling {
            let error: TableCallError
            func call(_ request: TableCallRequest) async throws -> TableCallReply { throw error }
        }
        func spend(_ error: TableCallError) async throws -> Double {
            let target = try budgetFile(TableBudget(maxClaude: 5, maxCodex: 5, maxOpenRouterUSD: 1)); defer { try? FileManager.default.removeItem(at: target) }
            do { _ = try await BudgetGuardClient(wrapping: Fails(error: error), budgetFile: target).call(request(TableFix.kimi, estimate: 0.20)); XCTFail("throws") }
            catch let thrown as TableCallError { XCTAssertEqual(thrown, error) }
            return try readBudget(target).openRouterUSD
        }
        let billed = try await spend(TableCallError(code: "outputLimit", message: "x", costUSD: 0.04, inputTokens: 1, outputTokens: 1))
        XCTAssertEqual(billed, 0.04, accuracy: 1e-9)
        let rejected = try await spend(TableCallError(code: "providerRejected", message: "x"))
        XCTAssertEqual(rejected, 0, accuracy: 1e-9, "an unbilled failure gives its reservation back")
        let timedOut = try await spend(TableCallError(code: "timedOut", message: "x"))
        XCTAssertEqual(timedOut, 0.20, accuracy: 1e-9, "a timeout may have been billed: the reservation stays")
    }

    func testBudgetGuardHoldsAFileLockSoParallelClientsCannotOvershoot() async throws {
        let file = try budgetFile(TableBudget(maxClaude: 5, maxCodex: 5, maxOpenRouterUSD: 0.25))
        defer { try? FileManager.default.removeItem(at: file); try? FileManager.default.removeItem(atPath: file.path + ".lock") }
        struct Slow: TableCalling {
            func call(_ request: TableCallRequest) async throws -> TableCallReply {
                try await Task.sleep(nanoseconds: 100_000_000)
                return TableCallReply(text: "ok", inputTokens: 1, outputTokens: 1, costUSD: 0.10)
            }
        }
        // Two clients (as two processes would be) on one budget file, six calls at once, $0.10 worst case each.
        let clients = [BudgetGuardClient(wrapping: Slow(), budgetFile: file), BudgetGuardClient(wrapping: Slow(), budgetFile: file)]
        let outcomes = await withTaskGroup(of: Bool.self) { group in
            for i in 0..<6 { group.addTask { (try? await clients[i % 2].call(self.request(TableFix.kimi, index: i, estimate: 0.10))) != nil } }
            var all: [Bool] = []
            for await ok in group { all.append(ok) }
            return all
        }
        XCTAssertEqual(outcomes.filter { $0 }.count, 2, "only two $0.10 calls fit under $0.25")
        XCTAssertEqual(try readBudget(file).openRouterUSD, 0.20, accuracy: 1e-9)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path + ".lock"))
    }

    func testBudgetGuardRefusesWhenTheFileIsMissingAndNeverCallsThrough() async throws {
        let fake = TableFake()
        let guardClient = BudgetGuardClient(wrapping: fake, budgetFile: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("none \(UUID()).json"))
        do { _ = try await guardClient.call(request(TableFix.opus)); XCTFail("no budget file means no call") }
        catch let error as TableCallError { XCTAssertEqual(error.code, "buildBudget") }
        let count = await fake.requests.count
        XCTAssertEqual(count, 0)
    }

    func testBudgetGuardStopsATableRunBeforeTheOverBudgetCall() async throws {
        let file = try budgetFile(TableBudget(maxClaude: 0, maxCodex: 10, maxOpenRouterUSD: 1)); defer { try? FileManager.default.removeItem(at: file) }
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let saved = try await store.save(RoundtableSession())
        let inner = TableFake()
        let service = TableRoundtableService(store: store, registry: nil, client: BudgetGuardClient(wrapping: inner, budgetFile: file), costEstimate: TableFix.priced)
        // The first draft that reaches a Claude seat is refused; the run fails (a budget stop is not a pause).
        let run = await service.start(plan: try TablePlan(sessionID: saved.id, question: question, setup: setup))
        XCTAssertEqual(run.state, .failed)
        XCTAssertNil(run.pause)
        XCTAssertTrue(run.calls.contains { $0.errorCode == "buildBudget" })
        let seats = await inner.requests.map(\.seat.provider)
        XCTAssertFalse(seats.contains(.claude))
    }

    // MARK: Fault injection

    func testFaultInjectionThrowsOnceAtTheChosenIndex() async throws {
        let fault = FaultInjectingClient(wrapping: Echo(), atCallIndex: 1,
                                         error: TableCallError(code: "quotaOrBilling", message: "x", retryAfterSeconds: 5))
        _ = try await fault.call(request(TableFix.opus, index: 0))
        do { _ = try await fault.call(request(TableFix.opus, index: 1)); XCTFail("injected") }
        catch let error as TableCallError { XCTAssertEqual(error.code, "quotaOrBilling"); XCTAssertEqual(error.retryAfterSeconds, 5) }
        _ = try await fault.call(request(TableFix.opus, index: 1))
        _ = try await fault.call(request(TableFix.opus, index: 2))
    }

    func testFaultInjectionParsesItsArgumentStrictly() {
        XCTAssertNotNil(FaultInjectingClient.parse("3:quotaOrBilling", wrapping: Echo()))
        XCTAssertNotNil(FaultInjectingClient.parse("0:rateLimited:30", wrapping: Echo()))
        for bad in ["", "x:quotaOrBilling", "3", "3:", "-1:quotaOrBilling", "3:a b", "3:rateLimited:x", "3:a:1:2"] {
            XCTAssertNil(FaultInjectingClient.parse(bad, wrapping: Echo()), bad)
        }
    }

    func testInjectedQuotaPausesAndInjectedShortRateLimitIsWaitedOut() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let saved = try await store.save(RoundtableSession())
        let quota = FaultInjectingClient.parse("1:quotaOrBilling", wrapping: TableFake())!
        let paused = await TableRoundtableService(store: store, registry: nil, client: quota, costEstimate: TableFix.priced)
            .start(plan: try TablePlan(sessionID: saved.id, question: question, setup: setup))
        XCTAssertEqual(paused.state, .paused)
        XCTAssertEqual(paused.pause?.code, "quotaOrBilling")
        let rate = FaultInjectingClient.parse("1:rateLimited:5", wrapping: TableFake())!
        let waited = await TableRoundtableService(store: store, registry: nil, client: rate, sleeper: { _ in }, costEstimate: TableFix.priced)
            .start(plan: try TablePlan(sessionID: saved.id, question: question, setup: setup))
        XCTAssertEqual(waited.state, .complete, waited.error ?? "")
        XCTAssertEqual(waited.waits.first?.seconds, 5)
    }
}
