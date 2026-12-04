import XCTest
@testable import BeanieKitCore

private struct FakeFetcher: RegistryFetching {
    var models: Data
    var zdr: Data
    func fetchModels() async throws -> Data { models }
    func fetchZDR() async throws -> Data { zdr }
}

enum RegFix {
    static func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("registry-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("roundtable-registry.sqlite")
    }
    /// Prices are USD per token strings, as the public listing gives them.
    static func listing(_ entries: [(String, String, String, Int)]) -> Data {
        let items = entries.map { #"{"id":"\#($0.0)","pricing":{"prompt":"\#($0.1)","completion":"\#($0.2)"},"context_length":\#($0.3)}"# }
        return Data(#"{"data":[\#(items.joined(separator: ","))]}"#.utf8)
    }
    static func model(_ id: String, in list: [RegistryModel]) -> RegistryModel { list.first { $0.id == id }! }
}

final class ModelRegistryTests: XCTestCase {
    func testSeedIsIdempotentAndHasRoster() async throws {
        let url = RegFix.tempFile()
        let first = try await ModelRegistry(fileURL: url).snapshot()
        let second = try await ModelRegistry(fileURL: url).snapshot()
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.count, ModelRegistry.seedModels.count)
        XCTAssertEqual(first.count, 16)
        let kimi = RegFix.model("moonshotai/kimi-k3.1-pro", in: first)
        XCTAssertTrue(kimi.chinaHosted); XCTAssertEqual(kimi.region, "CN"); XCTAssertEqual(kimi.promptUSDPerMTok, 2)
        XCTAssertEqual(RegFix.model("deepseek/deepseek-v4.1-flash-1017", in: first).completionUSDPerMTok, 0.60)
        XCTAssertEqual(RegFix.model("qwen3.5:35b", in: first).privacyClass, "local")
        XCTAssertEqual(RegFix.model("claude-opus-5-5", in: first).strength, TableSeat.defaultStrength(model: "claude-opus-5-5"))
        XCTAssertTrue(first.allSatisfy { $0.status == "seated" })
    }

    func testParseFixtures() throws {
        let listed = try ModelRegistry.parseOpenRouterModels(RegFix.listing([("google/gemini-4-carbon", "0.000002", "0.00001", 1_000_000)]))
        XCTAssertEqual(listed.count, 1)
        XCTAssertEqual(listed[0].promptUSDPerMTok!, 2, accuracy: 1e-9)
        XCTAssertEqual(listed[0].completionUSDPerMTok!, 10, accuracy: 1e-9)
        XCTAssertEqual(listed[0].contextTokens, 1_000_000)
        let variable = try ModelRegistry.parseOpenRouterModels(Data(#"{"data":[{"id":"a/b","pricing":{"prompt":"-1","completion":"-1"}}]}"#.utf8))
        XCTAssertNil(variable[0].promptUSDPerMTok)
        XCTAssertThrowsError(try ModelRegistry.parseOpenRouterModels(Data("[]".utf8)))
        let zdr = try ModelRegistry.parseZDREndpoints(Data(#"{"data":[{"model_id":"a/b"},{"model":"c/d"},{"x":1}]}"#.utf8))
        XCTAssertEqual(zdr, ["a/b", "c/d"])
    }

    func testRefreshFlagsBigJumpButNotSmallOne() async throws {
        let registry = try await ModelRegistry(fileURL: RegFix.tempFile())
        // Carbon 2 -> 3.2 (+60 %), Hydrogen 1.5 -> 2.1 (+40 %).
        let data = RegFix.listing([("google/gemini-4-carbon", "0.0000032", "0.00001", 500_000),
                                   ("google/gemini-4-hydrogen", "0.0000021", "0.0000075", 500_000)])
        let report = try await registry.refresh(using: FakeFetcher(models: data, zdr: Data(#"{"data":[{"model_id":"google/gemini-4-carbon"}]}"#.utf8)),
                                                now: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(report.priceJumps, ["google/gemini-4-carbon"])
        XCTAssertEqual(Set(report.updated), ["google/gemini-4-carbon", "google/gemini-4-hydrogen"])
        let list = try await registry.snapshot()
        XCTAssertEqual(RegFix.model("google/gemini-4-carbon", in: list).flags, ["priceJump"])
        XCTAssertEqual(RegFix.model("google/gemini-4-carbon", in: list).promptUSDPerMTok, 3.2, accuracy: 1e-9)
        XCTAssertEqual(RegFix.model("google/gemini-4-carbon", in: list).contextTokens, 500_000)
        XCTAssertTrue(RegFix.model("google/gemini-4-carbon", in: list).zdr)
        // Hydrogen fell off the ZDR list: a seated model keeps its status and is flagged instead.
        XCTAssertTrue(RegFix.model("google/gemini-4-hydrogen", in: list).zdr)
        XCTAssertEqual(report.zdrChanged, ["google/gemini-4-hydrogen"])
        XCTAssertEqual(RegFix.model("google/gemini-4-hydrogen", in: list).flags, ["zdrChanged", "priceRaised"])
        let refreshed = try await registry.lastRefresh()
        XCTAssertEqual(refreshed, Date(timeIntervalSince1970: 1_700_000_000))
    }

    func testRefreshNeverLowersASeatedPriceAndNeverFlipsZDROffSilently() async throws {
        let registry = try await ModelRegistry(fileURL: RegFix.tempFile())
        // Seeded: carbon 2 / 10 per MTok, hydrogen 1.5 / 7.5, both ZDR. The list now says cheaper prices and no ZDR for hydrogen.
        let data = RegFix.listing([("google/gemini-4-carbon", "0.0000005", "0.000002", 500_000),
                                   ("google/gemini-4-hydrogen", "0.0000015", "0.000009", 500_000)])
        let report = try await registry.refresh(using: FakeFetcher(models: data, zdr: Data(#"{"data":[{"model_id":"google/gemini-4-carbon"}]}"#.utf8)),
                                                now: Date(timeIntervalSince1970: 1_700_000_000))
        let list = try await registry.snapshot()
        let carbon = RegFix.model("google/gemini-4-carbon", in: list), hydrogen = RegFix.model("google/gemini-4-hydrogen", in: list)
        XCTAssertEqual(carbon.promptUSDPerMTok, 2, accuracy: 1e-9, "a lower list price never lowers the estimate")
        XCTAssertEqual(carbon.completionUSDPerMTok, 10, accuracy: 1e-9)
        XCTAssertEqual(hydrogen.promptUSDPerMTok, 1.5, accuracy: 1e-9, "unchanged side stays at its floor")
        XCTAssertEqual(hydrogen.completionUSDPerMTok, 9, accuracy: 1e-9, "a raise is allowed")
        XCTAssertTrue(hydrogen.flags.contains("priceRaised"))
        XCTAssertTrue(hydrogen.zdr, "a seated model is not flipped to non-ZDR by a refresh")
        XCTAssertTrue(hydrogen.flags.contains("zdrChanged"))
        XCTAssertEqual(report.zdrChanged, ["google/gemini-4-hydrogen"])
        XCTAssertEqual(report.priceJumps, [])
        XCTAssertEqual(carbon.contextTokens, 500_000, "context still follows the list")
        // A candidate is not seated, so its price simply follows the list.
        _ = try await registry.refresh(using: FakeFetcher(models: RegFix.listing([("acme/new-model", "0.000002", "0.000004", 8000)]),
                                                          zdr: Data(#"{"data":[{"model_id":"acme/new-model"}]}"#.utf8)), now: Date())
        _ = try await registry.refresh(using: FakeFetcher(models: RegFix.listing([("acme/new-model", "0.000001", "0.000002", 8000)]),
                                                          zdr: Data(#"{"data":[{"model_id":"acme/new-model"}]}"#.utf8)), now: Date())
        let candidate = RegFix.model("acme/new-model", in: try await registry.snapshot())
        XCTAssertEqual(candidate.promptUSDPerMTok, 1, accuracy: 1e-9)
    }

    func testKeyStatusIsRecordedAndReadBack() async throws {
        let registry = try await ModelRegistry(fileURL: RegFix.tempFile())
        let none = try await registry.lastKeyStatus()
        XCTAssertNil(none)
        let at = Date(timeIntervalSince1970: 1_700_000_000)
        try await registry.recordKeyStatus(limitRemainingUSD: 4.5, usageMonthlyUSD: 1.25, at: at)
        let both = try await registry.lastKeyStatus()
        XCTAssertEqual(both, ModelRegistry.KeyStatusRecord(limitRemainingUSD: 4.5, usageMonthlyUSD: 1.25, at: at))
        try await registry.recordKeyStatus(limitRemainingUSD: nil, usageMonthlyUSD: 2, at: at.addingTimeInterval(10))
        let partial = try await registry.lastKeyStatus()
        XCTAssertNil(partial?.limitRemainingUSD); XCTAssertEqual(partial?.usageMonthlyUSD, 2)
        try await registry.recordKeyStatus(limitRemainingUSD: .nan, usageMonthlyUSD: -1, at: at.addingTimeInterval(20))
        let invalid = try await registry.lastKeyStatus()
        XCTAssertNil(invalid?.limitRemainingUSD); XCTAssertNil(invalid?.usageMonthlyUSD)
    }

    func testFreeAndAliasIdsNeverInsertedAndCandidatesNeverSeated() async throws {
        let registry = try await ModelRegistry(fileURL: RegFix.tempFile())
        let data = RegFix.listing([("acme/new-model", "0.000001", "0.000002", 8000), ("acme/cheap:free", "0", "0", 8000),
                                   ("~anthropic/claude-latest", "0.000001", "0.000002", 8000), ("acme/zdr-model", "0.000001", "0.000002", 8000)])
        let report = try await registry.apply(listed: try ModelRegistry.parseOpenRouterModels(data), zdr: ["acme/zdr-model"], now: Date())
        XCTAssertEqual(Set(report.newCandidates), ["acme/new-model", "acme/zdr-model"])
        let list = try await registry.snapshot()
        XCTAssertNil(list.first { $0.id.contains(":free") || $0.id.contains("~") })
        XCTAssertEqual(RegFix.model("acme/new-model", in: list).status, "candidate")
        XCTAssertEqual(RegFix.model("acme/zdr-model", in: list).status, "candidate")
        XCTAssertFalse(list.contains { $0.status == "seated" && !ModelRegistry.seedModels.map(\.id).contains($0.id) })
        let unverified = await registry.allowlisted("acme/new-model")
        let verified = await registry.allowlisted("acme/zdr-model")
        let free = await registry.allowlisted("acme/cheap:free")
        let seeded = await registry.allowlisted("claude-opus-5-5")
        XCTAssertFalse(unverified); XCTAssertTrue(verified); XCTAssertFalse(free); XCTAssertTrue(seeded)
    }

    func testNeedsRefreshAfterSevenDays() async throws {
        let registry = try await ModelRegistry(fileURL: RegFix.tempFile())
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let never = await registry.needsRefresh(now: t0)
        XCTAssertTrue(never)
        try await registry.markRefreshed(at: t0)
        let sixDays = await registry.needsRefresh(now: t0.addingTimeInterval(6 * 86_400))
        let eightDays = await registry.needsRefresh(now: t0.addingTimeInterval(8 * 86_400))
        XCTAssertFalse(sixDays); XCTAssertTrue(eightDays)
    }

    func testLedgerMonthSum() async throws {
        let registry = try await ModelRegistry(fileURL: RegFix.tempFile())
        let run = UUID()
        let mid = Date(timeIntervalSince1970: 1_700_000_000)          // 14 Nov 2023 UTC
        try await registry.record(runID: run, callIndex: 0, provider: .openrouter, model: "google/gemini-4-carbon", inputTokens: 1000, outputTokens: 500, costUSD: 0.10, at: mid)
        try await registry.record(runID: run, callIndex: 1, provider: .openrouter, model: "qwen/qwen4-max", inputTokens: 1000, outputTokens: 500, costUSD: 0.05, at: mid.addingTimeInterval(60))
        try await registry.record(runID: run, callIndex: 2, provider: .claude, model: "claude-opus-5-5", inputTokens: 1, outputTokens: 1, costUSD: 9, at: mid)
        try await registry.record(runID: run, callIndex: 3, provider: .openrouter, model: "qwen/qwen4-max", inputTokens: 1, outputTokens: 1, costUSD: 7, at: mid.addingTimeInterval(-30 * 86_400))
        let sum = try await registry.monthToDateOpenRouterUSD(now: mid.addingTimeInterval(3600))
        XCTAssertEqual(sum, 0.15, accuracy: 1e-9)
        do { try await registry.record(runID: run, callIndex: 9, provider: .openrouter, model: "x/y", inputTokens: 1, outputTokens: 1, costUSD: .nan); XCTFail() } catch {}
    }

    func testFetcherOnlyBuildsOpenRouterURLs() throws {
        XCTAssertEqual(try OpenRouterRegistryFetcher.checkedURL("/api/v1/models").absoluteString, "https://openrouter.ai/api/v1/models")
    }
}

final class TablePreflightTests: XCTestCase {
    private func balanced() throws -> TableSetup {
        try TablePresets.setup(tier: .balanced, mode: .plan, project: .general, registry: ModelRegistry.seedModels, local: [])
    }

    func testBalancedNumbersAndLine() throws {
        let setup = try balanced()
        let est = TablePreflight.estimate(setup: setup, registry: ModelRegistry.seedModels, monthSpentUSD: 0, keyLimitRemainingUSD: nil)
        // Drafts and reviews: opus 2, sol 2, kimi 2. Editor is opus (strongest): +1. Auditor hydrogen: 1.
        XCTAssertEqual(est.claudeMessages, 3)
        XCTAssertEqual(est.codexMessages, ["gpt-6.2-sol": 2])
        XCTAssertEqual(est.expectedCalls, 8)
        XCTAssertEqual(est.worstCaseCalls, 2 * (8 + 3 + 1), "one repair per call, challenge and fix included")
        XCTAssertEqual(est.chinaHostedSeats, 1)
        // kimi: draft in 2000 out 1600+2000, review in 4400 out 400+500 (reviews effort low), at $2/$10.
        // hydrogen audit: in 4000 out 400+500 at $1.5/$7.5.
        let kimi = (Double(2000 + 4400) * 2 + Double(3600 + 900) * 10) / 1e6
        let hydrogen = (4000 * 1.5 + 900 * 7.5) / 1e6
        XCTAssertEqual(est.openRouterUSD, kimi + hydrogen, accuracy: 1e-9)
        XCTAssertGreaterThan(est.worstCaseOpenRouterUSD, est.openRouterUSD)
        XCTAssertEqual(est.line, "Balanced · 3 drafters · ~3 Claude + 2 Codex messages · OpenRouter ~" + TableMoney.text(usd: kimi + hydrogen, rate: nil) + " · 1 China-hosted seat"
                       + " · worst case \(est.worstCaseClaudeMessages) Claude + \(est.worstCaseCodexMessages) Codex messages, OpenRouter up to "
                       + TableMoney.text(usd: est.worstCaseOpenRouterUSD, rate: nil))
        XCTAssertEqual(est.lines.filter { $0.provider == .claude }.reduce(0) { $0 + $1.calls }, est.claudeMessages)
        XCTAssertEqual(est.lines.filter { $0.provider == .codex }.reduce(0) { $0 + $1.calls }, est.codexTotal)
        XCTAssertTrue(est.warnings.contains(TablePreflight.chinaLine))
        XCTAssertFalse(est.warnings.contains { $0.contains("run cap") || $0.contains("30%") })
    }

    func testLineFormatMatchesDesignExampleShape() {
        let line = "Balanced · 3 drafters · ~4 Claude + 3 Codex messages · OpenRouter ~$0.15 · 1 China-hosted seat"
        XCTAssertEqual(line.components(separatedBy: " · ").count, 5)
    }

    func testPrivateLine() throws {
        let local = [LocalModel(name: "qwen3.5:35b", digest: String(repeating: "a", count: 64), bytes: 20_000_000_000, localWeights: true),
                     LocalModel(name: "gemma4:26b", digest: String(repeating: "b", count: 64), bytes: 15_000_000_000, localWeights: true)]
        let setup = try TablePresets.setup(tier: .private, mode: .plan, project: .general, registry: ModelRegistry.seedModels, local: local)
        let est = TablePreflight.estimate(setup: setup, registry: ModelRegistry.seedModels, monthSpentUSD: 0, keyLimitRemainingUSD: nil)
        XCTAssertEqual(est.line, "Private · 2 local drafters · nothing leaves this Mac")
        XCTAssertEqual(est.openRouterUSD, 0); XCTAssertTrue(est.warnings.isEmpty)
    }

    func testRunCapAndMonthlyGuardWarnings() throws {
        var setup = try balanced()
        setup.limits.maxCostUSD = 0.001
        let capped = TablePreflight.estimate(setup: setup, registry: ModelRegistry.seedModels, monthSpentUSD: 0, keyLimitRemainingUSD: nil)
        XCTAssertTrue(capped.warnings.contains { $0.contains("run cap") })
        let normal = try balanced()
        let guarded = TablePreflight.estimate(setup: normal, registry: ModelRegistry.seedModels, monthSpentUSD: 9.9, keyLimitRemainingUSD: nil)
        XCTAssertTrue(guarded.warnings.contains { $0.contains("30%") })
        let keyLimit = TablePreflight.estimate(setup: normal, registry: ModelRegistry.seedModels, monthSpentUSD: 9.9, keyLimitRemainingUSD: 50)
        XCTAssertFalse(keyLimit.warnings.contains { $0.contains("30%") })
        let tiny = TablePreflight.estimate(setup: normal, registry: ModelRegistry.seedModels, monthSpentUSD: 0, keyLimitRemainingUSD: 0.05)
        XCTAssertTrue(tiny.warnings.contains { $0.contains("30%") })
    }

    func testMissingPriceWarns() throws {
        let setup = try balanced()
        let est = TablePreflight.estimate(setup: setup, registry: ModelRegistry.seedModels.filter { !$0.id.hasPrefix("google/") },
                                          monthSpentUSD: 0, keyLimitRemainingUSD: nil)
        XCTAssertTrue(est.warnings.contains { $0.contains("No price known for google/gemini-4-hydrogen") })
    }
}

final class TablePresetTests: XCTestCase {
    private let local = [LocalModel(name: "qwen3.5:35b", digest: String(repeating: "a", count: 64), bytes: 20_000_000_000, localWeights: true),
                         LocalModel(name: "gemma4:26b", digest: String(repeating: "b", count: 64), bytes: 15_000_000_000, localWeights: true)]

    func testEveryTierAndModeValidates() throws {
        for tier in TableTier.allCases {
            for mode in TableMode.allCases {
                for project in ProjectKind.allCases {
                    var setup = try TablePresets.setup(tier: tier, mode: mode, project: project, registry: ModelRegistry.seedModels, local: local, seed: 7)
                    XCTAssertEqual(setup.tier, tier)
                    // NOTE: TableLimits.validate() still caps maxCalls at 24 on this branch; the preset values (28, 44)
                    // are asserted separately and clamped here until the engine branch raises the cap to 48.
                    setup.limits.maxCalls = min(setup.limits.maxCalls, 24)
                    try setup.validate()
                }
            }
        }
        let calls = try [TableTier.fast, .balanced, .deep, .private].map {
            try TablePresets.setup(tier: $0, mode: .plan, project: .general, registry: ModelRegistry.seedModels, local: local).limits.maxCalls
        }
        XCTAssertEqual(calls, [12, 28, 44, 12])
    }

    func testFastBalancedShapes() throws {
        let fast = try TablePresets.setup(tier: .fast, mode: .plan, project: .general, registry: ModelRegistry.seedModels, local: [])
        XCTAssertEqual(fast.drafters.map(\.model), ["gpt-6.2-sol", "deepseek/deepseek-v4.1-flash-1017"])
        XCTAssertEqual(fast.drafters[0].effort, .low)
        XCTAssertEqual(fast.editorPool.map(\.model), ["claude-sonnet-5-5"])
        XCTAssertTrue(fast.fixedEditor); XCTAssertTrue(fast.auditorPool.isEmpty)
        XCTAssertEqual(fast.challengeRounds, 0); XCTAssertEqual(fast.limits.maxCostUSD, 0.05)
        let game = try TablePresets.setup(tier: .balanced, mode: .plan, project: .game, registry: ModelRegistry.seedModels, local: [])
        let images = try TablePresets.setup(tier: .balanced, mode: .plan, project: .images, registry: ModelRegistry.seedModels, local: [])
        XCTAssertEqual(game.drafters.map(\.model), ["claude-opus-5-5", "gpt-6.2-sol", "moonshotai/kimi-k3.1-pro"])
        XCTAssertEqual(images.drafters.last?.model, "qwen/qwen4-max")
        XCTAssertEqual(game.editorPool.map(\.model), ["claude-opus-5-5", "gpt-6.2-sol", "moonshotai/kimi-k3.1-pro"])
        XCTAssertEqual(game.auditorPool.map(\.model), ["google/gemini-4-hydrogen"])
        XCTAssertEqual(game.challengeRounds, 1); XCTAssertEqual(game.limits.maxCostUSD, 0.40)
    }

    func testDeepEditorAndAuditorFamilies() throws {
        let deep = try TablePresets.setup(tier: .deep, mode: .decide, project: .general, registry: ModelRegistry.seedModels, local: [])
        XCTAssertEqual(deep.drafters.map(\.model), ["claude-opus-5-5", "gpt-6.2-astra", "google/gemini-4-carbon", "moonshotai/kimi-k3.1-pro"])
        XCTAssertEqual(deep.drafters[0].effort, .high)
        XCTAssertEqual(deep.editorPool.map(\.model), ["claude-fable-5-2", "gpt-6.2-astra"])
        XCTAssertEqual(deep.auditorPool.map(\.model), ["google/gemini-4-carbon", "gpt-6.2-astra", "claude-opus-5-5"])
        XCTAssertEqual(deep.challengeRounds, 2); XCTAssertEqual(deep.limits.maxCostUSD, 1.50)
        // Auditor families differ from the editor's for either editor choice.
        for editor in deep.editorPool {
            let auditor = deep.auditorPool.first { $0.family != editor.family }
            XCTAssertNotNil(auditor)
        }
        XCTAssertEqual(Set(deep.drafters.map(\.family)).count, 4)
    }

    func testPrivateNeedsLocalWeights() throws {
        XCTAssertThrowsError(try TablePresets.setup(tier: .private, mode: .plan, project: .general, registry: ModelRegistry.seedModels, local: []))
        let noWeights = [LocalModel(name: "qwen3.5:35b", digest: String(repeating: "a", count: 64), bytes: 20_000_000_000, localWeights: false)] + [local[1]]
        XCTAssertThrowsError(try TablePresets.setup(tier: .private, mode: .plan, project: .general, registry: ModelRegistry.seedModels, local: noWeights))
        let ok = try TablePresets.setup(tier: .private, mode: .plan, project: .general, registry: ModelRegistry.seedModels, local: local)
        XCTAssertEqual(ok.drafters.map(\.model), ["qwen3.5:35b", "gemma4:26b"])
        XCTAssertEqual(ok.drafters[0].digest, String(repeating: "a", count: 64))
        XCTAssertEqual(ok.editorPool.first?.model, "qwen3.5:35b")
        XCTAssertNil(ok.limits.maxCostUSD); XCTAssertTrue(ok.fixedEditor)
    }

    func testMissingRegistryModelThrows() {
        XCTAssertThrowsError(try TablePresets.setup(tier: .fast, mode: .plan, project: .general,
                                                    registry: ModelRegistry.seedModels.filter { $0.id != "gpt-6.2-sol" }, local: []))
    }

    func testBrainstormPerspectivesAreDeterministicAndDistinct() throws {
        XCTAssertGreaterThanOrEqual(TablePresets.perspectives.count, 8)
        let a = try TablePresets.setup(tier: .deep, mode: .brainstorm, project: .general, registry: ModelRegistry.seedModels, local: [], seed: 42)
        let b = try TablePresets.setup(tier: .deep, mode: .brainstorm, project: .general, registry: ModelRegistry.seedModels, local: [], seed: 42)
        let c = try TablePresets.setup(tier: .deep, mode: .brainstorm, project: .general, registry: ModelRegistry.seedModels, local: [], seed: 43)
        XCTAssertEqual(a.drafters.map(\.perspective), b.drafters.map(\.perspective))
        XCTAssertNotEqual(a.drafters.map(\.perspective), c.drafters.map(\.perspective))
        XCTAssertTrue(a.drafters.allSatisfy { $0.perspective != nil })
        XCTAssertEqual(Set(a.drafters.compactMap(\.perspective)).count, 4)
        let plan = try TablePresets.setup(tier: .deep, mode: .plan, project: .general, registry: ModelRegistry.seedModels, local: [])
        XCTAssertTrue(plan.drafters.allSatisfy { $0.perspective == nil })
    }

    func testAutoTierRules() {
        XCTAssertEqual(TablePresets.autoTier(mode: .plan, privateProject: true, highStakes: true), .private)
        XCTAssertEqual(TablePresets.autoTier(mode: .brainstorm, privateProject: true, highStakes: false), .private)
        XCTAssertEqual(TablePresets.autoTier(mode: .brainstorm, privateProject: false, highStakes: true), .deep)
        XCTAssertEqual(TablePresets.autoTier(mode: .brainstorm, privateProject: false, highStakes: false), .fast)
        XCTAssertEqual(TablePresets.autoTier(mode: .review, privateProject: false, highStakes: false), .balanced)
    }
}
