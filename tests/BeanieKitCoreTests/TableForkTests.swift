import XCTest
@testable import BeanieKitCore

final class TableForkTests: XCTestCase {
    private func execute(_ setup: TableSetup, _ fake: TableFake, question: String = "How do we ship the game?") async throws -> TableRun {
        let plan = try TablePlan(sessionID: UUID(), question: question, setup: setup)
        return await TableEngine(client: fake, costEstimate: TableFix.priced).execute(plan: plan)
    }
    private func fork(_ source: TableRun, _ setup: TableSetup, _ fake: TableFake) async throws -> TableRun {
        await TableEngine(client: fake, costEstimate: TableFix.priced).execute(plan: try TablePlan(fork: source, setup: setup))
    }
    private func stages(_ run: TableRun) -> [TableStage: Int] {
        run.calls.filter { $0.reused != true }.reduce(into: [:]) { $0[$1.stage, default: 0] += 1 }
    }

    func testForkWithFuseMakesExactlyEditAndAuditCalls() async throws {
        let base = try await execute(TableFix.balanced(rounds: 0), TableFake())
        XCTAssertEqual(base.state, .complete, base.error ?? "")
        XCTAssertEqual(base.calls.count, 8)

        var fused = base.setup; fused.combine = .fuse
        let fake = TableFake()
        let run = try await fork(base, fused, fake)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        XCTAssertNotEqual(run.runID, base.runID)
        XCTAssertEqual(run.sessionID, base.sessionID)
        let requests = await fake.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(stages(run), [.edit: 1, .audit: 1])
        // Only the stages the fork keeps (3 drafts, 3 reviews) are copied as reused; the base's own edit and audit are not.
        XCTAssertEqual(run.calls.count, 8)
        XCTAssertEqual(run.calls.filter { $0.reused == true }.count, 6)
        XCTAssertEqual(Set(run.calls.filter { $0.reused == true }.map(\.stage)), [.draft, .review])
        XCTAssertEqual(Set(run.calls.filter { $0.reused != true }.map(\.index)), [6, 7])
        // The earlier stages are carried over unchanged.
        XCTAssertEqual(run.drafts, base.drafts)
        XCTAssertEqual(run.reviews, base.reviews)
        XCTAssertEqual(run.borda, base.borda)
        XCTAssertEqual(run.spine, base.spine)
        XCTAssertEqual(run.gate, base.gate)
        XCTAssertEqual(run.charter, base.charter)
        let prompt = await fake.prompts(.edit)[0]
        XCTAssertTrue(prompt.contains("Fuse: rewrite one document from all the drafts as equals"))
        XCTAssertFalse(prompt.contains("as the spine; graft"))
        XCTAssertNoThrow(try run.validate())
        XCTAssertTrue(TableRender.markdown(run).contains("Reused calls: 6"))
    }

    func testReusedCallsDoNotCountAgainstCapsOrTotals() async throws {
        let base = try await execute(TableFix.balanced(rounds: 0), TableFake())
        // Six reused calls reach this cap of six; if they counted, the very first new call would stop the run.
        var fused = base.setup; fused.combine = .fuse
        fused.limits = TableLimits(maxCalls: 6, tokenStop: 1000)
        let run = try await fork(base, fused, TableFake())
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        XCTAssertEqual(stages(run).values.reduce(0, +), 2)
    }

