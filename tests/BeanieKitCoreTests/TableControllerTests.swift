import XCTest
@testable import BeanieKitCore

@MainActor
final class TableControllerTests: XCTestCase {
    private func workspace() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Table controller \(UUID())")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        return root
    }
    private func make(pause: Bool = false) -> (TableController, RoundtableLibrary, URL) {
        let root = try! workspace()
        let library = RoundtableLibrary(root: root)
        library.editInputs(prompt: "How should we ship the first playable?", mode: "quick", objective: "plan")
        return (TableController(environment: .fixture(pause: pause, delayNanos: 0)), library, root)
    }
    /// The scripted client and registry, but reporting `isFixture == false`, for the tests of decisions and saving
    /// (fixture mode refuses both). No provider is ever reached.
    private func makeReal(pause: Bool = false, delayNanos: UInt64 = 0) -> (TableController, RoundtableLibrary, URL) {
        let root = try! workspace()
        let library = RoundtableLibrary(root: root)
        library.editInputs(prompt: "How should we ship the first playable?", mode: "quick", objective: "plan")
        var environment = TableEnvironment.fixture(pause: pause, delayNanos: delayNanos)
        environment.isFixture = false
        return (TableController(environment: environment), library, root)
    }
    private func waitForRun(_ table: TableController, until states: Set<TableRunState>) async throws {
        // 30 s: a Mac busy right after a rebuild ran these fixture calls several times slower (DEFERRED 19).
        for _ in 0..<1200 {
            if let run = table.run, states.contains(run.state), !table.isRunning { return }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTFail("The run did not reach \(states); state is \(String(describing: table.run?.state))")
    }

    // MARK: Lenses

    func testLensCatalogCoversEveryStartingTableWithinTheTokenBudget() {
        XCTAssertEqual(TableLensCatalog.startingTables.map(\.name), ["Game Studio", "Audio Lab", "Boardroom", "Design Studio", "AI Engineering"])
        for table in TableLensCatalog.startingTables {
            for id in table.lensIDs { XCTAssertNotNil(TableLensCatalog.lens(id: id), "\(table.name): \(id)") }
        }
        for lens in TableLensCatalog.all {
            XCTAssertEqual(lens.version, 1)
            XCTAssertLessThanOrEqual(lens.promptText.utf8.count, 1_300, "\(lens.id) is about 300 tokens at most")
            XCTAssertTrue(lens.promptText.contains("Method:") && lens.promptText.contains("Checks:") && lens.promptText.contains("Red flags:"))
        }
        XCTAssertEqual(Set(TableLensCatalog.all.map(\.id)).count, TableLensCatalog.all.count)
        XCTAssertEqual(TableLensCatalog.lens(id: "simplicity")?.title, "Simplicity editor")
        XCTAssertTrue(TableLensCatalog.lens(id: "simplicity")!.promptText.contains("Cut list; One-sentence pitch"))
    }

    func testApplyingATableAssignsLensesInOrder() throws {
        let table = TableLensCatalog.table(named: "Boardroom")!
        let seats = TableLensCatalog.apply(table: table, to: [TableFix.opus, TableFix.sol, TableFix.kimi])
        XCTAssertEqual(seats.map { $0.lens?.id }, ["simplicity", "customer-evidence", "indie-economics"])
        XCTAssertEqual(seats.map(\.id), [TableFix.opus.id, TableFix.sol.id, TableFix.kimi.id])
    }

    // MARK: Suggest

    func testSuggestBuildsASetupForEveryTierAndAutoPicksByModeAndStakes() async throws {
        let (table, _, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        let expected: [(TableTierChoice, TableTier, Int)] = [(.tier(.fast), .fast, 2), (.tier(.balanced), .balanced, 3),
                                                              (.tier(.deep), .deep, 4), (.tier(.private), .private, 2)]
        for (choice, tier, seats) in expected {
            table.tierChoice = choice
            await table.suggestTable()
            XCTAssertNil(table.error)
            XCTAssertEqual(table.setup?.tier, tier)
            XCTAssertEqual(table.setup?.drafters.count, seats)
            XCTAssertNoThrow(try table.setup?.validate())
            XCTAssertNil(table.problem, "\(tier): \(table.problem ?? "")")
            XCTAssertNotNil(table.preflight)
        }
        table.tierChoice = .auto
        await table.suggestTable(); XCTAssertEqual(table.setup?.tier, .balanced)
        table.highStakes = true
        await table.suggestTable(); XCTAssertEqual(table.setup?.tier, .deep)
        table.highStakes = false; table.mode = .brainstorm
        await table.suggestTable(); XCTAssertEqual(table.setup?.tier, .fast)
        XCTAssertTrue(table.setup!.drafters.allSatisfy { $0.perspective != nil }, "brainstorm seats get a perspective")
    }

    func testPrivateProjectForcesPrivateAndLocksCloudSeats() async throws {
        let (table, _, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        await table.suggestTable()
        XCTAssertEqual(table.setup?.tier, .balanced)
        table.privateProject = true
        XCTAssertEqual(table.tierChoice, .tier(.private))
        XCTAssertEqual(table.resolvedTier, .private)
        for _ in 0..<100 where table.setup?.tier != .private { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(table.setup?.tier, .private)
        XCTAssertTrue(table.setup!.allSeats.allSatisfy { $0.provider == .ollama })
        XCTAssertTrue(table.cloudLocked)
        let cloud = table.modelChoices.filter { $0.provider != .ollama }
        XCTAssertFalse(cloud.isEmpty)
        XCTAssertTrue(cloud.allSatisfy { !$0.isAvailable && $0.unavailableReason?.contains("private project") == true })
        // A cloud seat cannot be placed by hand either.
        let before = table.setup
        table.setSeat(chair: 2, seat: TableFix.opus)
        XCTAssertEqual(table.setup, before)
        XCTAssertNotNil(table.error)
        // Turning the chip off restores the earlier choice.
        table.privateProject = false
        XCTAssertEqual(table.tierChoice, .auto)
    }

    func testUnavailableModelsCarryAReason() async throws {
        let (table, _, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        await table.suggestTable()
        let choices = table.modelChoices
        XCTAssertTrue(choices.contains { $0.provider == .ollama && $0.model == "qwen3.5:9b" && $0.unavailableReason?.contains("Not installed") == true })
        XCTAssertTrue(choices.first { $0.model == "qwen3.5:35b" }?.isAvailable == true)
        XCTAssertNotNil(choices.first { $0.provider == .openrouter }?.note)
        XCTAssertEqual(TableNames.display("claude-opus-5-5"), "Claude Opus 5.5")
        XCTAssertEqual(TableNames.display("gpt-6.2-sol"), "GPT-6.2 Sol")
        XCTAssertEqual(TableNames.display("moonshotai/kimi-k3.1-pro"), "Kimi K3.1 Pro")
    }

    func testChairLabelsAndEditing() async throws {
        let (table, _, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertEqual(table.chairLabel(4), "Chair 5, empty, add a seat")
        await table.suggestTable()
        table.applyStartingTable("Game Studio")
        XCTAssertEqual(table.chairLabel(1), "Chair 2, GPT-6.2 Sol, Player experience lens, subscription, holds the gavel automatically")
        XCTAssertEqual(table.chairLabel(0), "Chair 1, Claude Opus 5.5, Systems lens, subscription")
        XCTAssertTrue(table.chairLabel(3).contains("empty"))
        XCTAssertTrue(table.chairLabel(2).contains("hosted in China"))
        XCTAssertNotNil(table.gavelSeat)
        XCTAssertTrue(table.gavelIsAutomatic)
        let target = table.setup!.drafters[0].id
        table.moveGavel(to: target)
        XCTAssertEqual(table.gavelSeat, target)
        XCTAssertFalse(table.gavelIsAutomatic)
        XCTAssertTrue(table.chairLabel(0).contains("holds the gavel"))
        // Seating a fourth drafter from a new family works; a same-family seat is refused by blockedReason.
        let carbon = table.modelChoices.first { $0.model == "google/gemini-4-carbon" }!
        XCTAssertNil(table.blockedReason(carbon, chair: 3))
        table.setSeat(chair: 3, seat: carbon.makeSeat())
        XCTAssertEqual(table.setup?.drafters.count, 4)
        XCTAssertNil(table.problem, table.problem ?? "")
        let opus = table.modelChoices.first { $0.model == "claude-sonnet-5-5" }!
        XCTAssertNotNil(table.blockedReason(opus, chair: 1), "chair 1 already seats the anthropic family")
        table.clearSeat(chair: 3)
        XCTAssertEqual(table.setup?.drafters.count, 3)
        XCTAssertFalse(table.recommended(chair: 3).isEmpty)
        XCTAssertLessThanOrEqual(table.recommended(chair: 3).count, 3)
    }

    // MARK: Same family

    func testSameFamilySwitchBuildsAClaudeOnlyLensTable() async throws {
        let (table, library, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        await table.suggestTable()
        XCTAssertFalse(table.sameFamily); XCTAssertFalse(table.setup!.allowSameFamily)
        let sonnet = table.modelChoices.first { $0.model == "claude-sonnet-5-5" }!
        let haiku = table.modelChoices.first { $0.model == "claude-haiku-5-5" }!
        // Seat-picker check, switch off: a second Claude drafter is refused with the way out named, and the
        // recommended picks for a chair never repeat a family already seated elsewhere.
        XCTAssertEqual(table.blockedReason(sonnet, chair: 1), "Chair 1 already seats the anthropic family. Turn on Same family to seat it anyway.")
        let others = Set(table.setup!.drafters.enumerated().filter { $0.offset != 1 }.map(\.element.family))
        XCTAssertTrue(table.recommended(chair: 1).allSatisfy { !others.contains($0.family) })

        table.sameFamily = true
        var setup = try XCTUnwrap(table.setup)
        XCTAssertTrue(setup.allowSameFamily); XCTAssertTrue(setup.fixedEditor)
        XCTAssertEqual(setup.challengeRounds, 0); XCTAssertNil(setup.gavel)
        XCTAssertNil(table.blockedReason(sonnet, chair: 1), "switch on: the picker allows the same family")
        // Recommended picks still lead with other families when they are available.
        XCTAssertNotEqual(table.recommended(chair: 1).first?.family, "anthropic")

        // Three Claude drafters, a Claude editor, no auditor.
        table.setSeat(chair: 1, seat: sonnet.makeSeat())
        table.setSeat(chair: 2, seat: haiku.makeSeat())
        table.setSeat(chair: 4, seat: sonnet.makeSeat())
        table.clearSeat(chair: 5)
        setup = try XCTUnwrap(table.setup)
        XCTAssertEqual(setup.drafters.map(\.family), ["anthropic", "anthropic", "anthropic"])
        XCTAssertEqual(setup.drafters.map(\.model), ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"])
        let lenses = setup.drafters.map { $0.lens?.id }
        XCTAssertFalse(lenses.contains(nil)); XCTAssertEqual(Set(lenses.compactMap { $0 }).count, 3, "each drafter gets a different lens")
        XCTAssertTrue(setup.fixedEditor); XCTAssertEqual(setup.editorPool.first?.model, "claude-sonnet-5-5"); XCTAssertTrue(setup.auditorPool.isEmpty)
        XCTAssertNil(table.problem, table.problem ?? "")

        // The owner can change lenses, but two drafters may not share one.
        table.setLens(chair: 2, lens: setup.drafters[0].lens)
        XCTAssertEqual(table.problem?.contains("each drafter needs a different lens"), true)
        let spare = TableController.defaultLensPool.first { lens in !table.setup!.drafters.contains { $0.lens?.id == lens.id } }
        table.setLens(chair: 2, lens: spare)
        XCTAssertNil(table.problem)

        // The plan carries the switch, so the approval sheet shows the same-family line.
        await table.convene(library: library)
        XCTAssertEqual(table.pendingPlan?.setup.allowSameFamily, true)
        XCTAssertEqual(TableController.sameFamilyApprovalLine, "Same-family table: less independent, lenses provide the variety.")
        table.dismissApproval()

        // Off again: the shared family is a problem with the way out named.
        table.sameFamily = false
        XCTAssertFalse(table.setup!.allowSameFamily)
        XCTAssertEqual(table.problem, "Two drafters share a model family. Pick another model, or turn on Same family.")
    }

    /// Acceptance table 4 found this: swapping the Sol drafter left Sol in the Balanced editor pool.
    func testSwappingADrafterAlsoReplacesItsCopyInTheEditorPool() async throws {
        let (table, _, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        table.tierChoice = .tier(.balanced)
        await table.suggestTable()
        let before = try XCTUnwrap(table.setup)
        let solChair = try XCTUnwrap(before.drafters.firstIndex { $0.model == "gpt-6.2-sol" })
        XCTAssertTrue(before.editorPool.contains { $0.model == "gpt-6.2-sol" })
        let ember = try XCTUnwrap(table.modelChoices.first { $0.provider == .openrouter && $0.isAvailable && !before.allSeats.map(\.model).contains($0.model) })
        table.setSeat(chair: solChair, seat: ember.makeSeat())
        let after = try XCTUnwrap(table.setup)
        XCTAssertFalse(after.allSeats.contains { $0.model == "gpt-6.2-sol" }, "the swapped-out model is gone from every role")
        XCTAssertTrue(after.editorPool.contains { $0.model == ember.model })
        XCTAssertEqual(after.editorPool.count, before.editorPool.count)
        // A model still seated by another drafter keeps its editor entry.
        let unchanged = TableController.followingSwap(from: before.drafters[0], to: before.drafters[0], in: before)
        XCTAssertEqual(unchanged, before)
    }

    func testAnOutOfQuotaSubscriptionIsWarnedAndTheTierProposesASubstitute() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        var environment = TableEnvironment.fixture(delayNanos: 0)
        let store = TableQuotaStore.ephemeral(); environment.quota = store
        let resets = Date().addingTimeInterval(7_200)
        store.record(.codex, resetsAt: resets, at: Date())
        let table = TableController(environment: environment)
        table.tierChoice = .tier(.fast)
        await table.suggestTable()
        let setup = try XCTUnwrap(table.setup)
        XCTAssertFalse(setup.allSeats.contains { $0.provider == .codex }, "Sol (Codex) is replaced")
        XCTAssertEqual(table.tierSwaps.count, 1)
        XCTAssertTrue(table.tierSwaps[0].hasPrefix("GPT-6.2 Sol is unavailable (ChatGPT's usage limit is reached until "), table.tierSwaps[0])
        XCTAssertTrue(table.tierSwaps[0].contains("takes its seat."))
        XCTAssertFalse(setup.allSeats.contains { table.isChinaHosted($0) && $0.provider == .openrouter && $0.model.contains("kimi") },
                       "a seat that was not China-hosted is never replaced by one that is")
        // A remembered limit is a warning, not a block: the owner can still seat it ("try anyway").
        let sol = try XCTUnwrap(table.modelChoices.first { $0.model == "gpt-6.2-sol" })
        XCTAssertTrue(sol.isAvailable)
        XCTAssertTrue(sol.note?.contains("You can still seat it.") == true, sol.note ?? "nil")
        XCTAssertFalse(setup.allSeats.contains { $0.provider == .codex }, "no other Codex model is proposed while ChatGPT is limited")
        XCTAssertTrue(table.subscriptionLines.contains { $0.hasPrefix("ChatGPT: ChatGPT's usage limit is reached until") })
        XCTAssertTrue(table.subscriptionLines.contains("Claude: signed in."))
        XCTAssertNil(table.problem, table.problem ?? "")
        // Past the reset time the limit is gone; an unknown reset time counts for an hour.
        XCTAssertNil(store.limit(.codex, now: resets.addingTimeInterval(1)))
        store.record(.claude, resetsAt: nil, at: Date())
        XCTAssertNotNil(store.reason(.claude)); XCTAssertNil(store.limit(.claude, now: Date().addingTimeInterval(3_601)))
    }

    /// Review item 2: a limit hit after the provider's earlier calls succeeded survives a swap.
    func testALimitSurvivesASwapAndIsBookedToTheFailedCallsProvider() async throws {
        struct CodexReviewLimit: TableCalling {
            let base: any TableCalling
            let resets: Date
            func call(_ request: TableCallRequest) async throws -> TableCallReply {
                if request.seat.provider == .codex, request.stage == .review {
                    throw TableCallError(code: "quotaOrBilling", message: "limit", resetsAt: resets)
                }
                return try await base.call(request)
            }
        }
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root)
        library.editInputs(prompt: "How should we ship the first playable?", mode: "quick", objective: "plan")
        var environment = TableEnvironment.fixture(delayNanos: 0)
        environment.isFixture = false
        let store = TableQuotaStore.ephemeral(); environment.quota = store
        let resets = Date().addingTimeInterval(7_200)
        environment.client = { _, _ in CodexReviewLimit(base: TableFixture.client(pause: false, delayNanos: 0), resets: resets) }
        let table = TableController(environment: environment)
        // Fast: Sol is the only Codex seat, so after the swap no Codex call can succeed.
        table.tierChoice = .tier(.fast)
        await table.suggestTable()
        XCTAssertEqual(table.setup!.allSeats.filter { $0.provider == .codex }.count, 1)
        await table.convene(library: library); table.approve()
        try await waitForRun(table, until: [.paused])
        let paused = try XCTUnwrap(table.run)
        XCTAssertTrue(paused.calls.contains { $0.provider == .codex && $0.stage == .draft && $0.state == .succeeded }, "Sol drafted before its limit")
        XCTAssertEqual(store.limit(.codex)?.until?.timeIntervalSince1970 ?? 0, resets.timeIntervalSince1970, accuracy: 1)
        let swap = try XCTUnwrap(table.swapChoices(for: paused).first { $0.provider == .openrouter })
        table.resume(choice: .swap(swap.makeSeat()))
        try await waitForRun(table, until: [.complete])
        XCTAssertNotNil(store.limit(.codex), "the draft that succeeded before the limit does not clear it")
        XCTAssertNil(store.limit(.claude))
        // A later live run in which Codex succeeds is a genuine recovery and clears it.
        environment.quota = store
        let recovered = TableController(environment: { var e = environment; e.client = { _, _ in TableFixture.client(pause: false, delayNanos: 0) }; return e }())
        recovered.tierChoice = .tier(.fast)
        await recovered.suggestTable()
        if let sol = recovered.modelChoices.first(where: { $0.model == "gpt-6.2-sol" }) { recovered.setSeat(chair: 0, seat: sol.makeSeat()) }
        await recovered.convene(library: library); recovered.approve()
        try await waitForRun(recovered, until: [.complete])
        XCTAssertNil(store.limit(.codex), "a Codex call that succeeded in a later run clears the limit")
    }

    /// Review item 7: when only one local model fits, the Private preset seats it twice with lenses and the switch shows it.
    func testPrivateFallbackToOneModelGetsLensesAndTheSwitch() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        var environment = TableEnvironment.fixture(delayNanos: 0)
        let gib = LocalMemoryFit.gib
        environment.memoryFit = { LocalMemoryFit(totalBytes: 64 * gib, workingSetBytes: 20 * gib, freeNowBytes: 20 * gib) }
        let table = TableController(environment: environment)
        table.tierChoice = .tier(.private)
        await table.suggestTable()
        let setup = try XCTUnwrap(table.setup)
        XCTAssertEqual(Set(setup.drafters.map(\.model)), ["gemma4:26b"], "only gemma fits under 20 GiB")
        XCTAssertTrue(setup.allowSameFamily); XCTAssertTrue(table.sameFamily, "the switch shows what the preset needed")
        XCTAssertEqual(Set(setup.drafters.compactMap { $0.lens?.id }).count, setup.drafters.count)
        XCTAssertNil(table.problem, table.problem ?? "")
    }

    /// Review note 10: a fixed editor the owner chose does not follow a drafter swap.
    func testAFixedEditorDoesNotFollowADrafterSwap() {
        let sonnet = TableSeat(provider: .claude, model: "claude-sonnet-5-5", family: "anthropic", strength: 78)
        let haiku = TableSeat(provider: .claude, model: "claude-haiku-5-5", family: "anthropic", strength: 60)
        let editor = TableSeat(provider: .claude, model: "claude-sonnet-5-5", family: "anthropic", strength: 78)
        let deepseek = TableSeat(provider: .openrouter, model: "deepseek/deepseek-v4.1-flash-1017", family: "deepseek", strength: 70)
        let setup = TableSetup(mode: .plan, tier: .fast, drafters: [sonnet, deepseek], editorPool: [editor], fixedEditor: true)
        var replacement = haiku; replacement.id = sonnet.id
        XCTAssertEqual(TableController.followingSwap(from: sonnet, to: replacement, in: setup).editorPool, [editor])
    }

    func testDistinctLensesKeepsOwnerChoicesAndFillsTheRest() {
        let pool = BenchLenses.all
        var a = TableSeat(provider: .claude, model: "claude-opus-5-5"); a.lens = pool[2]
        var b = TableSeat(provider: .claude, model: "claude-sonnet-5-5"); b.lens = pool[2]
        let c = TableSeat(provider: .claude, model: "claude-haiku-5-5")
        let out = TableController.distinctLenses([a, b, c], pool: pool)
        XCTAssertEqual(out.map { $0.lens?.id }, [pool[2].id, pool[0].id, pool[1].id])
        XCTAssertNil(TableController.sameFamilyLensProblem(TableSetup(mode: .plan, tier: .balanced, drafters: [a, b], editorPool: [c])),
                     "the switch off never asks for lenses")
    }

    // MARK: Convene and approval

    func testEditsClearThePendingApproval() async throws {
        let (table, library, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        await table.convene(library: library)
        XCTAssertNil(table.pendingPlan, "no table yet")
        XCTAssertEqual(table.error, "Suggest a table first.")
        await table.suggestTable()
        await table.convene(library: library)
        XCTAssertNotNil(table.pendingPlan)
        XCTAssertEqual(table.pendingPlan?.question, "How should we ship the first playable?")
        XCTAssertTrue(library.isSaved)
        table.highStakes = true
        XCTAssertNil(table.pendingPlan, "high stakes changed the table")
        for _ in 0..<100 where table.setup?.tier != .deep { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(table.setup?.tier, .deep, "auto tier follows high stakes while the table is untouched")
        await table.convene(library: library)
        XCTAssertNotNil(table.pendingPlan)
        table.setLens(chair: 0, lens: TableLensCatalog.lens(id: "skeptic"))
        XCTAssertNil(table.pendingPlan, "a lens edit dismisses approval")
        await table.convene(library: library)
        table.briefChanged()
        XCTAssertNil(table.pendingPlan, "a brief edit dismisses approval")
        await table.convene(library: library)
        table.cancel(); table.dismissApproval()
        XCTAssertNil(table.pendingPlan)
        table.approve()
        XCTAssertNil(table.run, "nothing is approved, nothing runs")
    }

    func testApproveRunsToCompleteWithAMarginNoteAndReceipt() async throws {
        let (table, library, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        await table.suggestTable()
        await table.convene(library: library)
        XCTAssertNotNil(table.pendingPlan)
        table.approve()
        XCTAssertNil(table.pendingPlan, "approval is consumed")
        XCTAssertTrue(library.tableRunning)
        try await waitForRun(table, until: [.complete])
        XCTAssertFalse(library.tableRunning)
        let run = try XCTUnwrap(table.run)
        XCTAssertEqual(run.gate?.open, true, "the two strongest drafts disagree")
        XCTAssertEqual(run.setup.tier, .balanced)
        XCTAssertGreaterThan(run.calls.count, 8)
        XCTAssertTrue(run.calls.allSatisfy { $0.tokens != nil })
        XCTAssertFalse(table.logLines.isEmpty)
        let result = try XCTUnwrap(TableResultModel(run: run))
        XCTAssertFalse(result.marginNotes.isEmpty)
        XCTAssertNotEqual(result.marginNotes[0].claimText, result.marginNotes[0].claimRef, "the note resolves to the original claim")
        XCTAssertEqual(Set(result.claims.map(\.mark)).count, 3)
        let receipt = TableReceipt(run: run)
        XCTAssertGreaterThan(receipt.claudeMessages, 0)
        XCTAssertGreaterThan(receipt.codexMessages, 0)
        XCTAssertGreaterThan(receipt.openRouterUSD, 0)
        XCTAssertTrue(receipt.leftMac.contains { $0.hasPrefix("OpenRouter") })
        XCTAssertTrue(table.markdown()?.contains("## Margin notes") == true)
        let rows = TableStageRow.rows(run: run, setup: run.setup)
        XCTAssertEqual(rows.map(\.status), [.done, .done, .done, .done, .done])
        XCTAssertEqual(table.runs.count, 1)
        XCTAssertEqual(table.runs.first, run)
    }

    func testConveneChecksTheOpenRouterKeyBeforeAnyPlanAndShowsTheGuidance() async throws {
        final class Asked: @unchecked Sendable { var count = 0 }
        let asked = Asked()
        var environment = TableEnvironment.fixture(delayNanos: 0)
        environment.keyProblem = { asked.count += 1; return OpenRouterKeyGuidance.message }
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root)
        library.editInputs(prompt: "How should we ship the first playable?", mode: "quick", objective: "plan")
        let table = TableController(environment: environment)
        table.tierChoice = .tier(.balanced)
        await table.suggestTable()
        XCTAssertTrue(table.setup?.allSeats.contains { $0.provider == .openrouter } == true)
        await table.convene(library: library)
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(table.error, OpenRouterKeyGuidance.message)
        XCTAssertNil(table.pendingPlan, "no plan, so nothing can be approved or called")
        XCTAssertNil(table.run)
        // A table with no OpenRouter seat never touches the Keychain.
        table.tierChoice = .tier(.private)
        await table.suggestTable()
        XCTAssertFalse(table.setup?.allSeats.contains { $0.provider == .openrouter } ?? true)
        await table.convene(library: library)
        XCTAssertEqual(asked.count, 1)
    }

    func testPreflightUsesTheLastKeyStatusTheRegistryRecorded() async throws {
        let registry = try TableFixture.makeRegistry()
        try await registry.recordKeyStatus(limitRemainingUSD: 0.10, usageMonthlyUSD: 9.5)
        var environment = TableEnvironment.fixture(delayNanos: 0)
        environment.registry = { registry }
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root)
        library.editInputs(prompt: "How should we ship the first playable?", mode: "quick", objective: "plan")
        let table = TableController(environment: environment)
        table.tierChoice = .tier(.balanced)
        await table.suggestTable()
        let warnings = table.preflight?.warnings ?? []
        XCTAssertTrue(warnings.contains { $0.contains("more than 30%") && $0.contains("$0.10") }, "\(warnings)")
    }

    func testClosedGateShowsTheSkippedStageWithItsReason() async throws {
        let (table, library, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        table.tierChoice = .tier(.fast)
        await table.suggestTable()
        await table.convene(library: library); table.approve()
        try await waitForRun(table, until: [.complete])
        let rows = TableStageRow.rows(run: table.run, setup: nil)
        guard case .skipped(let why) = rows[2].status else { return XCTFail("challenge should be skipped") }
        XCTAssertEqual(why, "tier has no challenge")
        guard case .skipped(let auditWhy) = rows[4].status else { return XCTFail("audit should be skipped") }
        XCTAssertEqual(auditWhy, "code checks only")
        XCTAssertTrue(rows[2].optional)
    }

    func testPauseThenWaitCompletes() async throws {
        let (table, library, root) = make(pause: true); defer { try? FileManager.default.removeItem(at: root) }
        await table.suggestTable()
        await table.convene(library: library); table.approve()
        try await waitForRun(table, until: [.paused])
        let paused = try XCTUnwrap(table.run)
        XCTAssertEqual(paused.state, .paused)
        let pause = try XCTUnwrap(paused.pause, "a paused run carries its pause")
        XCTAssertEqual(pause.code, "quotaOrBilling")
        XCTAssertTrue(TableSeatActivity(run: paused).failed.contains(pause.seat))
        // A subscription that paused on its limit is remembered until a later call by it succeeds.
        let provider = try XCTUnwrap(paused.setup.allSeats.first { $0.id == pause.seat }).provider
        let name = provider == .codex ? "ChatGPT" : "Claude"
        let limited = table.subscriptionLines.contains { $0.contains("usage limit was reached") }
        XCTAssertEqual(limited, provider == .claude || provider == .codex, "\(provider): \(table.subscriptionLines)")
        table.resume(choice: .wait)
        try await waitForRun(table, until: [.complete])
        XCTAssertFalse(table.subscriptionLines.contains { $0.hasPrefix(name + ":") && $0.contains("usage limit") }, "cleared after it worked again")
        let done = try XCTUnwrap(table.run)
        XCTAssertEqual(done.runID, paused.runID)
        XCTAssertNil(done.pause, "the pause is cleared once the run resumes")
        XCTAssertFalse(done.waits.isEmpty, "the wait is recorded on the receipt")
        XCTAssertNotNil(done.edit)
        XCTAssertEqual(table.runs.count, 1, "a resume continues the same record")
    }

    func testShowRunSelectsAnOlderRunReadOnlyAndNeverStartsAnything() async throws {
        let (table, library, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        await library.save()
        await table.suggestTable()
        await table.convene(library: library); table.approve()
        try await waitForRun(table, until: [.complete])
        let first = try XCTUnwrap(table.run)
        await table.convene(library: library); table.approve()
        for _ in 0..<400 where table.runs.count < 2 || table.isRunning { try await Task.sleep(nanoseconds: 25_000_000) }
        XCTAssertEqual(table.runs.count, 2)
        let second = try XCTUnwrap(table.run)
        XCTAssertNotEqual(first.runID, second.runID)
        XCTAssertFalse(table.viewingOlderRun)
        table.show(runID: first.runID)
        XCTAssertEqual(table.run?.runID, first.runID)
        XCTAssertTrue(table.viewingOlderRun)
        XCTAssertTrue(table.logLines.isEmpty)
        XCTAssertFalse(table.isRunning, "showing a run starts nothing")
        table.show(runID: UUID())
        XCTAssertEqual(table.run?.runID, first.runID, "an unknown run changes nothing")
        table.show(runID: second.runID)
        XCTAssertFalse(table.viewingOlderRun)
    }

    func testOwnerPauseStopsBeforeTheNextCallAndResumeFinishes() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root)
        library.editInputs(prompt: "How should we ship the first playable?", mode: "quick", objective: "plan")
        // 1 s per fixture call, so a call is surely in flight when the test looks: with 150 ms calls a
        // loaded Mac could starve the 10 ms poll past every call's window (DEFERRED 19, again on 2026-11-28).
        let table = TableController(environment: .fixture(delayNanos: 1_000_000_000))
        await table.suggestTable()
        await table.convene(library: library); table.approve()
        var sawRunningCall = false
        for _ in 0..<1000 {
            if table.run?.calls.contains(where: { $0.state == .running }) ?? false { sawRunningCall = true; break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(sawRunningCall, "a call must be in flight before the pause is requested")
        table.requestPause()
        XCTAssertTrue(table.pausing)
        try await waitForRun(table, until: [.paused])
        let paused = try XCTUnwrap(table.run)
        XCTAssertNil(paused.pause, "an owner pause is not a seat failure")
        XCTAssertEqual(paused.error, TableEngine.ownerPauseMessage)
        XCTAssertEqual(TableFailureText.forRun(paused)?.sentence, "You paused the table. Every finished call is kept.")
        XCTAssertFalse(table.pausing)
        XCTAssertTrue(paused.calls.allSatisfy { $0.state != .running }, "calls in flight finished and were kept")
        XCTAssertNil(paused.edit, "it stopped before the edit")
        let before = paused.calls.count
        table.resume(choice: .wait)
        try await waitForRun(table, until: [.complete])
        let done = try XCTUnwrap(table.run)
        XCTAssertEqual(done.runID, paused.runID); XCTAssertNotNil(done.edit)
        XCTAssertGreaterThan(done.calls.count, before)
        XCTAssertEqual(done.calls.prefix(before).map(\.state), paused.calls.map(\.state), "finished calls are not redone")
    }

    func testResumeStopsBeforeAnyCallWhenClaudeIsNoLongerSignedIn() async throws {
        final class SignIn: @unchecked Sendable { var active = true }
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root)
        library.editInputs(prompt: "How should we ship the first playable?", mode: "quick", objective: "plan")
        let signIn = SignIn()
        var environment = TableEnvironment.fixture(delayNanos: 1_000_000_000)
        environment.claudeDiscovery = { _ in signIn.active ? .fixture() : ClaudeDiscovery(chosen: nil, candidates: []) }
        let table = TableController(environment: environment)
        await table.suggestTable()
        try XCTSkipUnless(table.setup?.allSeats.contains { $0.provider == .claude } == true, "the fixture table seats no Claude model")
        await table.convene(library: library); table.approve()
        for _ in 0..<1000 where !(table.run?.calls.contains { $0.state == .running } ?? false) {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        table.requestPause()
        try await waitForRun(table, until: [.paused])
        let paused = try XCTUnwrap(table.run)
        signIn.active = false
        table.resume(choice: .wait)
        XCTAssertTrue(table.resumeChecking)
        for _ in 0..<500 where table.resumeChecking { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(table.isRunning, "no call starts after a failed check")
        XCTAssertEqual(table.run?.state, .paused)
        XCTAssertEqual(table.run?.calls.count, paused.calls.count)
        XCTAssertTrue(table.error?.contains("cannot take its seat again") == true || table.error?.contains("is available") == true,
                      String(describing: table.error))
        signIn.active = true
        table.resume(choice: .wait)
        try await waitForRun(table, until: [.complete])
        XCTAssertEqual(table.run?.runID, paused.runID)
    }

    func testPauseDropSeatMarksTheResultSubstituted() async throws {
        let (table, library, root) = make(pause: true); defer { try? FileManager.default.removeItem(at: root) }
        await table.suggestTable()
        await table.convene(library: library); table.approve()
        try await waitForRun(table, until: [.paused])
        XCTAssertEqual(table.run?.pause?.canDropSeat, true)
        table.resume(choice: .dropSeat)
        try await waitForRun(table, until: [.complete])
        let receipt = TableReceipt(run: table.run!)
        XCTAssertEqual(receipt.swaps.count, 1)
    }

    // MARK: Decisions

    func testConfirmTableDecisionRecordsRefAndDecisionAtPayloadV8() async throws {
        let (table, library, root) = makeReal(); defer { try? FileManager.default.removeItem(at: root) }
        await table.suggestTable()
        await table.convene(library: library); table.approve()
        try await waitForRun(table, until: [.complete])
        let run = try XCTUnwrap(table.run)
        XCTAssertFalse(table.hasDecision(in: library))
        await table.confirmDecision(library: library)
        XCTAssertNil(table.error, table.error ?? "")
        let session = library.draft
        XCTAssertEqual(session.payloadVersion, 8)
        XCTAssertEqual(session.tableRunRefs, [TableRunRef(id: run.runID, question: run.question)])
        XCTAssertEqual(session.decisions?.count, 1)
        XCTAssertEqual(session.decisions?.first?.sourceRunID, run.runID)
        XCTAssertEqual(session.decisions?.first?.question, run.question)
        XCTAssertEqual(session.decisions?.first?.choice, run.edit?.answer)
        XCTAssertTrue(table.hasDecision(in: library))
        XCTAssertFalse(library.hasUnsavedChanges)
        // A fresh library over the same workspace reads the saved v8 session and the run.
        let again = RoundtableLibrary(root: root)
        await again.open(session.id)
        XCTAssertEqual(again.draft.payloadVersion, 8)
        XCTAssertEqual(again.draft.decisions?.first?.sourceRunID, run.runID)
        let reopened = TableController(environment: .fixture(delayNanos: 0))
        await reopened.sessionChanged(library: again)
        XCTAssertEqual(reopened.run, run)
        XCTAssertTrue(reopened.hasDecision(in: again))
        XCTAssertNotNil(reopened.setup, "the saved table comes back with the session")
    }

    func testConfirmRefusesAnUnfinishedRun() async throws {
        let (table, library, root) = makeReal(); defer { try? FileManager.default.removeItem(at: root) }
        await table.confirmDecision(library: library)
        XCTAssertNotNil(table.error)
        XCTAssertNil(library.draft.decisions)
        XCTAssertNil(library.draft.tableRunRefs)
        XCTAssertEqual(library.draft.payloadVersion, 7, "Classic sessions stay at v7")
    }

    // MARK: Saved tables

    func testSavedTablesLoadBackWithTheirModeAndTier() async throws {
        let (table, library, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        await table.sessionChanged(library: library)
        table.tierChoice = .tier(.deep)
        await table.suggestTable()
        await table.saveTable("Deep one")
        table.tierChoice = .tier(.fast)
        await table.suggestTable()
        XCTAssertEqual(table.setup?.tier, .fast)
        table.loadTable("Deep one")
        XCTAssertEqual(table.setup?.tier, .deep)
        XCTAssertEqual(table.tierChoice, .tier(.deep))
        XCTAssertEqual(table.setup?.drafters.count, 4)
    }

    func testSaveToProjectWritesMarkdownUnderOutputsAndRefusesLinks() async throws {
        let (table, library, root) = makeReal(); defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try table.saveToProject(root: root), "nothing to save yet")
        await table.suggestTable()
        await table.convene(library: library); table.approve()
        try await waitForRun(table, until: [.complete])
        let file = try table.saveToProject(root: root)
        XCTAssertEqual(file.deletingLastPathComponent().lastPathComponent, "roundtable")
        XCTAssertEqual(file.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent, "outputs")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), table.markdown())
        XCTAssertEqual(try table.saveToProject(root: root), file, "saving again never overwrites or duplicates")
        // A link in place of the folder is refused.
        let elsewhere = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("elsewhere \(UUID())")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: elsewhere) }
        let linked = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("linked root \(UUID())")
        try FileManager.default.createDirectory(at: linked, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: linked) }
        try FileManager.default.createSymbolicLink(at: linked.appendingPathComponent("outputs"), withDestinationURL: elsewhere)
        XCTAssertThrowsError(try table.saveToProject(root: linked))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
    }

    // MARK: Fixture mode, approval boundary, availability

    func testFixtureModeRefusesDecisionAndSaveToProject() async throws {
        let (table, library, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertTrue(table.isFixture)
        XCTAssertNotNil(table.fixtureRefusal)
        await table.suggestTable(); await table.convene(library: library); table.approve()
        try await waitForRun(table, until: [.complete])
        await table.confirmDecision(library: library)
        XCTAssertEqual(table.error, table.fixtureRefusal)
        XCTAssertNil(library.draft.decisions, "nothing was recorded")
        XCTAssertThrowsError(try table.saveToProject(root: root))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("outputs").path))
    }

    /// Counts how often the provider boundary is built and called.
    private final class CallLedger: @unchecked Sendable {
        private let lock = NSLock()
        private var builds = 0, calls = 0
        func built() { lock.lock(); builds += 1; lock.unlock() }
        func called() { lock.lock(); calls += 1; lock.unlock() }
        var counts: (builds: Int, calls: Int) { lock.lock(); defer { lock.unlock() }; return (builds, calls) }
    }
    private struct RecordingClient: TableCalling {
        let inner: any TableCalling
        let ledger: CallLedger
        func call(_ request: TableCallRequest) async throws -> TableCallReply { ledger.called(); return try await inner.call(request) }
    }

    func testTheClientIsNeverBuiltOrCalledBeforeApprove() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root)
        library.editInputs(prompt: "How should we ship the first playable?", mode: "quick", objective: "plan")
        let ledger = CallLedger()
        var environment = TableEnvironment.fixture(delayNanos: 0)
        environment.client = { _, _ in ledger.built(); return RecordingClient(inner: TableFixture.client(pause: false, delayNanos: 0), ledger: ledger) }
        let table = TableController(environment: environment)
        await table.sessionChanged(library: library)
        await table.refreshEnvironment()
        await table.suggestTable()
        table.privateProject = true
        for _ in 0..<100 where table.setup?.tier != .private { try await Task.sleep(nanoseconds: 20_000_000) }
        table.privateProject = false
        for _ in 0..<100 where table.setup?.tier == .private { try await Task.sleep(nanoseconds: 20_000_000) }
        await table.convene(library: library)
        XCTAssertNotNil(table.pendingPlan)
        table.dismissApproval()
        table.approve()   // nothing pending: refused
        await table.convene(library: library)
        XCTAssertEqual(ledger.counts.builds, 0, "suggest, convene and dismiss never build the client")
        XCTAssertEqual(ledger.counts.calls, 0)
        table.approve()
        XCTAssertEqual(ledger.counts.builds, 1, "the client is built when the owner approves")
        try await waitForRun(table, until: [.complete])
        XCTAssertGreaterThan(ledger.counts.calls, 0)
        XCTAssertEqual(ledger.counts.builds, 1)
    }

    func testAvailabilityFailsClosedWithoutARegistryOrForAnUnknownModel() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root)
        library.editInputs(prompt: "How should we ship the first playable?", mode: "quick", objective: "plan")
        let ledger = CallLedger()
        var environment = TableEnvironment.fixture(delayNanos: 0)
        environment.registry = { throw SessionStoreError.invalid("registry offline") }
        environment.client = { _, _ in ledger.built(); return TableFixture.client(pause: false, delayNanos: 0) }
        let table = TableController(environment: environment)
        await table.refreshEnvironment()
        XCTAssertNotNil(table.error)
        table.setSeat(chair: 0, seat: TableFix.local("qwen3.5:35b", 21))
        table.setSeat(chair: 1, seat: TableFix.local("gemma4:26b", 22))
        table.setSeat(chair: 4, seat: TableFix.local("qwen3.5:35b", 23))
        XCTAssertNotNil(table.setup)
        let reason = try XCTUnwrap(table.unavailableReason(for: table.setup!.drafters[0]))
        XCTAssertTrue(reason.contains("registry"), reason)
        XCTAssertNotNil(table.problem, "no registry means no seat is available")
        await table.convene(library: library)
        XCTAssertNil(table.pendingPlan)
        XCTAssertEqual(table.error, table.problem)
        table.approve()
        XCTAssertNil(table.run)
        XCTAssertEqual(ledger.counts.builds, 0, "the live client is never built without a registry")

        // With a registry, a model it does not know is unavailable too.
        let (good, goodLibrary, goodRoot) = make(); defer { try? FileManager.default.removeItem(at: goodRoot) }
        await good.suggestTable()
        XCTAssertNil(good.problem)
        good.setSeat(chair: 2, seat: TableFix.seat(.claude, "claude-opus-9-9", 30, strength: 50, family: "imaginary"))
        let missing = try XCTUnwrap(good.problem)
        XCTAssertTrue(missing.contains("not in the registry"), missing)
        await good.convene(library: goodLibrary)
        XCTAssertNil(good.pendingPlan)
        XCTAssertEqual(good.error, missing)
    }

    // MARK: Stage-driven chairs and the editor rule

    func testEditorRuleAndChairActivityFollowTheStage() async throws {
        let (table, library, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        await table.suggestTable()
        let rule = try XCTUnwrap(table.editorRuleText, "a three-seat table picks its editor from a pool")
        XCTAssertTrue(rule.hasPrefix("Editor: strongest seat from a family other than the leading draft"), rule)
        XCTAssertTrue(table.chairLabel(4).contains(rule))
        XCTAssertEqual(TableNames.editorRule(TableFix.fast()), nil, "a fixed editor shows no pool rule")
        let setup = try XCTUnwrap(table.setup)
        let editorPool = setup.editorPool
        // Build a run mid-edit by hand: the second pool entry is the editor and is working.
        var live = TableRun(runID: UUID(), sessionID: library.draft.id, question: "q", setup: setup,
                            charter: try TablePlan(sessionID: library.draft.id, question: "q", setup: setup).charter)
        let editor = editorPool.last!
        live.editor = editor.id
        live.calls = [TableCall(index: 0, stage: .edit, seat: editor.id, provider: editor.provider, requestedModel: editor.model,
                                repair: false, state: .running, seconds: 0)]
        // The activity helpers read the run; the stored run is not live, so nothing is working.
        let idle = TableSeatActivity(run: live, live: false)
        XCTAssertTrue(idle.working.isEmpty, "a stored run has nobody working")
        let rows = TableStageRow.rows(run: live, setup: nil, live: false)
        XCTAssertEqual(rows[3].status, .failed, "an interrupted edit stage is not shown as working")
        XCTAssertEqual(TableStageRow.rows(run: live, setup: nil, live: true)[3].status, .active)
    }

    // MARK: Cancel, swap, interrupted resume

    func testCancelStopsTheRunAndReleasesTheLibrary() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root)
        library.editInputs(prompt: "How should we ship the first playable?", mode: "quick", objective: "plan")
        library.table = TableController(environment: .fixture(delayNanos: 150_000_000))   // the controller the app and quit use
        let table = library.table
        await table.suggestTable(); await table.convene(library: library); table.approve()
        XCTAssertTrue(table.isRunning)
        XCTAssertTrue(library.tableRunning)
        XCTAssertTrue(library.liveWorkPending, "a table run counts as pending work for quit and project switches")
        for _ in 0..<200 where table.run?.calls.isEmpty != false { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(table.displayState, .running)
        library.newSession()
        XCTAssertEqual(library.draft.prompt, "How should we ship the first playable?", "the session cannot be swapped during a run")
        library.cancelLive()
        await library.waitForLive()
        XCTAssertFalse(table.isRunning)
        XCTAssertFalse(library.tableRunning)
        XCTAssertFalse(library.liveWorkPending)
        let run = try XCTUnwrap(table.run)
        XCTAssertEqual(run.state, .cancelled)
        XCTAssertNil(run.edit)
        XCTAssertEqual(table.displayState, .cancelled)
        XCTAssertTrue(TableSeatActivity(run: run, live: table.isRunning).working.isEmpty)
    }

    func testSeatsCannotChangeWhileARunIsGoing() async throws {
        let root = try workspace(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root)
        library.editInputs(prompt: "How should we ship the first playable?", mode: "quick", objective: "plan")
        library.table = TableController(environment: .fixture(delayNanos: 150_000_000))
        let table = library.table
        await table.suggestTable(); await table.convene(library: library); table.approve()
        XCTAssertTrue(table.isRunning)
        let before = table.setup
        let first = try XCTUnwrap(before?.drafters.first)
        table.clearSeat(chair: 0)
        table.setLens(chair: 0, lens: nil)
        table.moveGavel(to: first.id)
        table.resetGavelToAutomatic()
        table.setSeat(chair: 0, seat: first)
        XCTAssertEqual(table.setup, before, "no seat control changes the setup during a run")
        library.cancelLive()
        await library.waitForLive()
    }

    func testSwapAfterAPauseSubstitutesTheSeatAndRecordsIt() async throws {
        let (table, library, root) = make(pause: true); defer { try? FileManager.default.removeItem(at: root) }
        await table.suggestTable(); await table.convene(library: library); table.approve()
        try await waitForRun(table, until: [.paused])
        let paused = try XCTUnwrap(table.run)
        let pause = try XCTUnwrap(paused.pause)
        let old = try XCTUnwrap(paused.setup.allSeats.first { $0.id == pause.seat })
        let offered = table.swapChoices(for: paused)
        XCTAssertFalse(offered.isEmpty)
        XCTAssertFalse(offered.contains { $0.model == old.model }, "the paused model is not offered")
        XCTAssertTrue(offered.allSatisfy(\.isAvailable))
        // A private project offers no cloud model.
        table.privateProject = true
        XCTAssertTrue(table.swapChoices(for: paused).allSatisfy { $0.provider == .ollama })
        table.privateProject = false
        XCTAssertTrue(table.swapChoices(for: paused).contains { $0.provider != .ollama })
        let replacement = try XCTUnwrap(offered.first { $0.family != old.family })
        table.resume(choice: .swap(replacement.makeSeat(lens: old.lens, perspective: old.perspective)))
        try await waitForRun(table, until: [.complete])
        let done = try XCTUnwrap(table.run)
        XCTAssertTrue(done.partiallySubstituted)
        let receipt = TableReceipt(run: done)
        XCTAssertEqual(receipt.swaps.count, 1)
        XCTAssertTrue(receipt.swaps[0].contains("swapped"), receipt.swaps[0])
        XCTAssertEqual(table.runs.count, 1)
    }

    func testAnInterruptedRunIsShownAsInterruptedAndCanBeResumed() async throws {
        let (first, library, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        await first.suggestTable(); await first.convene(library: library)
        let plan = try XCTUnwrap(first.pendingPlan)
        // A run the app never finished: stored as `running` with nobody driving it.
        var stored = TableRun(runID: plan.id, sessionID: plan.sessionID, question: plan.question, setup: plan.setup, charter: plan.charter)
        stored.state = .running
        let store = RoundtableStore(root: root)
        _ = try await store.saveTableRunPayload(runID: stored.runID, sessionID: stored.sessionID,
                                                payload: TableRoundtableService.encoder.encode(stored), expectedRevision: nil)
        let table = TableController(environment: .fixture(delayNanos: 0))
        await table.sessionChanged(library: library)
        let loaded = try XCTUnwrap(table.run)
        XCTAssertEqual(loaded.state, .running)
        XCTAssertFalse(table.isRunning)
        XCTAssertEqual(table.displayState, .interrupted)
        XCTAssertEqual(loaded.shownState, .interrupted)
        table.resume()
        XCTAssertTrue(table.isRunning || table.resumeChecking, "Resume continues an interrupted run, after its check")
        try await waitForRun(table, until: [.complete])
        XCTAssertEqual(table.run?.runID, stored.runID, "the same record continues")
        XCTAssertEqual(table.runs.count, 1)
    }

    // MARK: Session switch and the Private chip

    func testSwitchingSessionsDropsTheTableAndTheChipComesBackWithItsSession() async throws {
        let (table, library, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        table.privateProject = true
        await table.suggestTable()
        XCTAssertEqual(table.setup?.tier, .private)
        XCTAssertEqual(table.setup?.privateProject, true)
        await table.convene(library: library)
        XCTAssertNotNil(table.pendingPlan)
        let privateSession = library.draft.id
        // A different, empty session: nothing carries over.
        library.newSession()
        library.editInputs(prompt: "A different question.", mode: "quick", objective: "plan")
        await table.sessionChanged(library: library)
        XCTAssertNil(table.setup, "the other session's table is gone")
        XCTAssertFalse(table.privateProject, "the chip is per session")
        XCTAssertNil(table.run); XCTAssertNil(table.pendingPlan); XCTAssertNil(table.preflight)
        XCTAssertEqual(table.tierChoice, .auto)
        XCTAssertFalse(table.cloudLocked)
        // Back to the private session: the chip and the table return.
        await library.open(privateSession)
        await table.sessionChanged(library: library)
        XCTAssertEqual(table.setup?.tier, .private)
        XCTAssertTrue(table.privateProject)
        XCTAssertTrue(table.cloudLocked)
    }

    // MARK: Saved tables, decisions, and loud errors

    func testSavedTablesPersistInTheWorkspaceAndReloadForANewController() async throws {
        let (table, library, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        await table.sessionChanged(library: library)
        table.tierChoice = .tier(.deep)
        await table.suggestTable()
        await table.saveTable("Deep one")
        XCTAssertNil(table.error, table.error ?? "")
        XCTAssertTrue(FileManager.default.fileExists(atPath: TableSavedTables.file(root: root).path))
        let again = TableController(environment: .fixture(delayNanos: 0))
        await again.sessionChanged(library: library)
        XCTAssertEqual(again.savedTables.keys.sorted(), ["Deep one"])
        again.loadTable("Deep one")
        XCTAssertEqual(again.setup?.tier, .deep)
        // A damaged file is reported and left alone.
        try Data("not json".utf8).write(to: TableSavedTables.file(root: root))
        let broken = TableController(environment: .fixture(delayNanos: 0))
        await broken.sessionChanged(library: library)
        XCTAssertTrue(broken.error?.contains("Saved tables could not be read") == true, broken.error ?? "nil")
        XCTAssertEqual(try String(contentsOf: TableSavedTables.file(root: root), encoding: .utf8), "not json")
    }

    func testConfirmRefusesUnsavedEditsAndAChangedQuestion() async throws {
        let (table, library, root) = makeReal(); defer { try? FileManager.default.removeItem(at: root) }
        await table.suggestTable(); await table.convene(library: library); table.approve()
        try await waitForRun(table, until: [.complete])
        library.editNotes("An unsaved note")
        XCTAssertTrue(library.hasUnsavedChanges)
        await table.confirmDecision(library: library)
        XCTAssertNotNil(table.error)
        XCTAssertNil(library.draft.decisions, "unsaved edits are not saved silently with the decision")
        XCTAssertEqual(library.draft.notes, "An unsaved note", "the edit was kept")
        await library.save()
        library.editInputs(prompt: "Another question entirely.", mode: "quick", objective: "plan")
        await library.save()
        await table.confirmDecision(library: library)
        XCTAssertTrue(table.error?.contains("question changed") == true, table.error ?? "nil")
        XCTAssertNil(library.draft.decisions)
    }

    func testARefusedResumeRestoresTheShownRunAndShowsTheReason() async throws {
        let (table, library, root) = make(pause: true); defer { try? FileManager.default.removeItem(at: root) }
        await table.suggestTable(); await table.convene(library: library); table.approve()
        try await waitForRun(table, until: [.paused])
        let paused = try XCTUnwrap(table.run)
        // Damage the stored record so the service refuses the resume (it never trusts the caller's copy).
        let store = RoundtableStore(root: root)
        let rows = try await store.tableRunPayloads(sessionID: paused.sessionID)
        let row = try XCTUnwrap(rows.first { $0.runID == paused.runID })
        _ = try await store.saveTableRunPayload(runID: paused.runID, sessionID: paused.sessionID, payload: Data("{\"bad\":1}".utf8), expectedRevision: row.revision)
        table.resume(choice: .wait)
        for _ in 0..<400 where table.error == nil { try await Task.sleep(nanoseconds: 25_000_000) }
        await table.waitForRun()
        XCTAssertFalse(table.isRunning)
        XCTAssertEqual(table.run?.runID, paused.runID)
        XCTAssertEqual(table.run?.state, .paused, "no .running placeholder is left behind")
        XCTAssertTrue(table.error?.contains("could not be read") == true, table.error ?? "nil")
        XCTAssertTrue(TableFailureText.forMessage(table.error ?? "").action.contains("new session"))
    }

    func testAnUnreadableSavedSetupIsReportedNotSwallowed() async throws {
        let (table, library, root) = make(); defer { try? FileManager.default.removeItem(at: root) }
        await table.suggestTable(); await table.convene(library: library)
        try await RoundtableStore(root: root).saveTableSetupPayload(sessionID: library.draft.id, payload: Data("{\"bad\":true}".utf8))
        let reopened = TableController(environment: .fixture(delayNanos: 0))
        await reopened.sessionChanged(library: library)
        XCTAssertNil(reopened.setup)
        XCTAssertTrue(reopened.error?.contains("could not be read") == true, reopened.error ?? "nil")
    }

    func testMarkdownExportDropsModelImageLinks() async throws {
        let (table, library, root) = makeReal(); defer { try? FileManager.default.removeItem(at: root) }
        await table.suggestTable(); await table.convene(library: library); table.approve()
        try await waitForRun(table, until: [.complete])
        XCTAssertFalse(try XCTUnwrap(table.markdown()).contains("!["))
        XCTAssertEqual(TableSafeText.stripImages("Before ![chart](https://img.example/a.png) after"), "Before [image removed: chart] after")
        XCTAssertEqual(TableSafeText.stripImages("<img src=\"https://x.example/p.png\" alt=\"p\">"), "[image removed]")
        XCTAssertEqual(TableSafeText.stripImages("A [link](https://example.org) stays."), "A [link](https://example.org) stays.")
    }

    func testSafeTextStripsLinksAndImagesAndShowsTheAddress() {
        let out = TableSafeText.render("See [the docs](https://example.org/docs) and ![tracker](https://tracker.example/p.png) and **bold**.")
        XCTAssertTrue(out.runs.allSatisfy { $0.link == nil && $0.imageURL == nil }, "nothing is clickable or loadable")
        let text = String(out.characters)
        XCTAssertTrue(text.contains("the docs (https://example.org/docs)"), text)
        XCTAssertFalse(text.contains("tracker.example"), "an image address is not shown or loaded")
        XCTAssertTrue(text.contains("bold"))
        XCTAssertFalse(text.contains("**"))
    }
}
