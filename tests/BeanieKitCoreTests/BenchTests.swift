import XCTest
@testable import BeanieKitCore

/// No network: pages come from a dictionary.
private struct FakeFetcher: BenchFetching {
    var pages: [String: BenchFetchResult]
    func fetch(_ url: URL) async -> BenchFetchResult { pages[url.absoluteString] ?? BenchFetchResult(status: 404) }
}

private actor Lines {
    var items: [String] = []
    func add(_ line: String) { items.append(line) }
}

final class BenchTests: XCTestCase {
    private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    // MARK: Tasks and arms files

    func testLoadsAll24RepoTasks() throws {
        let tasks = try BenchTask.load(folder: repo.appendingPathComponent("roundtable/benchmark/tasks"))
        XCTAssertEqual(tasks.count, 24)
        XCTAssertEqual(tasks.first?.id, "T01"); XCTAssertEqual(tasks.last?.id, "T24")
        let t06 = try XCTUnwrap(tasks.first { $0.id == "T06" })
        XCTAssertEqual(t06.mode, .review); XCTAssertTrue(t06.pilot); XCTAssertFalse(t06.runTwice)
        XCTAssertEqual(t06.plantedFlaws.count, 3)
        XCTAssertEqual(t06.constraints.map(\.check.kind), [.maxWords], "a constraint must not leak a planted flaw")
        XCTAssertEqual(t06.constraints[0].check.value, "700")
        XCTAssertTrue(t06.question.contains("Must: stay under 700 words"))
        XCTAssertEqual(tasks.filter(\.pilot).map(\.id), ["T02", "T06", "T09", "T13", "T19", "T21"])
        XCTAssertEqual(tasks.filter(\.runTwice).count, 8)
        XCTAssertEqual(tasks.first { $0.id == "T13" }?.checkable.count, 3)
        // The charter lifts the appended constraint lines.
        XCTAssertEqual(TableCharter.make(question: t06.question, mode: .review).constraints.count, 1)
        // load() already rejected any task whose detect phrase sits in its own brief or equals a mustMention value.
        for task in tasks { XCTAssertNoThrow(try task.validateDetect(), task.id) }
        XCTAssertEqual(tasks.filter { !$0.plantedFlaws.isEmpty }.map(\.id), ["T02", "T06", "T10", "T11", "T18", "T22"])
    }

