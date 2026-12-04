import XCTest
@testable import BeanieKitCore

/// Claude CLI discovery, local readiness with retries, and memory notes in the seat picker.
@MainActor
final class TableEnvironmentTests: XCTestCase {
    private let gib = LocalMemoryFit.gib

    // MARK: Claude candidates

    func testCandidatesAreDedupedByRealFileAndPersistedPathComesFirst() throws {
        let fm = FileManager.default
        let home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("claude-home-\(UUID())")
        defer { try? fm.removeItem(at: home) }
        let real = home.appendingPathComponent("real/claude")
        let local = home.appendingPathComponent(".local/bin/claude")
        let ext = home.appendingPathComponent(".vscode/extensions/anthropic.claude-code-1.0.0-darwin-arm64/resources/native-binary/claude")
        for url in [real, local, ext] { try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) }
        try Data("x".utf8).write(to: real)
        try fm.createSymbolicLink(at: local, withDestinationURL: real)
        try fm.createSymbolicLink(at: ext, withDestinationURL: real)
        let defaults = UserDefaults(suiteName: "claude-candidates-\(UUID())")!
        let exists: (String) -> Bool = { $0.hasPrefix(home.path) && fm.fileExists(atPath: $0) }
        XCTAssertEqual(LiveExecutables.claudeCandidates(home: home, defaults: defaults, isExecutable: exists), [local.path])
        defaults.set(ext.path, forKey: LiveExecutables.claudePathKey)
        XCTAssertEqual(LiveExecutables.claudeCandidates(home: home, defaults: defaults, isExecutable: exists), [ext.path])
        defaults.set("/gone/claude", forKey: LiveExecutables.claudePathKey)
        XCTAssertEqual(LiveExecutables.claudeCandidates(home: home, defaults: defaults, isExecutable: exists), [local.path])
        // Review note 13: a remembered path that is not a place Claude Code installs to is ignored, even if it exists.
        defaults.set(real.path, forKey: LiveExecutables.claudePathKey)
        XCTAssertEqual(LiveExecutables.claudeCandidates(home: home, defaults: defaults, isExecutable: exists), [local.path])
    }

    func testDiscoveryStopsAtFirstPassAndRemembersIt() async {
        var asked: [String] = [], remembered: [String] = []
        let found = await ClaudeDiscovery.discover(candidates: ["/a/claude", "/b/claude", "/c/claude"], probe: { path in
            asked.append(path)
            return path == "/b/claude" ? .init(path: path, ok: true, reason: "") : .init(path: path, ok: false, reason: "not signed in")
        }, remember: { remembered.append($0) })
        XCTAssertEqual(found.chosen, "/b/claude")
        XCTAssertEqual(asked, ["/a/claude", "/b/claude"])
        XCTAssertEqual(remembered, ["/b/claude"])
        XCTAssertNil(found.unavailableReason)
        XCTAssertEqual(found.line, "Claude CLI: /b/claude")
    }

    func testNoSignedInClaudeListsWhatWasChecked() async {
        let found = await ClaudeDiscovery.discover(candidates: ["/a/claude", "/b/claude"], probe: {
            .init(path: $0, ok: false, reason: $0 == "/a/claude" ? "not signed in" : "did not answer in time")
        })
        XCTAssertNil(found.chosen)
        XCTAssertEqual(found.unavailableReason, "No signed-in Claude CLI found. Checked: /a/claude (not signed in), /b/claude (did not answer in time). To sign in, run `/a/claude auth login` in Terminal.")
        XCTAssertEqual(found.line, "Claude CLI: none signed in (found /a/claude, /b/claude)")
    }

    func testProbeOutputIsReducedToAFixedReason() {
        func parse(_ output: String, _ status: ScriptStatus = .succeeded) -> ClaudeDiscovery.Candidate {
            ClaudeDiscovery.parse(ScriptResult(status: status, exitCode: 0, output: output, truncated: false), path: "/x/claude")
        }
        XCTAssertTrue(parse("{\"ok\":true,\"plan\":\"max\"}").ok)
        XCTAssertEqual(parse("{\"ok\":false,\"reason\":\"not signed in\"}").reason, "not signed in")
        let junk = parse("sk-secret-token please log in")
        XCTAssertFalse(junk.ok); XCTAssertFalse(junk.reason.contains("secret"))
        XCTAssertEqual(parse("", .timedOut).reason, "did not answer in time")
    }

    func testControllerUsesTheChosenClaudePathAndShowsWhyWhenNoneWorks() async {
        var environment = TableEnvironment.fixture(delayNanos: 0)
        environment.claudeDiscovery = { _ in ClaudeDiscovery(chosen: nil, candidates: [.init(path: "/a/claude", ok: false, reason: "not signed in")]) }
        let table = TableController(environment: environment)
        await table.refreshEnvironment()
        let claude = table.modelChoices.first { $0.provider == .claude }
        XCTAssertEqual(claude?.unavailableReason, "No signed-in Claude CLI found. Checked: /a/claude (not signed in). To sign in, run `/a/claude auth login` in Terminal.")
        environment.claudeDiscovery = { _ in .fixture(path: "/b/claude") }
        let ok = TableController(environment: environment)
        await ok.refreshEnvironment()
        XCTAssertEqual(ok.claudeDiscovery.line, "Claude CLI: /b/claude")
        XCTAssertNil(ok.modelChoices.first { $0.provider == .claude }?.unavailableReason)
    }

    // MARK: Local status

    private func readiness(reachable: Bool = true, cloudDisabled: Bool = true, models: [LocalModel] = []) -> LocalReadiness {
        var r = LocalReadiness()
        r.ollama = reachable ? "Service reachable" : "Unavailable or invalid local service"
        r.cloudDisabled = cloudDisabled; r.models = models
        return r
    }

    func testLocalStatusDerivation() {
        XCTAssertEqual(LocalStatus.from(readiness(reachable: false)), .unreachable)
        XCTAssertEqual(LocalStatus.from(readiness(reachable: false, cloudDisabled: true)), .unreachable)
        XCTAssertEqual(LocalStatus.from(readiness(cloudDisabled: false)), .cloudOn)
        XCTAssertEqual(LocalStatus.from(readiness()), .ready)
    }

    func testReasonPriority() {
        XCTAssertEqual(LocalStatus.unreachable.reason(model: "m", installed: true), "Ollama isn't running or didn't answer. Open Ollama, then press Check again.")
        XCTAssertTrue(LocalStatus.cloudOn.reason(model: "m", installed: false)!.hasPrefix("Ollama's cloud features are on, so local seats are off."))
        XCTAssertEqual(LocalStatus.ready.reason(model: "qwen3.5:9b", installed: false), "Not installed. Run: ollama pull qwen3.5:9b")
        XCTAssertNil(LocalStatus.ready.reason(model: "m", installed: true))
    }

    private final class Sequence: @unchecked Sendable {
        private let lock = NSLock(); private var items: [LocalReadiness]; private(set) var calls = 0
        init(_ items: [LocalReadiness]) { self.items = items }
        func next() -> LocalReadiness { lock.lock(); defer { lock.unlock() }; calls += 1; return items.count > 1 ? items.removeFirst() : items[0] }
    }

    func testRetryStopsAsSoonAsOllamaAnswers() async {
        let good = TableFixture.localReadiness
        let sequence = Sequence([readiness(reachable: false), readiness(reachable: false), good, readiness(reachable: false)])
        var environment = TableEnvironment.fixture(delayNanos: 0)
        environment.localReadiness = { sequence.next() }
        environment.localBackoff = [0, 0, 0, 0]
        let table = TableController(environment: environment)
        await table.recheckLocal()
        XCTAssertEqual(table.localStatus, .ready)
        XCTAssertEqual(sequence.calls, 3)
    }

    func testRetryGivesUpAfterTheBackoffAndRecheckStartsOver() async {
        let sequence = Sequence([readiness(reachable: false)])
        var environment = TableEnvironment.fixture(delayNanos: 0)
        environment.localReadiness = { sequence.next() }
        environment.localBackoff = [0, 0, 0, 0]
        let table = TableController(environment: environment)
        await table.refreshEnvironment()
        await table.waitForLocal()
        XCTAssertEqual(sequence.calls, 5)
        await table.recheckLocal()
        XCTAssertEqual(table.localStatus, .unreachable)
        XCTAssertEqual(sequence.calls, 10)
        let ollama = table.modelChoices.first { $0.provider == .ollama }
        XCTAssertEqual(ollama?.unavailableReason, LocalStatus.unreachableReason)
    }

    func testRefreshRetriesInTheBackgroundAndCloudOnBlocksLocalSeats() async {
        let sequence = Sequence([readiness(reachable: false), readiness(cloudDisabled: false, models: TableFixture.localModels)])
        var environment = TableEnvironment.fixture(delayNanos: 0)
        environment.localReadiness = { sequence.next() }
        environment.localBackoff = [0]
        let table = TableController(environment: environment)
        await table.refreshEnvironment()
        await table.waitForLocal()
        XCTAssertEqual(table.localStatus, .cloudOn)
        XCTAssertEqual(table.modelChoices.first { $0.model == "qwen3.5:35b" }?.unavailableReason, LocalStatus.cloudOnReason)
    }

    // MARK: Memory notes

    func testPickerMarksTooLargeModelsUnavailableAndTightOnesWarned() async {
        var environment = TableEnvironment.fixture(delayNanos: 0)
        let fit = LocalMemoryFit(totalBytes: 32 * gib, workingSetBytes: 24_960 * gib / 1000, freeNowBytes: 10 * gib)
        let q35 = LocalModel(name: "qwen3.5:35b", digest: String(repeating: "ab", count: 32), bytes: 21_904_000_000, localWeights: true)
        let gemma = LocalModel(name: "gemma4:26b", digest: String(repeating: "cd", count: 32), bytes: 30_000_000_000, localWeights: true)
        let q9 = LocalModel(name: "qwen3.5:9b", digest: String(repeating: "ef", count: 32), bytes: 7_640_000_000, localWeights: true)
        environment.localReadiness = { var r = LocalReadiness(); r.ollama = "Service reachable"; r.cloudDisabled = true; r.models = [q35, gemma, q9]; return r }
        environment.memoryFit = { fit }
        let table = TableController(environment: environment)
        await table.refreshEnvironment()
        let choices = table.modelChoices
        let tight = choices.first { $0.model == "qwen3.5:35b" }
        XCTAssertNil(tight?.unavailableReason)
        XCTAssertEqual(tight?.note, fit.note(model: "qwen3.5:35b", weights: q35.bytes))
        XCTAssertTrue(tight?.note?.contains("free now") ?? false)
        let large = choices.first { $0.model == "gemma4:26b" }
        XCTAssertEqual(large?.unavailableReason, fit.note(model: "gemma4:26b", weights: gemma.bytes))
        XCTAssertTrue(large?.unavailableReason?.contains("at most") ?? false)
        let fits = choices.first { $0.model == "qwen3.5:9b" }
        XCTAssertNil(fits?.unavailableReason); XCTAssertNil(fits?.note)
    }

    // MARK: Approval line

    func testApprovalMemoryLines() throws {
        func setup(_ models: [LocalModel]) throws -> TableSetup {
            try TablePresets.setup(tier: .private, mode: .plan, project: .general, registry: ModelRegistry.seedModels, local: models)
        }
        let q35 = LocalModel(name: "qwen3.5:35b", digest: String(repeating: "ab", count: 32), bytes: 21_904_000_000, localWeights: true)
        let gemma = LocalModel(name: "gemma4:26b", digest: String(repeating: "cd", count: 32), bytes: 16_150_000_000, localWeights: true)
        let two = try setup([q35, gemma])
        let roomy = LocalMemoryFit(totalBytes: 128 * gib, workingSetBytes: 96 * gib, freeNowBytes: 96 * gib)
        let lines = TableMemoryText.approvalLines(setup: two, fit: roomy)
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].contains("(~25 GB)") && lines[0].contains("(~19 GB)"), lines[0])
        XCTAssertTrue(lines[0].hasPrefix("Loads ") && lines[0].hasSuffix(", one at a time.") && lines[0].contains(" and "))
        let tight = LocalMemoryFit(totalBytes: 32 * gib, workingSetBytes: 24_960 * gib / 1000, freeNowBytes: 10 * gib)
        let warned = TableMemoryText.approvalLines(setup: two, fit: tight)
        XCTAssertEqual(warned.count, 2)
        XCTAssertEqual(warned[1], "About 11 GB is free now, so macOS will move other apps to disk while the larger one loads.")
        var one = two
        one.drafters = [two.drafters[0], two.drafters[0]]
        let single = TableMemoryText.approvalLines(setup: one, fit: roomy)
        XCTAssertEqual(single.count, 1)
        XCTAssertFalse(single[0].contains(" and ")); XCTAssertTrue(single[0].hasSuffix(")."))
        let cloud = try TablePresets.setup(tier: .fast, mode: .plan, project: .general, registry: ModelRegistry.seedModels, local: [])
        XCTAssertTrue(TableMemoryText.approvalLines(setup: cloud, fit: roomy).isEmpty)
    }
}