    func testForkedCallsStayOutOfTheLedger() async throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Fork ledger \(UUID())")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        defer { try? FileManager.default.removeItem(at: root) }
        let store = RoundtableStore(root: root)
        let session = try await store.save(RoundtableSession())
        let service = TableRoundtableService(store: store, registry: nil, client: TableFake(), costEstimate: TableFix.priced)
        let base = await service.start(plan: try TablePlan(sessionID: session.id, question: "How do we ship the game?", setup: TableFix.balanced(rounds: 0)))
        var fused = base.setup; fused.combine = .fuse
        let forked = await service.start(plan: try TablePlan(fork: base, setup: fused))
        XCTAssertEqual(forked.state, .complete, forked.error ?? "")
        let saved = try await service.runs(sessionID: session.id)
        XCTAssertEqual(Set(saved.map(\.runID)), [base.runID, forked.runID])
        XCTAssertEqual(saved.first { $0.runID == forked.runID }, forked)
    }

    /// Replies as the scripted fake gives them, with a cost on every OpenRouter call and 10 tokens per call.
    private func costed() -> TableFake {
        let base = TableFake.standard()
        return TableFake { req in
            var reply = try base(req)
            if req.seat.provider == .openrouter { reply.costUSD = 0.01 }
            return reply
        }
    }

    func testReusedCallsAreNotInTheLedgerAndCostIsNotCountedAgainstTheCap() async throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Fork cost \(UUID())")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        defer { try? FileManager.default.removeItem(at: root) }
        let registry = try ModelRegistry(fileURL: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("fork registry \(UUID())/registry.sqlite"))
        let store = RoundtableStore(root: root)
        let session = try await store.save(RoundtableSession())
        let service = TableRoundtableService(store: store, registry: registry, client: costed(), costEstimate: TableFix.priced)
        let base = await service.start(plan: try TablePlan(sessionID: session.id, question: "How do we ship the game?", setup: TableFix.balanced(rounds: 0)))
        XCTAssertEqual(base.state, .complete, base.error ?? "")
        // Base: OpenRouter kimi draft + kimi review + hydrogen audit = three calls at 0.01.
        let afterBase = try await registry.monthToDateOpenRouterUSD()
        XCTAssertEqual(afterBase, 0.03, accuracy: 0.0001)

        // A cap of 0.02 is below the base's 0.03 but above the fork's own 0.01: reused cost must not count against it.
        var fused = base.setup; fused.combine = .fuse
        fused.limits.maxCostUSD = 0.02
        let forked = await service.start(plan: try TablePlan(fork: base, setup: fused))
        XCTAssertEqual(forked.state, .complete, forked.error ?? "")
        XCTAssertEqual(forked.calls.filter { $0.reused == true }.compactMap(\.costUSD).reduce(0, +), 0.02, accuracy: 0.0001, "the kept kimi calls are shown as reused")
        let afterFork = try await registry.monthToDateOpenRouterUSD()
        XCTAssertEqual(afterFork, 0.04, accuracy: 0.0001, "only the fork's own audit call reached the ledger")
    }

    func testReusedTokensDoNotCountTowardTheTokenStop() async throws {
        // 1,000 tokens a call, so the 1,000 minimum token stop is meaningful.
        let std = TableFake.standard()
        func heavy() -> TableFake { TableFake { req in var r = try std(req); r.inputTokens = 500; r.outputTokens = 500; r.tokens = nil; return r } }
        let base = try await execute(TableFix.balanced(rounds: 0), heavy())
        let reusedTokens = base.calls.filter { [.draft, .review].contains($0.stage) }.compactMap(\.tokens).reduce(0, +)
        XCTAssertEqual(reusedTokens, 6000)
        var fused = base.setup; fused.combine = .fuse
        // The kept stages hold 6,000 tokens, above this stop of 1,500; the fork's own two calls hold 2,000 and are only checked before each call.
        fused.limits.tokenStop = 1500
        let run = try await fork(base, fused, heavy())
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        XCTAssertEqual(stages(run), [.edit: 1, .audit: 1])
        // Its own tokens do stop it: 1,000 is reached by the edit call, so the audit never starts.
        fused.limits.tokenStop = 1000
        let stopped = try await fork(base, fused, heavy())
        XCTAssertEqual(stopped.state, .usageLimit, stopped.error ?? "")
        XCTAssertEqual(stages(stopped), [.edit: 1])
    }

    func testForkRejectsADifferentDrafterAndAnUnfinishedSource() async throws {
        let base = try await execute(TableFix.balanced(rounds: 0), TableFake())
        var changed = base.setup
        changed.drafters[2] = TableFix.seat(.openrouter, "google/gemini-4-carbon", 4)
        XCTAssertThrowsError(try TablePlan(fork: base, setup: changed))
        var reordered = base.setup; reordered.drafters.swapAt(0, 1)
        XCTAssertThrowsError(try TablePlan(fork: base, setup: reordered))
        var lens = base.setup
        lens.drafters[0].perspective = "a different seat definition"
        XCTAssertThrowsError(try TablePlan(fork: base, setup: lens))
        var noEdit = base; noEdit.edit = nil
        XCTAssertThrowsError(try TablePlan(fork: noEdit, setup: base.setup))
        // Editor, auditor and combine may differ.
        var other = base.setup
        other.editorPool = [TableFix.fable, TableFix.astra]; other.auditorPool = []; other.combine = .fuse
        XCTAssertNoThrow(try TablePlan(fork: base, setup: other))
    }

    func testForkWithoutAuditorMakesOnlyTheEditCall() async throws {
        let base = try await execute(TableFix.balanced(rounds: 0), TableFake())
        var other = base.setup; other.auditorPool = []; other.combine = .fuse
        let fake = TableFake()
        let run = try await fork(base, other, fake)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        XCTAssertEqual(stages(run), [.edit: 1])
        XCTAssertNil(run.audit)
    }

    func testCombineOverrideDrivesTheEditPrompt() async throws {
        var fuse = TableFix.balanced(rounds: 0); fuse.combine = .fuse
        let fakeFuse = TableFake()
        let fused = try await execute(fuse, fakeFuse)
        XCTAssertEqual(fused.state, .complete, fused.error ?? "")
        let fusePrompt = await fakeFuse.prompts(.edit)[0]
        XCTAssertTrue(fusePrompt.contains("Fuse: rewrite one document from all the drafts as equals"))

        var graft = TableFix.balanced(mode: .brainstorm, rounds: 0); graft.combine = .spineGraft
        let fakeGraft = TableFake()
        let grafted = try await execute(graft, fakeGraft)
        XCTAssertEqual(grafted.state, .complete, grafted.error ?? "")
        let graftPrompt = await fakeGraft.prompts(.edit)[0]
        XCTAssertTrue(graftPrompt.contains("as the spine; graft improvements"))
        XCTAssertFalse(graftPrompt.contains("merge all idea lists"))

        XCTAssertEqual(TableFix.balanced().effectiveCombine, .spineGraft)
        XCTAssertEqual(TableFix.balanced(mode: .brainstorm).effectiveCombine, .fuse)
    }

    func testSetupWithoutCombineStillDecodesAndRoundTrips() throws {
        let setup = TableFix.balanced()
        let data = try JSONEncoder().encode(setup)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("combine"))
        XCTAssertEqual(try JSONDecoder().decode(TableSetup.self, from: data), setup)
        var fused = setup; fused.combine = .fuse
        XCTAssertEqual(try JSONDecoder().decode(TableSetup.self, from: JSONEncoder().encode(fused)), fused)
    }
}