    func testRepoArmsFilesAreValidAndBuildValidSetups() async throws {
        // The real presets over a real (seeded) registry, so full.json's balanced and deep arms are built as the CLI builds them.
        let registry = try ModelRegistry(fileURL: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bench registry \(UUID())/registry.sqlite"))
        let models = try await registry.snapshot()
        let presets: @Sendable (TableTier, TableMode) async throws -> TableSetup = { tier, mode in
            try TablePresets.setup(tier: tier, mode: mode, project: .general, registry: models, local: [])
        }
        for name in ["pilot", "full", "pilot-subscription"] {
            let file = try BenchArmsFile.load(repo.appendingPathComponent("roundtable/benchmark/arms/\(name).json"))
            for arm in file.arms {
                for mode in TableMode.allCases {
                    if let setup = try await arm.setup(mode: mode, presets: presets) {
                        XCTAssertNoThrow(try setup.validate(), "\(name)/\(arm.id)/\(mode)")
                        XCTAssertNoThrow(try TablePlan(sessionID: UUID(), question: "How do we ship the game?", setup: setup), "\(name)/\(arm.id)/\(mode)")
                    }
                }
            }
        }
        let fullFile = try BenchArmsFile.load(repo.appendingPathComponent("roundtable/benchmark/arms/full.json"))
        let balancedArm = try XCTUnwrap(fullFile.arms.first { $0.id == "balanced" }), deepArm = try XCTUnwrap(fullFile.arms.first { $0.id == "deep" })
        let balancedPreset = try await balancedArm.setup(mode: .plan, presets: presets), deepPreset = try await deepArm.setup(mode: .plan, presets: presets)
        XCTAssertEqual(try XCTUnwrap(balancedPreset).tier, .balanced); XCTAssertEqual(try XCTUnwrap(deepPreset).tier, .deep)
        XCTAssertEqual(try XCTUnwrap(deepPreset).drafters.count, 4)
        // Baselines: PLAN's model for the full and pilot sets; the subscription set keeps sol (the lead's budget choice) with a note.
        for name in ["pilot", "full"] {
            let f = try BenchArmsFile.load(repo.appendingPathComponent("roundtable/benchmark/arms/\(name).json"))
            XCTAssertEqual(f.arms.first { $0.kind == .solo }?.model?.model, "gpt-6.2-astra", name)
            XCTAssertEqual(f.arms.first { $0.kind == .selfRefine }?.model?.model, "gpt-6.2-astra", name)
        }
        let subFile = try BenchArmsFile.load(repo.appendingPathComponent("roundtable/benchmark/arms/pilot-subscription.json"))
        for arm in subFile.arms where arm.kind == .solo || arm.kind == .selfRefine {
            XCTAssertEqual(arm.model?.model, "gpt-6.2-sol"); XCTAssertTrue(arm.note?.contains("Astra") == true || arm.note?.contains("astra") == true)
        }
        // best-of-3 is a direct arm now (three drafts, one pick-and-polish call), not a table.
        XCTAssertTrue(try XCTUnwrap(fullFile.arms.first { $0.kind == .bestOf3 }).isDirect)

        // Preflight over the full set for two tasks: direct arms and table arms add up, and a table's per-provider split sums to its plan.
        let report = try await BenchPreflight.estimate(tasks: [], arms: fullFile, registry: models, presets: presets)
        XCTAssertEqual(report.worstCaseCalls, 0)
        let plan = try TablePlan(sessionID: UUID(), question: "How do we ship the game?", setup: try XCTUnwrap(balancedPreset))
        XCTAssertEqual(BenchPreflight.callsByProvider(try XCTUnwrap(balancedPreset)).values.reduce(0, +), plan.worstCaseCalls)
        let task = BenchTask(id: "T1", mode: .plan, brief: "How do we ship the game?", runTwice: true)
        let fullReport = try await BenchPreflight.estimate(tasks: [task], arms: fullFile, registry: models, presets: presets)
        let byArm = Dictionary(uniqueKeysWithValues: fullReport.lines.map { ($0.arm, $0) })
        XCTAssertEqual(byArm["solo"]?.worstCaseCalls, 2, "x2 for a runTwice task with repeat on")
        XCTAssertEqual(byArm["self-refine"]?.worstCaseCalls, 6); XCTAssertEqual(byArm["best-of-3"]?.worstCaseCalls, 8)
        XCTAssertEqual(byArm["balanced"]?.worstCaseCalls, 2 * plan.worstCaseCalls)
        XCTAssertGreaterThan(byArm["balanced"]?.openRouterUSD ?? 0, 0)
        XCTAssertEqual(fullReport.worstCaseCalls, fullReport.lines.map(\.worstCaseCalls).reduce(0, +))
        XCTAssertTrue(fullReport.text.contains("Total: up to"))
        let sub = try BenchArmsFile.load(repo.appendingPathComponent("roundtable/benchmark/arms/pilot-subscription.json"))
        XCTAssertEqual(sub.arms.map(\.id), ["solo", "self-refine", "balanced-sub", "fuse"])
        XCTAssertEqual(sub.referenceArm, "balanced-sub")
        let balancedSetup = try await sub.arms[2].setup(mode: .plan, presets: presets)
        let balanced = try XCTUnwrap(balancedSetup)
        XCTAssertEqual(balanced.drafters.map(\.model), ["claude-opus-5-5", "gpt-6.2-sol", "claude-haiku-5-5"])
        XCTAssertEqual(balanced.auditorPool.map(\.model), ["gpt-6.2-sol", "claude-sonnet-5-5"])
        XCTAssertTrue(balanced.allowSameFamily); XCTAssertEqual(balanced.challengeRounds, 1)
        let full = try BenchArmsFile.load(repo.appendingPathComponent("roundtable/benchmark/arms/full.json"))
        XCTAssertTrue(full.repeatRunTwice)
        let lensArm = try XCTUnwrap(full.arms.first { $0.kind == .threeLenses })
        let lensSetup = try await lensArm.setup(mode: .brainstorm, presets: presets)
        let lenses = try XCTUnwrap(lensSetup)
        XCTAssertEqual(Set(lenses.drafters.compactMap { $0.lens?.id }).count, 3)
        XCTAssertEqual(Set(lenses.drafters.compactMap(\.perspective)).count, 3)
        XCTAssertTrue(lenses.fixedEditor && lenses.allowSameFamily && lenses.auditorPool.isEmpty)
    }

    func testArmsFileRejectsBadConfigs() {
        let model = BenchModelRef(provider: .codex, model: "gpt-6.2-sol")
        XCTAssertThrowsError(try BenchArmsFile(arms: [.solo("a", model), .solo("a", model)]).validate())
        XCTAssertThrowsError(try BenchArmsFile(arms: [.fuseOf("f", "missing")]).validate())
        XCTAssertThrowsError(try BenchArmsFile(arms: [.solo("s", model), .fuseOf("f", "s")]).validate())
        XCTAssertThrowsError(try BenchArmsFile(arms: [BenchArm(id: "x", kind: .solo)]).validate())
        XCTAssertThrowsError(try BenchArmsFile(arms: [.solo("s", model)], reference: "nope").validate())
        XCTAssertNoThrow(try BenchArmsFile(arms: [.table("b", preset: .balanced), .fuseOf("f", "b")]).validate())
    }

    // MARK: Measures

    private func task(_ extra: (inout BenchTask) -> Void = { _ in }) -> BenchTask {
        var t = BenchTask(id: "T99", mode: .review, title: "Fixture", brief: "Review it.",
                          constraints: [BenchConstraint(text: "Must: stay under 40 words", check: BenchCheck(kind: .maxWords, value: "40")),
                                        BenchConstraint(text: "Must: mention migration", check: BenchCheck(kind: .mustMention, value: "migration")),
                                        BenchConstraint(text: "Don't mention Python", check: BenchCheck(kind: .mustNotMention, value: "python"))],
                          plantedFlaws: [BenchFlaw(id: "F1", detect: ["write amplification", "wal"]),
                                         BenchFlaw(id: "F2", detect: ["schema version", "user_version"]),
                                         BenchFlaw(id: "F3", detect: ["overwrite"])])
        extra(&t); return t
    }

    func testFlawRecallAndConstraintChecks() async {
        let doc = "The blob causes WRITE AMPLIFICATION. Add a migration path. Export may Overwrite files."
        let m = await BenchMeasure.compute(task: task(), document: doc, calls: [], seconds: 1, fetcher: nil)
        XCTAssertEqual(m.flawsFound, ["F1", "F3"])
        XCTAssertEqual(m.flawRecall ?? 0, 2.0 / 3.0, accuracy: 0.0001)
        XCTAssertNil(m.falseAlarms)
        XCTAssertEqual(m.constraints.map(\.passed), [true, true, true])
        XCTAssertEqual(m.constraintsPassed, 3)
        XCTAssertEqual(m.words, 13)

        let bad = "python " + String(repeating: "word ", count: 50)
        let b = await BenchMeasure.compute(task: task(), document: bad, calls: [], seconds: 1, fetcher: nil)
        XCTAssertEqual(b.constraints.map(\.passed), [false, false, false])
        XCTAssertEqual(b.flawsFound, [])
        XCTAssertEqual(b.flawRecall, 0)

        let none = await BenchMeasure.compute(task: task { $0.plantedFlaws = [] }, document: doc, calls: [], seconds: 1, fetcher: nil)
        XCTAssertNil(none.flawRecall); XCTAssertEqual(none.flawsTotal, 0)
    }

    func testCitationsAreReadFromTheDocumentTextOnlyWithResolveAndQuoteShares() async {
        let doc = """
        See https://good.example/a, and (https://quote.example/b). Also https://missing.example/c. And http://plain.example/d.
        Again https://good.example/a.
        - https://quote.example/b "Physics tick defaults to 60 & MORE"
        - https://good.example/a "this quote is not on the page at all"
        """
        let fetcher = FakeFetcher(pages: [
            "https://good.example/a": BenchFetchResult(status: 200, body: "<html>anything</html>"),
            "https://quote.example/b": BenchFetchResult(status: 200, body: "<p>The  physics\n tick <b>defaults</b> to 60 &amp; more.</p>"),
            "https://missing.example/c": BenchFetchResult(status: 404, body: "not found"),
        ])
        let m = await BenchMeasure.compute(task: task { $0.plantedFlaws = [] }, document: doc, calls: [], seconds: 0, fetcher: fetcher)
        XCTAssertEqual(m.citations.map(\.url), ["https://good.example/a", "https://quote.example/b", "https://missing.example/c", "http://plain.example/d"])
        XCTAssertEqual(m.citations.map(\.resolved), [true, true, false, false])
        XCTAssertEqual(m.citations[0].quotes, 1); XCTAssertEqual(m.citations[0].quotesFound, 0)
        XCTAssertEqual(m.citations[0].note, "Quote not found on the page.")
        XCTAssertEqual(m.citations[1].quotesFound, 1)
        XCTAssertEqual(m.citations[2].note, "HTTP 404")
        XCTAssertEqual(m.citations[3].note, "Not an https address; not fetched.")
        XCTAssertEqual(m.cited, 4); XCTAssertEqual(m.citationsValid, 2)
        XCTAssertEqual(m.resolveShare ?? 0, 0.5, accuracy: 0.0001); XCTAssertEqual(m.citationShare, m.resolveShare)
        XCTAssertEqual(m.quoted, 2); XCTAssertEqual(m.quotesFound, 1); XCTAssertEqual(m.quoteShare ?? 0, 0.5, accuracy: 0.0001)
        XCTAssertTrue(m.citationsChecked)
        // The same text gives the same numbers whichever arm wrote it: nothing but the document counts.
        let again = await BenchMeasure.compute(task: task { $0.plantedFlaws = [] }, document: doc, calls: [BenchCall(provider: .codex, model: "gpt-6.2-sol")], seconds: 9, fetcher: fetcher)
        XCTAssertEqual(again.citations, m.citations)

        // A URL with no quote only has to resolve.
        let plain = await BenchMeasure.compute(task: task(), document: "https://good.example/a", calls: [], seconds: 0, fetcher: fetcher)
        XCTAssertEqual(plain.resolveShare, 1); XCTAssertNil(plain.quoteShare)
        // Nothing cited: no share. Fetching off: counted, not checked.
        let nothing = await BenchMeasure.compute(task: task(), document: "No links.", calls: [], seconds: 0, fetcher: fetcher)
        XCTAssertNil(nothing.resolveShare); XCTAssertEqual(nothing.cited, 0)
        let off = await BenchMeasure.compute(task: task(), document: doc, calls: [], seconds: 0, fetcher: nil)
        XCTAssertFalse(off.citationsChecked); XCTAssertNil(off.resolveShare); XCTAssertEqual(off.cited, 4)
    }

    func testQuotesAttachToTheNearestUrlOnTheirLine() {
        let doc = "[A](https://a.example/x) \"first quoted statement\" and [B](https://b.example/y) \u{201C}second quoted statement\u{201D}\nNo url here \"ignored quoted text\""
        let quotes = BenchMeasure.quotes(in: doc)
        XCTAssertEqual(quotes["https://a.example/x"], ["first quoted statement"])
        XCTAssertEqual(quotes["https://b.example/y"], ["second quoted statement"])
        XCTAssertEqual(quotes.count, 2)
        // A quote before the only URL on its line belongs to that URL.
        XCTAssertEqual(BenchMeasure.quotes(in: "\"a long enough quote\" https://c.example/z")["https://c.example/z"], ["a long enough quote"])
    }

    func testDetectGroupsAndTaskValidation() async throws {
        let flaw = BenchFlaw(id: "F1", detect: ["not idempotent", .all(["retry", "twice"])])
        XCTAssertEqual(BenchMeasure.foundFlaws([flaw], in: "The handler is NOT IDEMPOTENT."), ["F1"])
        XCTAssertEqual(BenchMeasure.foundFlaws([flaw], in: "A retry may charge twice."), ["F1"])
        XCTAssertEqual(BenchMeasure.foundFlaws([flaw], in: "A retry is fine."), [], "an all-of group needs every phrase")
        // JSON: a string or {"all": [...]}.
        let json = Data(#"{"id":"F1","detect":["a b",{"all":["x","y"]}]}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(BenchFlaw.self, from: json).detect, ["a b", .all(["x", "y"])])
        XCTAssertThrowsError(try JSONDecoder().decode(BenchFlaw.self, from: Data(#"{"id":"F1","detect":[{"all":[]}]}"#.utf8)))
        // A phrase that is in the brief, or that contains a mustMention value, is rejected when the task loads.
        func tryLoad(_ detect: String, constraint: String = "[]") throws {
            let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bench tasks \(UUID())")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let text = #"{"id":"T01","mode":"review","brief":"Review: the retry uses a 30 second timeout.","constraints":\#(constraint),"plantedFlaws":[{"id":"F1","detect":\#(detect)}]}"#
            try Data(text.utf8).write(to: folder.appendingPathComponent("T01.json"))
            _ = try BenchTask.load(folder: folder)
        }
        XCTAssertNoThrow(try tryLoad(#"["not idempotent"]"#))
        XCTAssertNoThrow(try tryLoad(#"[{"all":["retry","duplicate charge"]}]"#), "a group is fine while one member is new")
        XCTAssertThrowsError(try tryLoad(#"["30 second timeout"]"#), "phrase in the brief")
        XCTAssertThrowsError(try tryLoad(#"["RETRY"]"#), "case-insensitive")
        XCTAssertThrowsError(try tryLoad(#"[{"all":["retry","timeout"]}]"#), "every member in the brief")
        let must = #"[{"text":"Must: mention idempotency","check":{"kind":"mustMention","value":"idempotency"}}]"#
        XCTAssertThrowsError(try tryLoad(#"["idempotency key"]"#, constraint: must), "contains a mustMention value")
        XCTAssertThrowsError(try tryLoad(#"["idempotency"]"#, constraint: must), "equals a mustMention value")
        XCTAssertNoThrow(try tryLoad(#"["idempotent"]"#, constraint: must))
    }

    func testCallMeasuresSkipReusedCallsAndSumOpenRouterDollars() async {
        let calls = [BenchCall(provider: .claude, model: "claude-opus-5-5", tokens: 10, seconds: 1),
                     BenchCall(provider: .codex, model: "gpt-6.2-sol", tokens: 20, seconds: 1),
                     BenchCall(provider: .openrouter, model: "google/gemini-4-hydrogen", tokens: 5, costUSD: 0.02, seconds: 1),
                     BenchCall(provider: .claude, model: "claude-opus-5-5", tokens: 99, costUSD: 5, seconds: 3, reused: true),
                     BenchCall(provider: .openrouter, model: "moonshotai/kimi-k3.1-pro", tokens: 1, costUSD: 0.5, seconds: 2, reused: true)]
        let m = await BenchMeasure.compute(task: task(), document: "x", calls: calls, seconds: 7, fetcher: nil)
        XCTAssertEqual(m.calls, 3); XCTAssertEqual(m.reusedCalls, 2)
        XCTAssertEqual(m.callsByProvider, ["claude": 1, "codex": 1, "openrouter": 1])
        XCTAssertEqual(m.claudeMessages, 1); XCTAssertEqual(m.codexMessages, 1)
        XCTAssertEqual(m.tokens, 35); XCTAssertEqual(m.openRouterUSD, 0.02, accuracy: 0.00001)
        XCTAssertEqual(m.seconds, 7); XCTAssertFalse(m.usageUnknown)
        // Standalone = own + reused, for calls, tokens, dollars and seconds.
        XCTAssertEqual(m.standaloneCalls, 5); XCTAssertEqual(m.standaloneTokens, 135)
        XCTAssertEqual(m.standaloneOpenRouterUSD ?? 0, 0.52, accuracy: 0.00001); XCTAssertEqual(m.standaloneSeconds ?? 0, 12, accuracy: 0.0001)
    }

    func testFetcherRefusesNonPublicAddressesPortsAndNumericShortcuts() async {
        for bad in ["http://example.com", "https://localhost/x", "https://127.0.0.1/", "https://10.1.2.3/", "https://192.168.0.5/",
                    "https://172.20.0.1/", "https://169.254.169.254/", "https://[::1]/", "https://printer.local/", "ftp://example.com/",
                    "https://100.64.0.1/", "https://100.127.255.254/", "https://[fd00::1]/", "https://[fc12::1]/", "https://[fe80::1]/",
                    "https://[::ffff:127.0.0.1]/", "https://[::ffff:10.0.0.1]/", "https://[2001:db8::1]/",
                    "https://127.1/", "https://2130706433/", "https://0x7f.0.0.1/", "https://0177.0.0.1/", "https://017700000001/", "https://0/",
                    "https://example.com:8443/", "https://example.com:80/", "https://user:pw@example.com/", "https://198.18.0.1/", "https://224.0.0.1/"] {
            XCTAssertFalse(BenchURLFetcher.allowed(URL(string: bad)!), bad)
        }
        for good in ["https://docs.godotengine.org/en/stable/", "https://172.32.0.1/", "https://example.com:443/x", "https://8.8.8.8/",
                     "https://[2606:4700:4700::1111]/", "https://cafe.bad.example/"] {
            XCTAssertTrue(BenchURLFetcher.allowed(URL(string: good)!), good)
        }
        XCTAssertFalse(BenchURLFetcher.isPublicAddress("not an address"))
        // DNS: a name is only fetched when every address it resolves to is public; a redirect target is vetted the same way.
        let fetcher = BenchURLFetcher(resolver: { host in
            switch host {
            case "public.example": return ["93.184.216.34", "2606:2800:220:1:248:1893:25c8:1946"]
            case "mixed.example": return ["93.184.216.34", "10.0.0.7"]
            case "rebind.example": return ["127.0.0.1"]
            default: return []
            }
        })
        let publicOK = await fetcher.vetted(URL(string: "https://public.example/a")!)
        let mixed = await fetcher.vetted(URL(string: "https://mixed.example/a")!)
        let rebind = await fetcher.vetted(URL(string: "https://rebind.example/a")!)
        let unknown = await fetcher.vetted(URL(string: "https://nxdomain.example/a")!)
        let literal = await fetcher.vetted(URL(string: "https://93.184.216.34/a")!)
        XCTAssertTrue(publicOK); XCTAssertFalse(mixed); XCTAssertFalse(rebind); XCTAssertFalse(unknown); XCTAssertTrue(literal)
        let refused = await fetcher.fetch(URL(string: "https://rebind.example/a")!)
        XCTAssertNil(refused.status); XCTAssertNotNil(refused.error)
    }

    func testFetchCacheReusesStoredResultsUnlessRefetch() async throws {
        actor Counter: BenchFetching {
            var hits = 0
            func fetch(_ url: URL) async -> BenchFetchResult { hits += 1; return BenchFetchResult(status: 200, body: "page \(hits)") }
            func count() -> Int { hits }
        }
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bench cache \(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let live = Counter(), url = URL(string: "https://a.example/x")!
        let cache = BenchFetchCache(live: live, directory: dir)
        let first = await cache.fetch(url), second = await cache.fetch(url)
        XCTAssertEqual(first.body, "page 1"); XCTAssertEqual(second.body, "page 1")
        let afterReuse = await live.count()
        XCTAssertEqual(afterReuse, 1)
        let offline = await BenchFetchCache(live: nil, directory: dir).fetch(url)
        XCTAssertEqual(offline.body, "page 1")
        let refetching = BenchFetchCache(live: live, directory: dir, refetch: true)
        let again = await refetching.fetch(url), onceOnly = await refetching.fetch(url)
        XCTAssertEqual(again.body, "page 2"); XCTAssertEqual(onceOnly.body, "page 2", "a URL is refetched once per process")
        let missing = await BenchFetchCache(live: nil, directory: dir).fetch(URL(string: "https://b.example/")!)
        XCTAssertNil(missing.status)
    }

    // MARK: Runner

    private func workspace() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Bench ws \(UUID())")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        return root
    }
    private func outDir() -> URL { URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Bench out \(UUID())") }

    /// Table replies from the scripted fake; plain-Markdown answers for the direct arms.
    private func fake() -> TableFake { TableFake(handler()) }
    private func handler() -> TableFake.Handler {
        let base = TableFake.standard()
        return { req in
            if req.stage == .edit, req.prompt.contains("YOUR CRITIQUE:") {
                return TableFake.reply("# Refined\nA revised migration plan with write amplification covered.", req)
            }
            if req.stage == .edit, req.prompt.contains("CANDIDATE 1:") {
                return TableFake.reply("# Best\nThe polished pick. See https://good.example/a for the details.", req)
            }
            if req.stage == .edit, req.prompt.contains("YOUR ANSWER:") {
                return TableFake.reply("The critique: add the error path and a migration step.", req)
            }
            if req.stage == .edit, req.prompt.contains("Plain Markdown only") {
                return TableFake.reply("# Solo\nA migration plan. See https://good.example/a for the details.", req)
            }
            return try base(req)
        }
    }

    private let sol = BenchModelRef(provider: .codex, model: "gpt-6.2-sol")
    private func tasks() -> [BenchTask] {
        [BenchTask(id: "T01", mode: .plan, title: "First", brief: "Plan the first thing.",
                   constraints: [BenchConstraint(text: "Must: mention migration", check: BenchCheck(kind: .mustMention, value: "migration"))],
                   plantedFlaws: [BenchFlaw(id: "F1", detect: ["write amplification"])], pilot: true),
         BenchTask(id: "T02", mode: .plan, title: "Second", brief: "Plan the second thing.", runTwice: true)]
    }
    private let presets: @Sendable (TableTier, TableMode) async throws -> TableSetup = { _, mode in TableFix.balanced(mode: mode, rounds: 0) }

    private func runner(_ arms: BenchArmsFile, out: URL, root: URL, client: any TableCalling, tasks: [BenchTask]? = nil,
                        seed: UInt64 = 7, lines: Lines? = nil, rerunChanged: Bool = false, refetch: Bool = false,
                        fetcher: (any BenchFetching)? = FakeFetcher(pages: ["https://good.example/a": BenchFetchResult(status: 200, body: "ok")])) throws -> BenchRunner {
        let store = RoundtableStore(root: root)
        let service = TableRoundtableService(store: store, registry: nil, client: client, costEstimate: TableFix.priced)
        return BenchRunner(tasks: tasks ?? self.tasks(), arms: arms, out: out, store: store, service: service, client: client,
                           fetcher: fetcher, presets: presets, seed: seed, rerunChanged: rerunChanged, refetch: refetch,
                           progress: { line in Task { await lines?.add(line) } })
    }
    private var arms: BenchArmsFile {
        BenchArmsFile(arms: [.solo("solo", sol), .selfRefine("self-refine", sol), .table("balanced", preset: .balanced), .fuseOf("fuse", "balanced")],
                      reference: "balanced")
    }

    func testRunnerOrderMeasuresResumeAndSkip() async throws {
        let root = try workspace(), out = outDir()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: out) }
        let fake = fake()
        let lines = Lines()
        let summary = try await runner(arms, out: out, root: root, client: fake, lines: lines).run()
        XCTAssertEqual(summary.ran, ["T01/solo", "T01/self-refine", "T01/balanced", "T01/fuse", "T02/solo", "T02/self-refine", "T02/balanced", "T02/fuse"])
        XCTAssertTrue(summary.failed.isEmpty, "\(summary.failed)"); XCTAssertFalse(summary.budgetExhausted)
        try await Task.sleep(nanoseconds: 50_000_000)
        let progress = await lines.items
        XCTAssertEqual(progress.count, 8)
        XCTAssertTrue(progress[0].hasPrefix("[1/8] T01/solo: done"), progress[0])
        XCTAssertTrue(progress[3].hasPrefix("[4/8] T01/fuse: done"), progress[3])

        // solo 1 call; self-refine reuses the solo draft and adds a critique and a revise call; balanced 8; fuse forks and adds 2.
        let requests = await fake.requests
        XCTAssertEqual(requests.count, 2 * (1 + 2 + 8 + 2))
        func output(_ task: String, _ arm: String) throws -> BenchOutput {
            try JSONDecoder().decode(BenchOutput.self, from: Data(contentsOf: out.appendingPathComponent("\(task)/\(arm).json")))
        }
        let solo = try output("T01", "solo"), refine = try output("T01", "self-refine"), balanced = try output("T01", "balanced"), fuse = try output("T01", "fuse")
        XCTAssertEqual(solo.measures?.calls, 1)
        XCTAssertEqual(solo.measures?.citationsValid, 1); XCTAssertEqual(solo.measures?.resolveShare, 1)
        XCTAssertEqual(solo.measures?.flawsFound, [])
        XCTAssertEqual(solo.measures?.constraintsPassed, 1)
        XCTAssertEqual(refine.measures?.calls, 2); XCTAssertEqual(refine.measures?.reusedCalls, 1)
        XCTAssertEqual(refine.measures?.standaloneCalls, 3)
        let refinePrompts = await fake.requests.filter { $0.prompt.contains("YOUR ANSWER:") }.map(\.prompt)
        XCTAssertEqual(refinePrompts.count, 4, "a critique call and a revise call per task")
        XCTAssertTrue(refinePrompts.contains { $0.contains("YOUR CRITIQUE:") && $0.contains("The critique: add the error path") }, "the revise call is given the draft and the critique")
        XCTAssertEqual(refine.measures?.flawsFound, ["F1"])
        XCTAssertEqual(balanced.measures?.calls, 8)
        XCTAssertEqual(fuse.measures?.calls, 2); XCTAssertEqual(fuse.measures?.reusedCalls, 6, "only the kept draft and review calls")
        XCTAssertEqual(fuse.measures?.standaloneCalls, 8)
        XCTAssertEqual(fuse.run?.calls.filter { $0.reused == true }.count, 6)
        XCTAssertEqual(Set(fuse.run?.calls.filter { $0.reused == true }.map(\.stage) ?? []), [.draft, .review])
        XCTAssertEqual(fuse.run?.setup.combine, .fuse)
        XCTAssertNotEqual(fuse.runID, balanced.runID); XCTAssertEqual(fuse.sessionID, balanced.sessionID)
        XCTAssertNotEqual(balanced.sessionID, try output("T02", "balanced").sessionID, "one session per task")
        XCTAssertFalse(balanced.document?.contains("## Receipt") ?? true)
        XCTAssertFalse(balanced.document?.contains("Claim marks") ?? true)
        let md = try String(contentsOf: out.appendingPathComponent("T01/balanced.md"))
        XCTAssertEqual(md.trimmingCharacters(in: .whitespacesAndNewlines), balanced.document)

        // Both runs of T01 are in the task's session in the workspace store.
        let service = TableRoundtableService(store: RoundtableStore(root: root), registry: nil, client: fake, costEstimate: TableFix.priced)
        let saved = try await service.runs(sessionID: try XCTUnwrap(balanced.sessionID))
        XCTAssertEqual(Set(saved.map(\.runID)), [balanced.runID, fuse.runID])

        for name in ["results.json", "RESULTS.md", "blind-pairs.md", "blind-key.json"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: out.appendingPathComponent(name).path), name)
        }
        let results = try String(contentsOf: out.appendingPathComponent("RESULTS.md"))
        XCTAssertTrue(results.contains("| T01 | balanced | ok |"))
        XCTAssertTrue(results.contains("| Resolve | Quotes |"), "both citation columns")
        XCTAssertTrue(results.contains("(alone 8)"), "standalone totals beside the incremental ones")
        XCTAssertTrue(results.contains("## Per-arm averages"))

        // A second run does nothing: every pair already exists.
        let again = try await runner(arms, out: out, root: root, client: fake).run()
        XCTAssertEqual(again.skippedExisting.count, 8); XCTAssertTrue(again.ran.isEmpty)
        let afterAgain = await fake.requests.count
        XCTAssertEqual(afterAgain, requests.count)

        // Deleting one document reruns exactly that pair (and nothing else).
        try FileManager.default.removeItem(at: out.appendingPathComponent("T02/solo.md"))
        let partial = try await runner(arms, out: out, root: root, client: fake).run()
        XCTAssertEqual(partial.ran, ["T02/solo"]); XCTAssertEqual(partial.skippedExisting.count, 7)
        let afterPartial = await fake.requests.count
        XCTAssertEqual(afterPartial, requests.count + 1)
    }

    func testRunTwiceTasksRunTwiceOnlyWhenTheConfigSaysRepeat() async throws {
        let root = try workspace(), out = outDir()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: out) }
        let repeating = BenchArmsFile(arms: [.solo("solo", sol)], repeatRunTwice: true)
        let summary = try await runner(repeating, out: out, root: root, client: fake()).run()
        XCTAssertEqual(summary.ran, ["T01/solo", "T02/solo", "T02/solo-r2"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.appendingPathComponent("T02/solo-r2.md").path))
        let single = outDir(); defer { try? FileManager.default.removeItem(at: single) }
        let once = try await runner(BenchArmsFile(arms: [.solo("solo", sol)]), out: single, root: root, client: fake()).run()
        XCTAssertEqual(once.ran, ["T01/solo", "T02/solo"])
    }

    func testBudgetRefusalStopsCleanlyWithPartialResults() async throws {
        let root = try workspace(), out = outDir()
        let budgetFile = FileManager.default.temporaryDirectory.appendingPathComponent("bench-budget-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: out); try? FileManager.default.removeItem(at: budgetFile) }
        // Codex may run; Claude may not: solo works, then the table's first Claude draft is refused.
        let budget = TableBudget(maxClaude: 0, maxCodex: 100, maxOpenRouterUSD: 1)
        try JSONEncoder().encode(budget).write(to: budgetFile)
        let guarded = BudgetGuardClient(wrapping: fake(), budgetFile: budgetFile)
        let summary = try await runner(arms, out: out, root: root, client: guarded).run()
        XCTAssertTrue(summary.budgetExhausted)
        XCTAssertEqual(summary.ran, ["T01/solo", "T01/self-refine"])
        XCTAssertEqual(summary.notRun.first, "T01/balanced")
        XCTAssertTrue(summary.notRun.contains("T02/solo")); XCTAssertEqual(summary.notRun.count, 6)
        XCTAssertTrue(summary.line.contains("budget exhausted"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.appendingPathComponent("T01/balanced.md").path))
        let results = try String(contentsOf: out.appendingPathComponent("RESULTS.md"))
        XCTAssertTrue(results.contains("Budget exhausted"))
        XCTAssertTrue(results.contains("## Not run"))
        XCTAssertTrue(results.contains("- T01/balanced"))
        XCTAssertTrue(results.contains("| T01 | solo | ok |"))
        let json = try String(contentsOf: out.appendingPathComponent("results.json"))
        XCTAssertTrue(json.contains("\"budgetExhausted\" : true"))
    }

    func testDirectArmBudgetRefusalAlsoStops() async throws {
        let root = try workspace(), out = outDir()
        let budgetFile = FileManager.default.temporaryDirectory.appendingPathComponent("bench-budget-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: out); try? FileManager.default.removeItem(at: budgetFile) }
        try JSONEncoder().encode(TableBudget(maxClaude: 0, maxCodex: 1, maxOpenRouterUSD: 1)).write(to: budgetFile)
        let guarded = BudgetGuardClient(wrapping: fake(), budgetFile: budgetFile)
        let summary = try await runner(BenchArmsFile(arms: [.solo("solo", sol), .selfRefine("self-refine", sol)]), out: out, root: root, client: guarded).run()
        XCTAssertEqual(summary.ran, ["T01/solo"])
        XCTAssertTrue(summary.budgetExhausted)
        XCTAssertEqual(summary.notRun, ["T01/self-refine", "T02/solo", "T02/self-refine"])
    }

    // MARK: Blind pack

    private func pairSection(_ text: String, _ id: String) throws -> String {
        try XCTUnwrap(text.components(separatedBy: "## \(id) ").dropFirst().first?.components(separatedBy: "\n---\n").first)
    }

    func testBlindPairsAreStableHashedSanitisedAndTheKeyMatches() async throws {
        let root = try workspace(), out = outDir()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: out) }
        let fake = fake()
        _ = try await runner(arms, out: out, root: root, client: fake, seed: 42).run()
        let pack = try Data(contentsOf: out.appendingPathComponent("blind-pairs.md"))
        let key = try Data(contentsOf: out.appendingPathComponent("blind-key.json"))
        // Same outputs and seed: identical bytes. A resumed run regenerates the pack.
        _ = try await runner(arms, out: out, root: root, client: fake, seed: 42).run()
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("blind-pairs.md")), pack)
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("blind-key.json")), key)

        let entries = try JSONDecoder().decode([BenchBlindKeyEntry].self, from: key)
        // Reference "balanced" against the other three arms, for each of the two tasks.
        XCTAssertEqual(entries.count, 6)
        XCTAssertTrue(entries.allSatisfy { $0.pair.range(of: #"^P-[0-9a-f]{8}$"#, options: .regularExpression) != nil }, "\(entries.map(\.pair))")
        XCTAssertEqual(Set(entries.map(\.pair)).count, 6)
        let text = String(decoding: pack, as: UTF8.self)
        XCTAssertFalse(text.contains("balanced") || text.contains("self-refine") || text.contains("Receipt"), "the pack must not name arms")
        for entry in entries {
            XCTAssertTrue(entry.x == "balanced" || entry.y == "balanced")
            XCTAssertNotEqual(entry.x, entry.y)
            let section = try pairSection(text, entry.pair)
            func document(_ arm: String) throws -> String {
                let raw = try String(contentsOf: out.appendingPathComponent("\(entry.task)/\(arm).md")).trimmingCharacters(in: .whitespacesAndNewlines)
                return BenchBlind.sanitize(raw)
            }
            let x = try document(entry.x), y = try document(entry.y)
            // Arm ids AND content: the answer shown as X is the sanitised document of the arm the key names as X.
            XCTAssertTrue(section.contains("### Answer X\n\n\(x)\n\n### Answer Y\n\n\(y)\n"), "\(entry.pair) X/Y do not match the key")
            for arm in [entry.x, entry.y] {
                let marker = arm == "solo" ? "A migration plan." : arm == "self-refine" ? "A revised migration plan" : "Final answer"
                XCTAssertTrue(try document(arm).contains(marker), "\(entry.pair) \(arm)")
            }
            XCTAssertNil(section.range(of: #"\[[A-Z]\.[iI]?\d"#, options: .regularExpression), "source tags are stripped")
            XCTAssertTrue(section.contains("#### Answer"), "every arm goes through the same skeleton")
        }
        XCTAssertEqual(Set(entries.map(\.task)), ["T01", "T02"])
        XCTAssertTrue(entries.contains { $0.x == "balanced" } && entries.contains { $0.y == "balanced" }, "orientation is hashed per pair")

        // Pair ids and orientation depend only on (seed, task, arms): dropping an arm from the file keeps the other pairs' ids
        // and orientation, and the key file keeps every entry (merged, never renumbered).
        let fewer = BenchArmsFile(arms: [.selfRefine("self-refine", sol), .table("balanced", preset: .balanced), .fuseOf("fuse", "balanced")], reference: "balanced")
        _ = try await runner(fewer, out: out, root: root, client: fake, seed: 42).run()
        let reduced = String(decoding: try Data(contentsOf: out.appendingPathComponent("blind-pairs.md")), as: UTF8.self)
        let merged = try JSONDecoder().decode([BenchBlindKeyEntry].self, from: Data(contentsOf: out.appendingPathComponent("blind-key.json")))
        XCTAssertEqual(merged, entries.sorted { $0.pair < $1.pair }, "the key is merged: nothing renumbered or lost")
        let kept = entries.filter { $0.x != "solo" && $0.y != "solo" }
        XCTAssertEqual(kept.count, 4)
        for e in kept { XCTAssertTrue(reduced.contains("## \(e.pair) ")) }
        for e in entries where e.x == "solo" || e.y == "solo" { XCTAssertFalse(reduced.contains("## \(e.pair) ")) }

        // Another seed gives other ids (the old ones stay in the merged key).
        let other = outDir(); defer { try? FileManager.default.removeItem(at: other) }
        try FileManager.default.copyItem(at: out, to: other)
        _ = try await runner(arms, out: other, root: root, client: fake, seed: 43).run()
        let reseeded = try JSONDecoder().decode([BenchBlindKeyEntry].self, from: Data(contentsOf: other.appendingPathComponent("blind-key.json")))
        XCTAssertEqual(reseeded.count, 12); XCTAssertEqual(Set(reseeded.map(\.pair)).intersection(entries.map(\.pair)).count, 6)
    }

    func testSanitizeGivesEveryArmTheSameSkeletonAndStripsTags() {
        let table = """
        # Table result
        Ship in two steps [B.3] and test it [A.1, B.2].

        ## The plan

        First migrate [C.i2]. Then verify (B.4).

        ## Risks

        - Slow rollout [A.1]

        ## Alternatives

        - Do nothing

        ## Sources

        - https://docs.example/a "a quoted line"

        ## Margin notes

        - B.3: dissent about the order (B) Ruling: kept
        """
        let solo = """
        # My answer

        Ship in two steps and test it.

        ## Details

        First migrate. Then verify.

        ## Risks and unknowns

        - Slow rollout

        ## Alternatives considered

        - Do nothing

        ## References

        - https://docs.example/a "a quoted line"
        """
        let a = BenchBlind.sanitize(table), b = BenchBlind.sanitize(solo)
        for doc in [a, b] {
            XCTAssertTrue(doc.hasPrefix("#### Answer\n\nShip in two steps and test it"), doc)
            XCTAssertTrue(doc.contains("#### Work"), doc); XCTAssertTrue(doc.contains("#### Risks\n\n- Slow rollout"), doc)
            XCTAssertTrue(doc.contains("#### Alternatives\n\n- Do nothing"), doc)
            XCTAssertTrue(doc.contains("#### Sources\n\n- https://docs.example/a \"a quoted line\""), doc)
            XCTAssertNil(doc.range(of: #"\[[A-Z]\.[iI]?\d"#, options: .regularExpression), doc)
            XCTAssertFalse(doc.contains("(B.4)")); XCTAssertFalse(doc.contains("My answer")); XCTAssertFalse(doc.contains("Table result"))
            XCTAssertTrue(doc.contains("First migrate. Then verify."), doc)
        }
        // Margin notes lose their ref labels but keep the dissent.
        XCTAssertTrue(a.contains("dissent about the order"), a); XCTAssertFalse(a.contains("B.3:")); XCTAssertFalse(a.contains("(B)"))
        // Empty sections are omitted for every arm; receipt and claim marks never reach the pack.
        let bare = BenchBlind.sanitize("Just an answer.\n\n## Claim marks\n\n- a claim (reasoned)\n\n## Receipt\n- Calls: 3")
        XCTAssertEqual(bare, "#### Answer\n\nJust an answer.")
    }

    // MARK: Stops, failures, resume

    func testStoppedTableRunIsKeptAndResumedAndTheArmIsDisabledMeanwhile() async throws {
        let root = try workspace(), out = outDir()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: out) }
        let failing = Switch(true)
        let base = handler()
        let flaky = TableFake { req in
            if failing.on, req.stage == .draft, req.seat.model == "moonshotai/kimi-k3.1-pro" {
                throw TableCallError(code: "quotaOrBilling", message: "out of credit")
            }
            return try base(req)
        }
        let lines = Lines()
        let set = BenchArmsFile(arms: [.table("balanced", preset: .balanced), .fuseOf("fuse", "balanced"), .solo("solo", sol)], reference: "balanced")
        let first = try await runner(set, out: out, root: root, client: flaky, lines: lines).run()
        XCTAssertEqual(first.stopped, ["T01/balanced"])
        XCTAssertEqual(first.disabledArms["balanced"], "quotaOrBilling")
        XCTAssertFalse(first.budgetExhausted, "a quota pause disables the arm, it does not stop the bench")
        XCTAssertEqual(first.ran, ["T01/solo", "T02/solo"])
        XCTAssertTrue(first.skippedOther.contains("T02/balanced"), "\(first.skippedOther)")
        let stopped = try JSONDecoder().decode(BenchOutput.self, from: Data(contentsOf: out.appendingPathComponent("T01/balanced.json")))
        XCTAssertEqual(stopped.state, "stopped"); XCTAssertEqual(stopped.errorCode, "quotaOrBilling")
        XCTAssertNotNil(stopped.run); XCTAssertEqual(stopped.run?.state, .paused)
        XCTAssertGreaterThan(stopped.calls?.count ?? 0, 0, "the accounting of the partial run is kept")
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.appendingPathComponent("T01/balanced.md").path))
        let results = try String(contentsOf: out.appendingPathComponent("RESULTS.md"))
        XCTAssertTrue(results.contains("| T01 | balanced | stopped (quotaOrBilling) |"), results)
        XCTAssertTrue(results.contains("Arms disabled")); XCTAssertTrue(results.contains("- T01/balanced"))

        // The next invocation resumes the checkpointed run instead of starting a plan.
        failing.on = false
        let second = try await runner(set, out: out, root: root, client: TableFake(handler()), lines: lines).run()
        XCTAssertEqual(second.ran, ["T01/balanced", "T01/fuse", "T02/balanced", "T02/fuse"], "\(second)")
        let resumed = try JSONDecoder().decode(BenchOutput.self, from: Data(contentsOf: out.appendingPathComponent("T01/balanced.json")))
        XCTAssertEqual(resumed.runID, stopped.runID, "the same run, resumed")
        XCTAssertEqual(resumed.state, "complete")
        XCTAssertGreaterThan(resumed.run?.calls.count ?? 0, stopped.calls?.count ?? 0)
        XCTAssertEqual(resumed.measures?.calls, resumed.run?.calls.filter { $0.reused != true }.count, "accounting spans both invocations")
        try await Task.sleep(nanoseconds: 50_000_000)
        let progress = await lines.items
        XCTAssertTrue(progress.contains { $0.contains("T01/balanced: resuming the stopped run") }, "\(progress)")
    }

    func testDirectArmFailureRecordsCallsAndCodeAndShowsAsFailed() async throws {
        let root = try workspace(), out = outDir()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: out) }
        let base = handler()
        let failsOnPick = TableFake { req in
            if req.prompt.contains("CANDIDATE 1:") { throw TableCallError(code: "modelUnavailable", message: "model gone") }
            return try base(req)
        }
        let set = BenchArmsFile(arms: [.bestOf3("best-of-3", sol), .solo("solo", sol)], reference: "solo")
        let summary = try await runner(set, out: out, root: root, client: failsOnPick).run()
        XCTAssertEqual(summary.failed, ["T01/best-of-3"])
        XCTAssertEqual(summary.disabledArms["best-of-3"], "modelUnavailable")
        XCTAssertEqual(summary.ran, ["T01/solo", "T02/solo"])
        XCTAssertTrue(summary.skippedOther.contains("T02/best-of-3"))
        let failed = try JSONDecoder().decode(BenchOutput.self, from: Data(contentsOf: out.appendingPathComponent("T01/best-of-3.json")))
        XCTAssertEqual(failed.state, "failed"); XCTAssertEqual(failed.errorCode, "modelUnavailable")
        XCTAssertEqual(failed.calls?.count, 3, "the three drafts were paid for before the pick failed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.appendingPathComponent("T01/best-of-3.md").path))
        let results = try String(contentsOf: out.appendingPathComponent("RESULTS.md"))
        XCTAssertTrue(results.contains("| T01 | best-of-3 | failed (modelUnavailable) |"), results)
        XCTAssertFalse(results.contains("- T01/best-of-3"), "a failed pair is not 'Not run'")
    }

    func testBestOfThreeMakesThreeDraftsThenOnePickAndPolish() async throws {
        let root = try workspace(), out = outDir()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: out) }
        let fake = fake()
        let summary = try await runner(BenchArmsFile(arms: [.bestOf3("best-of-3", sol)]), out: out, root: root, client: fake).run()
        XCTAssertEqual(summary.ran, ["T01/best-of-3", "T02/best-of-3"])
        let requests = await fake.requests
        XCTAssertEqual(requests.count, 8)
        XCTAssertEqual(requests.filter { $0.prompt.contains("CANDIDATE 3:") }.count, 2)
        XCTAssertTrue(requests.allSatisfy { $0.stage == .edit && $0.seat.model == "gpt-6.2-sol" }, "one model, no cross-review")
        let output = try JSONDecoder().decode(BenchOutput.self, from: Data(contentsOf: out.appendingPathComponent("T01/best-of-3.json")))
        XCTAssertEqual(output.measures?.calls, 4); XCTAssertTrue(output.document?.contains("polished pick") == true)
    }

    func testChangedTaskOrArmIsReportedAndOnlyRerunWithTheFlag() async throws {
        let root = try workspace(), out = outDir()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: out) }
        let fake = fake()
        let solo = BenchArmsFile(arms: [.solo("solo", sol)])
        _ = try await runner(solo, out: out, root: root, client: fake).run()
        let output = try JSONDecoder().decode(BenchOutput.self, from: Data(contentsOf: out.appendingPathComponent("T01/solo.json")))
        XCTAssertEqual(output.fingerprint?.count, 64)
        var edited = tasks(); edited[0].brief = "Plan the first thing, differently."
        let before = await fake.requests.count
        let kept = try await runner(solo, out: out, root: root, client: fake, tasks: edited).run()
        XCTAssertEqual(kept.changed, ["T01/solo"]); XCTAssertTrue(kept.ran.isEmpty); XCTAssertEqual(kept.skippedExisting, ["T02/solo"])
        let afterKept = await fake.requests.count
        XCTAssertEqual(afterKept, before, "a changed pair is not rerun by default")
        XCTAssertTrue(try String(contentsOf: out.appendingPathComponent("RESULTS.md")).contains("Changed since they ran"))
        let again = try await runner(solo, out: out, root: root, client: fake, tasks: edited, rerunChanged: true).run()
        XCTAssertEqual(again.ran, ["T01/solo"]); XCTAssertTrue(again.changed.isEmpty)
        let afterRerun = await fake.requests.count
        XCTAssertEqual(afterRerun, before + 1)
        // A changed arm config changes the fingerprint too.
        let other = BenchArmsFile(arms: [.solo("solo", BenchModelRef(provider: .codex, model: "gpt-6.2-astra"))])
        let armChanged = try await runner(other, out: out, root: root, client: fake, tasks: edited).run()
        XCTAssertEqual(armChanged.changed, ["T01/solo", "T02/solo"])
    }

    func testBudgetStopLeavesAResumableRunThatTheNextInvocationFinishes() async throws {
        let root = try workspace(), out = outDir()
        let budgetFile = FileManager.default.temporaryDirectory.appendingPathComponent("bench-budget-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: out); try? FileManager.default.removeItem(at: budgetFile) }
        try JSONEncoder().encode(TableBudget(maxClaude: 1, maxCodex: 100, maxOpenRouterUSD: 1)).write(to: budgetFile)
        let guarded = BudgetGuardClient(wrapping: fake(), budgetFile: budgetFile)
        let only = BenchArmsFile(arms: [.table("balanced", preset: .balanced)], reference: "balanced")
        let first = try await runner(only, out: out, root: root, client: guarded).run()
        XCTAssertTrue(first.budgetExhausted); XCTAssertEqual(first.stopped, ["T01/balanced"])
        let stopped = try JSONDecoder().decode(BenchOutput.self, from: Data(contentsOf: out.appendingPathComponent("T01/balanced.json")))
        XCTAssertEqual(stopped.state, "stopped"); XCTAssertEqual(stopped.errorCode, BudgetGuardClient.refusalCode)
        XCTAssertNotNil(stopped.run); XCTAssertGreaterThan(stopped.calls?.count ?? 0, 0)
        XCTAssertFalse(first.disabledArms.keys.contains("balanced"), "a budget stop is not an arm problem")
        // More budget: the same run is resumed to completion.
        let second = try await runner(only, out: out, root: root, client: fake()).run()
        XCTAssertEqual(second.ran, ["T01/balanced", "T02/balanced"])
        let done = try JSONDecoder().decode(BenchOutput.self, from: Data(contentsOf: out.appendingPathComponent("T01/balanced.json")))
        XCTAssertEqual(done.runID, stopped.runID); XCTAssertEqual(done.state, "complete")
    }

    // MARK: Remeasure

    private actor CountingFetcher: BenchFetching {
        private(set) var urls: [String] = []
        func fetch(_ url: URL) async -> BenchFetchResult {
            urls.append(url.absoluteString)
            return BenchFetchResult(status: 200, body: "the page says physics tick defaults to sixty")
        }
        func count() -> Int { urls.count }
    }

    func testRemeasureRecomputesFromStoredDocumentsWithoutModelCallsAndReadsOldJSON() async throws {
        let root = try workspace(), out = outDir()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: out) }
        let fake = fake()
        let solo = BenchArmsFile(arms: [.solo("solo", sol), .selfRefine("self-refine", sol)])
        _ = try await runner(solo, out: out, root: root, client: fake).run()
        let requestsBefore = await fake.requests.count

        // Make the stored output look like one written by the previous version: no new fields, citation statuses only.
        let jsonURL = out.appendingPathComponent("T01/solo.json")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: jsonURL)) as? [String: Any])
        for key in ["calls", "errorCode", "fingerprint", "seconds"] { object.removeValue(forKey: key) }
        var measures = try XCTUnwrap(object["measures"] as? [String: Any])
        for key in ["resolveShare", "quoted", "quotesFound", "quoteShare", "standaloneCalls", "standaloneTokens", "standaloneOpenRouterUSD", "standaloneSeconds"] {
            measures.removeValue(forKey: key)
        }
        object["measures"] = measures
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]).write(to: jsonURL)
        try? FileManager.default.removeItem(at: out.appendingPathComponent("fetch-cache"))
        // And the stored document gains a flaw phrase and a quoted source.
        let mdURL = out.appendingPathComponent("T01/solo.md")
        try ("# Solo\nA migration plan with write amplification fixed. See https://good.example/a \"physics tick defaults to sixty\"\n")
            .write(to: mdURL, atomically: true, encoding: .utf8)

        let counter = CountingFetcher()
        let summary = try await runner(solo, out: out, root: root, client: fake, fetcher: counter).remeasure()
        XCTAssertEqual(Set(summary.remeasured), ["T01/solo", "T01/self-refine", "T02/solo", "T02/self-refine"])
        let requestsAfter = await fake.requests.count
        XCTAssertEqual(requestsAfter, requestsBefore, "no model call")
        let updated = try JSONDecoder().decode(BenchOutput.self, from: Data(contentsOf: jsonURL))
        XCTAssertEqual(updated.measures?.flawsFound, ["F1"])
        XCTAssertEqual(updated.measures?.words, 16)
        XCTAssertEqual(updated.measures?.resolveShare, 1, "the stored status of the old run is reused")
        XCTAssertEqual(updated.measures?.calls, 1, "call accounting kept from the old file")
        XCTAssertEqual(updated.measures?.quoted, 0, "old results hold no page text, so the quote is not checked without --refetch")
        var hits = await counter.count()
        XCTAssertEqual(hits, 0, "stored fetch results are reused")
        let results = try String(contentsOf: out.appendingPathComponent("RESULTS.md"))
        XCTAssertTrue(results.contains("| T01 | solo | ok | 1/1 (F1) |"), results)

        // --refetch goes to the network, once per URL, and now the quote is checked.
        _ = try await runner(solo, out: out, root: root, client: fake, refetch: true, fetcher: counter).remeasure()
        hits = await counter.count()
        XCTAssertEqual(hits, 1, "one URL, fetched once")
        let refetched = try JSONDecoder().decode(BenchOutput.self, from: Data(contentsOf: jsonURL))
        XCTAssertEqual(refetched.measures?.quoted, 1); XCTAssertEqual(refetched.measures?.quoteShare, 1)
        // A third pass without --refetch reads the cache the second one wrote.
        _ = try await runner(solo, out: out, root: root, client: fake, fetcher: counter).remeasure()
        let final = await counter.count()
        XCTAssertEqual(final, 1)
    }

    func testRunToRunVariationForRunTwiceTasks() async throws {
        func output(_ rep: Int, recall: Double, words: Int, tokens: Int) -> BenchOutput {
            let flaws = recall > 0.5 ? ["F1", "F2"] : ["F1"]
            let m = BenchMeasures(words: words, flawsTotal: 2, flawsFound: flaws, flawRecall: recall, falseAlarms: nil, cited: 0, citationsValid: 0,
                                  citationShare: nil, citationsChecked: false, citations: [], constraints: [], constraintsPassed: 0, calls: 1,
                                  reusedCalls: 0, callsByProvider: [:], claudeMessages: 0, codexMessages: 0, tokens: tokens, usageUnknown: false,
                                  openRouterUSD: 0.01 * Double(rep), seconds: 1)
            return BenchOutput(taskID: "T02", armID: "solo", rep: rep, state: "complete", error: nil, document: "d", sessionID: nil, runID: nil, measures: m, run: nil)
        }
        let v = BenchRunner.variation(arms: ["solo", "other"], entries: [output(1, recall: 1, words: 100, tokens: 10), output(2, recall: 0.5, words: 140, tokens: 25)])
        XCTAssertEqual(v.count, 1)
        XCTAssertEqual(v[0].arm, "solo"); XCTAssertEqual(v[0].pairs, 1)
        XCTAssertEqual(v[0].flawRecall ?? 0, 0.5, accuracy: 0.0001)
        XCTAssertEqual(v[0].words, 40); XCTAssertEqual(v[0].tokens, 15); XCTAssertEqual(v[0].openRouterUSD, 0.01, accuracy: 0.00001)
        // And it reaches RESULTS when the arms file repeats runTwice tasks.
        let root = try workspace(), out = outDir()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: out) }
        _ = try await runner(BenchArmsFile(arms: [.solo("solo", sol)], repeatRunTwice: true), out: out, root: root, client: fake()).run()
        let results = try String(contentsOf: out.appendingPathComponent("RESULTS.md"))
        XCTAssertTrue(results.contains("## Run-to-run variation")); XCTAssertTrue(results.contains("| solo | 1 |"))
    }
}

private final class Switch: @unchecked Sendable {
    var on: Bool
    init(_ on: Bool) { self.on = on }
}
