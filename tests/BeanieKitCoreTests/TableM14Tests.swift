import XCTest
import SQLite3
@testable import BeanieKitCore

/// M14 Table follow-ups: the audit reply bound with code context, changed files in a shared folder, the local-seat
/// preflight warning and the recorded subscription windows. Temporary roots only.
final class TableM14Tests: XCTestCase {
    private var roots: [URL] = []
    override func tearDown() { for root in roots { try? FileManager.default.removeItem(at: root) }; roots = [] }

    private func folder() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Table M14 \(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        roots.append(root); return root
    }
    @discardableResult private func write(_ root: URL, _ path: String, _ text: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url); return url
    }
    private func smallContext() throws -> TableCodeContext {
        let url = try write(try folder(), "main.gd", "extends Node\nfunc _ready():\n\tpass\n")
        return try TableCodeContext.files([try TableCodePick(source: try SelectedProjectSource.read(url), label: "main.gd")])
    }

    // MARK: 1. Audit reply bound

    private func longFindings(count: Int, textBytes: Int) -> AuditPayload {
        AuditPayload(findings: (0..<count).map { i in
            AuditFinding(kind: .charter, severity: .high, text: "main.gd:\(i + 1) " + String(repeating: "a", count: textBytes),
                         fix: String(repeating: "b", count: textBytes))
        })
    }

    func testAuditReplyBoundsAndPrompt() throws {
        XCTAssertEqual(AuditPayload.replyLimit(hasContext: false), 4_000)
        XCTAssertEqual(AuditPayload.replyLimit(hasContext: true), 12_000)
        let big = TableFix.json(longFindings(count: 8, textBytes: 400))
        XCTAssertGreaterThan(big.utf8.count, 4_000); XCTAssertLessThan(big.utf8.count, 12_000)
        XCTAssertThrowsError(try TableJSON.parse(big, as: AuditPayload.self))
        XCTAssertNoThrow(try TableJSON.parse(big, as: AuditPayload.self, limit: 12_000))
        XCTAssertThrowsError(try TableJSON.parse(String(repeating: " ", count: 12_001) + big, as: AuditPayload.self, limit: 12_000))
        let charter = TableCharter.make(question: "Review it.", mode: .plan)
        let edit = EditPayload(answer: "Answer")
        let withContext = TablePrompts.audit(charter: charter, document: edit, context: "CODE CONTEXT\nx\nEND CODE CONTEXT",
                                          replyLimit: AuditPayload.maxContextReplyBytes)
        XCTAssertTrue(withContext.contains("one line each"), withContext)
        XCTAssertTrue(withContext.contains("<label>:<line>"))
        XCTAssertTrue(withContext.contains("12,000 bytes"), withContext)
        XCTAssertFalse(TablePrompts.audit(charter: charter, document: edit).contains("one line each"))
    }

    private func auditFake(_ payload: AuditPayload) -> TableFake {
        let standard = TableFake.standard()
        let reply = TableFix.json(payload)
        return TableFake { req in req.stage == .audit ? TableFake.reply(reply, req) : try standard(req) }
    }

    func testALongAuditReplyPassesWithCodeContextAndPausesWithout() async throws {
        let context = try smallContext()
        let payload = longFindings(count: 8, textBytes: 400)
        let reply = TableFix.json(payload)
        XCTAssertGreaterThan(reply.utf8.count, 4_000)
        let fake = auditFake(payload)
        let plan = try TablePlan(sessionID: UUID(), question: "Review the code.", setup: TableFix.balanced(rounds: 1, maxCalls: 30), codeContext: context)
        let run = await TableEngine(client: fake, costEstimate: TableFix.priced).execute(plan: plan)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        XCTAssertEqual(run.audit?.findings.count, 8)
        let requests = await fake.requests
        XCTAssertEqual(requests.filter { $0.stage == .audit }.map(\.maxReplyBytes), [12_000])
        XCTAssertTrue(requests.first { $0.stage == .audit }?.prompt.contains("one line each") == true)
        XCTAssertTrue(requests.contains { $0.stage == .fix }, "the long findings reached the fix")
        // The same reply with no code context is over the 4,000-byte bound, as before.
        let plainFake = auditFake(payload)
        let plain = await TableEngine(client: plainFake, costEstimate: TableFix.priced)
            .execute(plan: try TablePlan(sessionID: UUID(), question: "Review the code.", setup: TableFix.balanced(rounds: 1, maxCalls: 30)))
        XCTAssertEqual(plain.state, .paused, plain.error ?? "")
        XCTAssertEqual(plain.pause?.code, "invalidReply")
        let plainRequests = await plainFake.requests
        XCTAssertEqual(plainRequests.filter { $0.stage == .audit }.map(\.maxReplyBytes), [4_000, 4_000])
        XCTAssertFalse(plainRequests.first { $0.stage == .audit }?.prompt.contains("one line each") == true)
    }

    func testTheFixPromptWithTheLargestAuditReplyStaysInsideTheEstimateAndTheLimit() async throws {
        // Twenty findings of about 570 bytes: the largest findings list a 12,000-byte reply can hold.
        let payload = longFindings(count: 20, textBytes: 250)
        XCTAssertLessThanOrEqual(TableFix.json(payload).utf8.count, 12_000)
        XCTAssertGreaterThan(TableFix.json(payload).utf8.count, 11_000)
        let context = try smallContext()
        let fake = auditFake(payload)
        let plan = try TablePlan(sessionID: UUID(), question: "Review the code.", setup: TableFix.balanced(rounds: 1, maxCalls: 30), codeContext: context)
        let run = await TableEngine(client: fake, costEstimate: TableFix.priced).execute(plan: plan)
        XCTAssertEqual(run.state, .complete, run.error ?? "")
        let fixRequests = await fake.requests
        let fix = try XCTUnwrap(fixRequests.first { $0.stage == .fix })
        let findingsBlock = try XCTUnwrap(fix.prompt.range(of: "AUDIT FINDINGS:\n"))
        let findingsBytes = fix.prompt[findingsBlock.upperBound...].components(separatedBy: "\n\nRevise the document once").first!.utf8.count
        XCTAssertLessThanOrEqual(findingsBytes, TablePlan.findingsBytes(hasContext: true))
        XCTAssertLessThanOrEqual(fix.prompt.utf8.count, plan.worstCaseEditPromptBytes)
        // The estimate grew by the larger findings allowance, and the worst case still fits 200,000 bytes.
        XCTAssertEqual(TablePlan.findingsBytes(hasContext: false), 12_000)
        XCTAssertEqual(TablePlan.findingsBytes(hasContext: true), 12_960)
        // Worst case: four seats, two rounds, 200k windows, a full 64,000-byte folder pack, a long question.
        let root = try folder()
        for i in 0..<20 { try write(root, "s\(i).gd", (0..<120).map { "func step_\($0)_\(i)():\n\tpass  # gameplay detail" }.joined(separator: "\n") + "\n") }
        let scan = try TableFolderScan.walk(root)
        var picks = Set<String>()
        for file in scan.files { picks.insert(file.label); if (try? scan.pack(picks: picks)) == nil { picks.remove(file.label) } }
        let pack = try scan.pack(picks: picks)
        let windows = ["claude-opus-5-5": 200_000, "gpt-6.2-sol": 200_000, "moonshotai/kimi-k3.1-pro": 262_144, "google/gemini-4-carbon": 1_000_000,
                       "claude-fable-5-2": 200_000, "gpt-6.2-astra": 200_000, "google/gemini-4-hydrogen": 1_000_000]
        let setup = TableSetup(mode: .plan, tier: .balanced, drafters: [TableFix.opus, TableFix.sol, TableFix.kimi, TableFix.carbon],
                               editorPool: [TableFix.fable, TableFix.astra], auditorPool: [TableFix.hydrogen], challengeRounds: 2,
                               limits: TableLimits(maxCalls: 48))
        let question = String(repeating: "Review the project structure and the risks. ", count: 185)
        let worst = try TablePlan(sessionID: UUID(), question: question, setup: setup, codeContext: pack, contextWindows: windows)
        XCTAssertEqual(worst.promptLimit, 200_000)
        XCTAssertLessThanOrEqual(worst.worstCaseEditPromptBytes, 200_000)
    }

    func testPreflightCountsTheLargerAuditReplyOnlyWithContext() {
        let setup = TableFix.balanced(rounds: 1)
        let base = TablePreflight.estimate(setup: setup, registry: [], monthSpentUSD: 0, keyLimitRemainingUSD: 100)
        let with = TablePreflight.estimate(setup: setup, registry: [], monthSpentUSD: 0, keyLimitRemainingUSD: 100, contextBytes: 20_000)
        let audit = { (e: PreflightEstimate) in e.lines.first { $0.model == TableFix.hydrogen.model }! }
        XCTAssertEqual(audit(with).outputTokens - audit(base).outputTokens, 1_100, "audit output allowance grows from 400 to 1,500 tokens")
    }

    // MARK: 2. Changed files in a shared folder

    /// A folder too big for the whole-project pack: twenty files, a few ticked in full, the rest outline only.
    private func mapPack(in root: URL) throws -> (scan: TableFolderScan, pack: TableCodeContext) {
        for i in 0..<20 {
            try write(root, "scripts/s\(i).gd", (0..<120).map { "func step_\($0)_\(i)():\n\tpass  # some gameplay detail line" }.joined(separator: "\n") + "\n")
        }
        let scan = try TableFolderScan.walk(root)
        let pack = try scan.pack(picks: ["scripts/s0.gd", "scripts/s1.gd"])
        XCTAssertNotNil(pack.map); XCTAssertEqual(pack.entries.count, 2)
        return (scan, pack)
    }

    func testRecheckStopsOnlyForAFileSentInFull() throws {
        let root = try folder()
        let (scan, pack) = try mapPack(in: root)
        XCTAssertEqual(try TableSourceRecheck.check(sources: scan.sources, context: pack), TableSourceRecheck())
        // A map-only file changed: a note, no stop.
        try write(root, "scripts/s7.gd", "func changed():\n\tpass\n")
        let mapOnly = try TableSourceRecheck.check(sources: scan.sources, context: pack)
        XCTAssertFalse(mapOnly.blocksRun)
        XCTAssertEqual(mapOnly.mapOnlyChanged, ["scripts/s7.gd"])
        XCTAssertTrue(mapOnly.note?.contains("scripts/s7.gd") == true, mapOnly.note ?? "")
        // A map-only file gone: the same.
        try FileManager.default.removeItem(at: root.appendingPathComponent("scripts/s9.gd"))
        XCTAssertEqual(try TableSourceRecheck.check(sources: scan.sources, context: pack).mapOnlyChanged, ["scripts/s7.gd", "scripts/s9.gd"])
        // A file in full changed: stop, naming it.
        try write(root, "scripts/s1.gd", "func changed():\n\tpass\n")
        let full = try TableSourceRecheck.check(sources: scan.sources, context: pack)
        XCTAssertTrue(full.blocksRun); XCTAssertEqual(full.fullChanged, ["scripts/s1.gd"])
        // A file in full gone: stop as well.
        try FileManager.default.removeItem(at: root.appendingPathComponent("scripts/s0.gd"))
        XCTAssertTrue(try TableSourceRecheck.check(sources: scan.sources, context: pack).blocksRun)
    }

    func testTheRecheckListsAtMostTenMapOnlyFiles() throws {
        let root = try folder()
        let (scan, pack) = try mapPack(in: root)
        for i in 2..<16 { try write(root, "scripts/s\(i).gd", "func changed_\(i)():\n\tpass\n") }
        let result = try TableSourceRecheck.check(sources: scan.sources, context: pack)
        XCTAssertEqual(result.mapOnlyChanged.count, 10); XCTAssertEqual(result.mapOnlyMore, 4)
        XCTAssertTrue(result.note?.contains("and 4 more") == true)
        XCTAssertFalse(result.blocksRun)
    }

    func testTheRecheckHonoursCancellation() async throws {
        let root = try folder()
        let (scan, pack) = try mapPack(in: root)
        let sources = scan.sources
        let task = Task.detached { () -> Bool in
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 1_000_000) }
            do { _ = try TableSourceRecheck.check(sources: sources, context: pack); return false } catch is CancellationError { return true } catch { return false }
        }
        task.cancel()
        let cancelled = await task.value
        XCTAssertTrue(cancelled)
    }

    @MainActor private func controllerFixture() throws -> (TableController, RoundtableLibrary, URL) {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Table M14 ctl \(UUID())")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        roots.append(root)
        let library = RoundtableLibrary(root: root)
        library.editInputs(prompt: "Review the project.", mode: "quick", objective: "plan")
        return (TableController(environment: .fixture(pause: false, delayNanos: 0)), library, root)
    }
    @MainActor private func settle(_ table: TableController) async throws {
        for _ in 0..<1200 {
            if !table.fileChecking, !table.isRunning, table.run == nil || [.complete, .failed, .paused].contains(table.run!.state) { return }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTFail("did not settle")
    }

    @MainActor func testANewRunGoesOnWhenOnlyAMapFileChangedAndRecordsANote() async throws {
        let (table, library, _) = try controllerFixture()
        let code = try folder()
        let (scan, pack) = try mapPack(in: code)
        await table.suggestTable()
        try table.useCodeContext(pack, sources: scan.sources)
        await table.convene(library: library)
        XCTAssertNotNil(table.pendingPlan, table.error ?? "")
        try write(code, "scripts/s5.gd", "func changed():\n\tpass\n")
        table.approve()
        XCTAssertTrue(table.fileChecking, "the check runs off the main thread")
        XCTAssertNil(table.run, "nothing has started yet")
        try await settle(table)
        XCTAssertEqual(table.run?.state, .complete, table.run?.error ?? table.error ?? "")
        XCTAssertTrue(table.run?.notes.contains { $0.contains("scripts/s5.gd") && $0.contains("project map") } == true, "\(table.run?.notes ?? [])")
        XCTAssertEqual(table.run?.codeContext, pack, "the run carries the packed text, not a reread")
    }

    @MainActor func testANewRunStopsWhenAFileSentInFullChanged() async throws {
        let (table, library, _) = try controllerFixture()
        let code = try folder()
        let (scan, pack) = try mapPack(in: code)
        await table.suggestTable()
        try table.useCodeContext(pack, sources: scan.sources)
        await table.convene(library: library)
        try write(code, "scripts/s0.gd", "func changed():\n\tpass\n")
        table.approve()
        try await settle(table)
        XCTAssertNil(table.run, "no run started")
        XCTAssertTrue(table.error?.contains("changed") == true, table.error ?? "")
    }

    // MARK: 3. Local seats with code context

    func testPreflightWarnsWhenALocalSeatCouldPassItsLimit() throws {
        let setup = TableFix.privateTier()
        XCTAssertTrue(TablePreflight.estimate(setup: setup, registry: [], monthSpentUSD: 0, keyLimitRemainingUSD: nil).warnings.isEmpty, "no context, no warning")
        let estimate = TablePreflight.estimate(setup: setup, registry: [], monthSpentUSD: 0, keyLimitRemainingUSD: nil, contextBytes: 8_000)
        let editor = TableFix.privateTier().editorPool[0]
        let worst = TablePreflight.worstCasePromptBytes(setup: setup, seat: editor, contextBytes: 8_000)
        XCTAssertGreaterThan(worst, LocalTableTurn.maxPromptBytes)
        let warning = try XCTUnwrap(estimate.warnings.first { $0.contains("qwen3.5:35b") }, "\(estimate.warnings)")
        XCTAssertTrue(warning.contains(worst.grouped), warning)
        XCTAssertTrue(warning.contains(LocalTableTurn.maxPromptBytes.grouped), warning)
        XCTAssertEqual(estimate.warnings.filter { $0.contains("qwen3.5:35b") }.count, 1, "one line per model")
        // The drafter-only seat's largest prompt is smaller and fits.
        let gemma = setup.drafters[1]
        XCTAssertLessThanOrEqual(TablePreflight.worstCasePromptBytes(setup: setup, seat: gemma, contextBytes: 8_000), LocalTableTurn.maxPromptBytes)
        XCTAssertFalse(estimate.warnings.contains { $0.contains("gemma4:26b") })
        // A warning, not a refusal: the plan is still made, and cloud seats raise none.
        let context = try smallContext()
        XCTAssertNoThrow(try TablePlan(sessionID: UUID(), question: "Review the code.", setup: setup, codeContext: context))
        let cloud = TablePreflight.estimate(setup: TableFix.fast(), registry: [], monthSpentUSD: 0, keyLimitRemainingUSD: nil, contextBytes: 8_000)
        XCTAssertFalse(cloud.warnings.contains { $0.contains("local") })
    }

    func testTheCallTimeLocalLimitIsUnchanged() {
        XCTAssertEqual(LocalTableTurn.maxPromptBytes, 48 * 1024)
    }

    // MARK: 4. Subscription windows

    func testTheSeedRecordsAWindowForEverySubscriptionModel() {
        let subs = ModelRegistry.seedModels.filter { $0.privacyClass == "subscription" }
        XCTAssertEqual(subs.count, 7)
        for model in subs { XCTAssertEqual(model.contextTokens, 200_000, model.id) }
        XCTAssertEqual(ModelRegistry.subscriptionContextTokens, TableCodeContext.largeWindowTokens)
        XCTAssertTrue(ModelRegistry.seedModels.filter { $0.provider == .ollama }.allSatisfy { $0.contextTokens == 0 })
    }

    func testEligibilityReadsTheRegistryAndAssumesNothing() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Registry M14 \(UUID()).sqlite")
        roots.append(url)
        let registry = try await ModelRegistry(fileURL: url)
        let windows = Dictionary(try await registry.snapshot().map { ($0.id, $0.contextTokens) }, uniquingKeysWith: { max($0, $1) })
        XCTAssertEqual(windows["claude-opus-5-5"], 200_000)
        XCTAssertEqual(windows["gpt-6.2-sol"], 200_000)
        let setup = TableSetup(mode: .review, tier: .balanced, drafters: [TableFix.opus, TableFix.sol], editorPool: [TableFix.opus],
                               fixedEditor: true, limits: TableLimits(maxCalls: 12))
        let context = try smallContext()
        XCTAssertEqual(try TablePlan(sessionID: UUID(), question: "Q", setup: setup, codeContext: context, contextWindows: windows).promptLimit, 200_000)
        XCTAssertEqual(try TablePlan(sessionID: UUID(), question: "Q", setup: setup, codeContext: context, contextWindows: [:]).promptLimit, 120_000,
                       "a registry that does not know the window gets no larger limit")
        var small = windows; small["claude-opus-5-5"] = 100_000
        XCTAssertEqual(try TablePlan(sessionID: UUID(), question: "Q", setup: setup, codeContext: context, contextWindows: small).promptLimit, 120_000)
    }

    func testAnOlderRegistryWithZeroWindowsIsFilledInWithoutChangingItsVersion() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Registry M14 old \(UUID()).sqlite")
        roots.append(url)
        _ = try await ModelRegistry(fileURL: url)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "UPDATE models SET context_tokens = 0 WHERE privacy_class = 'subscription'", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let reopened = try await ModelRegistry(fileURL: url)
        let models = try await reopened.snapshot()
        for model in models where model.privacyClass == "subscription" { XCTAssertEqual(model.contextTokens, 200_000, model.id) }
        XCTAssertEqual(models.first { $0.id == "qwen3.5:35b" }?.contextTokens, 0, "local models are untouched")
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &stmt, nil)
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW); XCTAssertEqual(sqlite3_column_int(stmt, 0), 1)
        sqlite3_finalize(stmt); sqlite3_close(db)
    }
}
