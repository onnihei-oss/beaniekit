import XCTest
@testable import BeanieKitCore

/// The preflight must not understate the worst case: repairs, challenge and fix calls count against the cap, the
/// guard and the message figures; an audit that the engine skips is not priced as expected.
final class TablePreflightWorstCaseTests: XCTestCase {
    private func model(_ id: String, prompt: Double = 1, completion: Double = 1) -> RegistryModel {
        RegistryModel(id: id, provider: .openrouter, family: "x", region: "us", privacyClass: "noTraining", strength: 5,
                      promptUSDPerMTok: prompt, completionUSDPerMTok: completion, contextTokens: 100_000, zdr: true,
                      chinaHosted: false, status: "seated")
    }
    private let seated = ModelRegistry.seedModels

    func testWorstCaseCallsMatchThePlanFormula() {
        let setup = TableFix.balanced(rounds: 2)
        let est = TablePreflight.estimate(setup: setup, registry: seated, monthSpentUSD: 0, keyLimitRemainingUSD: nil)
        XCTAssertEqual(est.worstCaseCalls, 2 * (3 + 3 + 2 * 3 + 1 + 1 + 1))
        // Claude and Codex worst-case messages include challenge, fix and repairs, so they are never below the expected ones.
        XCTAssertGreaterThan(est.worstCaseClaudeMessages, est.claudeMessages)
        XCTAssertGreaterThan(est.worstCaseCodexMessages, est.codexTotal)
        XCTAssertTrue(est.line.contains("worst case \(est.worstCaseClaudeMessages) Claude + \(est.worstCaseCodexMessages) Codex messages"), est.line)
    }

    func testNoOtherFamilyAuditorSkipsExpectedAuditButKeepsItInTheWorstCase() {
        var setup = TableFix.balanced(rounds: 1)
        setup.auditorPool = [TableFix.sonnet]          // same family as the editor (Claude)
        setup.editorPool = [TableFix.fable]
        let est = TablePreflight.estimate(setup: setup, registry: seated, monthSpentUSD: 0, keyLimitRemainingUSD: nil)
        XCTAssertEqual(est.expectedCalls, 3 + 3 + 1, "no audit call: the engine says 'code checks only'")
        XCTAssertFalse(est.lines.contains { $0.model == TableFix.sonnet.model })
        XCTAssertEqual(est.worstCaseCalls, 2 * (3 + 3 + 3 + 1 + 1 + 1), "the plan still counts a possible audit")
    }

    func testWorstCaseOverTheRunCapWarnsEvenWhenTheExpectedCostIsUnder() {
        var setup = TableFix.balanced(rounds: 2)
        let base = TablePreflight.estimate(setup: setup, registry: seated, monthSpentUSD: 0, keyLimitRemainingUSD: nil)
        XCTAssertGreaterThan(base.worstCaseOpenRouterUSD, base.openRouterUSD)
        setup.limits.maxCostUSD = (base.openRouterUSD + base.worstCaseOpenRouterUSD) / 2
        let est = TablePreflight.estimate(setup: setup, registry: seated, monthSpentUSD: 0, keyLimitRemainingUSD: nil)
        XCTAssertTrue(est.warnings.contains { $0.contains("Worst case") && $0.contains("run cap") }, "\(est.warnings)")
        XCTAssertFalse(est.warnings.contains { $0.hasPrefix("Estimated OpenRouter cost") })
        // The 30% guard uses the worst case too.
        let remaining = (base.openRouterUSD + base.worstCaseOpenRouterUSD) / 2 / 0.30
        let guarded = TablePreflight.estimate(setup: TableFix.balanced(rounds: 2), registry: seated, monthSpentUSD: 0, keyLimitRemainingUSD: remaining)
        XCTAssertTrue(guarded.warnings.contains { $0.contains("worst case") && $0.contains("30%") }, "\(guarded.warnings)")
        XCTAssertFalse(guarded.warnings.contains { $0.hasPrefix("This run") })
    }

    func testNoContextFixInputCarriesTheFindingsAndEveryCallMayRepair() {
        var setup = TableFix.fast()
        setup.drafters = [TableFix.opus, TableFix.sol]
        setup.editorPool = [TableFix.kimi]; setup.auditorPool = []; setup.challengeRounds = 0
        let est = TablePreflight.estimate(setup: setup, registry: [model(TableFix.kimi.model, prompt: 1, completion: 0)],
                                          monthSpentUSD: 0, keyLimitRemainingUSD: nil)
        let n = 2
        let findings = TableCodeContext.tokens(bytes: TablePlan.findingsBytes(hasContext: false))
        let editInput = n * 2_200 + n * 500, fixInput = editInput + findings
        XCTAssertEqual(est.openRouterUSD, Double(editInput) / 1e6, accuracy: 1e-12)
        XCTAssertEqual(est.worstCaseOpenRouterUSD, 2 * Double(editInput + fixInput) / 1e6, accuracy: 1e-12)
    }

    func testSameModelIdUnderTwoProvidersStaysTwoLines() {
        let setup = TableSetup(mode: .plan, tier: .balanced, drafters: [TableFix.seat(.claude, "shared-model", 31), TableFix.seat(.codex, "shared-model", 32)],
                               editorPool: [TableFix.seat(.claude, "shared-model", 33)], fixedEditor: true, limits: TableLimits(maxCalls: 24))
        let est = TablePreflight.estimate(setup: setup, registry: [], monthSpentUSD: 0, keyLimitRemainingUSD: nil)
        XCTAssertEqual(est.lines.count, 2)
        XCTAssertEqual(est.claudeMessages, 3)
        XCTAssertEqual(est.codexMessages, ["shared-model": 2])
    }

    func testUnpricedSeatIsInTheWarningAndTheSummary() {
        let est = TablePreflight.estimate(setup: TableFix.fast(), registry: [], monthSpentUSD: 0, keyLimitRemainingUSD: nil)
        XCTAssertEqual(est.unpricedSeats, 1)
        XCTAssertTrue(est.warnings.contains { $0.contains("No price known for deepseek/deepseek-v4.1-flash") && $0.contains("run cap") })
        XCTAssertTrue(est.line.contains("no price for 1 seat"), est.line)
    }
}
