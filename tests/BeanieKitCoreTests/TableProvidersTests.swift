import XCTest
@testable import BeanieKitCore

private struct FakeSecrets: SecretReading {
    let key: String?
    func openRouterKey() -> String? { key }
}
private struct StatusSecrets: SecretReading {
    let status: KeyStatus
    var delay: UInt32 = 0
    func openRouterKey() -> String? { nil }
    func openRouterKeyStatus() -> KeyStatus { if delay > 0 { sleep(delay) }; return status }
}
private final class CountingSecrets: SecretReading, @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    var reads: Int { lock.lock(); defer { lock.unlock() }; return n }
    func openRouterKey() -> String? { lock.lock(); n += 1; lock.unlock(); return "sk-or-v1-counted" }
}
/// Slow, counting reader that remembers which thread ran it.
private final class SlowSecrets: SecretReading, @unchecked Sendable {
    private let lock = NSLock(); private var n = 0; private var names: [String] = []; private var cooperative = false
    let delayMicros: UInt32; let status: KeyStatus
    init(delayMicros: UInt32, status: KeyStatus = .found("sk-or-v1-slow")) { self.delayMicros = delayMicros; self.status = status }
    var reads: Int { lock.lock(); defer { lock.unlock() }; return n }
    var threadNames: [String] { lock.lock(); defer { lock.unlock() }; return names }
    func openRouterKey() -> String? { nil }
    func openRouterKeyStatus() -> KeyStatus {
        lock.lock(); n += 1; names.append(Thread.current.name ?? ""); lock.unlock()
        usleep(delayMicros)
        return status
    }
}
private final class KeyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: (Double?, Double?)?
    func set(_ a: Double?, _ b: Double?) { lock.lock(); value = (a, b); lock.unlock() }
    func get() -> (Double?, Double?)? { lock.lock(); defer { lock.unlock() }; return value }
}
/// Fake process runner: records every ProcessRequest and writes the scripted reply into the call folder.
private final class FakeRunner: @unchecked Sendable {
    struct Seen { let request: ProcessRequest; let requestJSON: [String: Any]; let folder: URL }
    private let lock = NSLock()
    private var seen: [Seen] = []
    var reply: [String: Any]?
    var replyBytes: Int?
    var hardLink = false
    var status: ScriptStatus = .succeeded
    var output = "{\"state\":\"complete\"}"
    func calls() -> [Seen] { lock.lock(); defer { lock.unlock() }; return seen }
    func run(_ request: ProcessRequest) async -> ScriptResult {
        let path = request.arguments[request.arguments.firstIndex(of: "--request")! + 1]
        let file = URL(fileURLWithPath: path)
        let json = (try? JSONSerialization.jsonObject(with: Data(contentsOf: file))) as? [String: Any] ?? [:]
        lock.lock(); seen.append(Seen(request: request, requestJSON: json, folder: file.deletingLastPathComponent())); lock.unlock()
        let target = file.deletingLastPathComponent().appendingPathComponent("reply.json")
        if status == .succeeded, let reply, var data = try? JSONSerialization.data(withJSONObject: reply) {
            if let replyBytes { data = Data(repeating: 0x20, count: replyBytes) + data }
            try? data.write(to: target)
            if hardLink { try? FileManager.default.linkItem(at: target, to: target.deletingLastPathComponent().appendingPathComponent("alias")) }
        }
        return ScriptResult(status: status, exitCode: status == .succeeded ? 0 : 1, output: output, truncated: false)
    }
}

final class TableProvidersTests: XCTestCase {
    private let secretKey = "sk-or-v1-SECRET-KEY-VALUE-1234567890"
    private let digest = String(repeating: "a", count: 64)

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("table-providers-\(UUID().uuidString)").resolvingSymlinksInPath()
        for marker in Workspace.markers + ["roundtable/team_turn.py", "roundtable/api_turn.py"] {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("#\n".utf8).write(to: file)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
    /// OpenRouter seats need a registry (the allowlist lives there), so every client gets a seeded one unless `noRegistry`.
    private func seededRegistry() -> ModelRegistry? { try? ModelRegistry(fileURL: RegFix.tempFile()) }
    private func client(_ root: URL, _ runner: FakeRunner, key: String? = nil, registry: ModelRegistry? = nil, noRegistry: Bool = false,
                        local: LocalTableTurn = LocalTableTurn(), status: KeyBox? = nil) -> TableCallClient {
        TableCallClient(root: root, claude: "/usr/bin/true", codex: "/usr/bin/true", secrets: FakeSecrets(key: key),
                        registry: registry ?? (noRegistry ? nil : seededRegistry()), local: local,
                        onKeyStatus: status.map { box in { @Sendable a, b in box.set(a, b) } }, runner: { await runner.run($0) })
    }
    private func request(_ seat: TableSeat, stage: TableStage = .draft, run: UUID = UUID(), index: Int = 0, maxReply: Int = 4000, timeout: Int = 400,
                         effort: Effort = .medium, prompt: String = "Plan the thing.") -> TableCallRequest {
        TableCallRequest(runID: run, sessionID: UUID(), callIndex: index, stage: stage, seat: seat, prompt: prompt, effort: effort,
                         maxReplyBytes: maxReply, timeoutSeconds: timeout)
    }
    private func tableError(_ body: () async throws -> TableCallReply) async -> TableCallError? {
        do { _ = try await body(); return nil } catch { return error as? TableCallError }
    }

    // MARK: deadline

    func testTableDeadlineAllowsSixHundredButClassicStaysAtThreeHundred() throws {
        XCTAssertNoThrow(try ExecutionDeadline(tableCallSeconds: 600))
        XCTAssertThrowsError(try ExecutionDeadline(tableCallSeconds: 601))
        XCTAssertThrowsError(try ExecutionDeadline(tableCallSeconds: 0))
        XCTAssertThrowsError(try ExecutionDeadline(seconds: 301))
        XCTAssertNoThrow(try ExecutionDeadline(seconds: 300))
    }

    // MARK: subscriptions

    func testSubscriptionRequestIsV2AndAcceptsFableModel() async throws {
        let root = try makeRoot(), runner = FakeRunner()
        runner.reply = ["response": "hello", "tokens": 30, "inputTokens": 10, "outputTokens": 20, "model": "claude-fable-5-2", "warnings": ["w"]]
        let reply = try await client(root, runner).call(request(TableFix.fable))
        XCTAssertEqual(reply.text, "hello"); XCTAssertEqual(reply.tokens, 30); XCTAssertEqual(reply.inputTokens, 10)
        XCTAssertEqual(reply.outputTokens, 20); XCTAssertEqual(reply.warnings, ["w"]); XCTAssertNil(reply.costUSD)
        let call = try XCTUnwrap(runner.calls().first)
        XCTAssertEqual(call.requestJSON["version"] as? Int, 2)
        XCTAssertEqual(call.requestJSON["provider"] as? String, "claude")
        XCTAssertEqual(call.requestJSON["model"] as? String, "claude-fable-5-2")
        XCTAssertEqual(call.requestJSON["executable"] as? String, "/usr/bin/true")
        XCTAssertEqual(call.requestJSON["effort"] as? String, "medium")
        XCTAssertEqual(call.requestJSON["maxReplyBytes"] as? Int, 4000)
        XCTAssertEqual(call.requestJSON["timeout"] as? Int, 400)
        XCTAssertNotNil(call.requestJSON["deadlineNanoseconds"]); XCTAssertNotNil(call.requestJSON["bootSessionID"])
        XCTAssertNil(call.request.environment?["BEANIEKIT_OPENROUTER_KEY"])
        XCTAssertTrue(call.request.isolatedProcessGroup)
        XCTAssertTrue(call.folder.path.contains("/local-data/roundtable/team-turns/"))
    }

    func testSubscriptionFailureUsesErrorCodeAndSummary() async throws {
        let root = try makeRoot(), runner = FakeRunner()
        runner.status = .failed
        runner.output = #"{"error":"x","errorCode":"quotaOrBilling"}"#
        let error = await tableError { try await client(root, runner).call(request(TableFix.opus)) }
        XCTAssertEqual(error?.code, "quotaOrBilling")
        XCTAssertEqual(error?.message, SubscriptionFailureSummary.message(from: Data(runner.output.utf8)))
        XCTAssertNil(error?.retryAfterSeconds)
    }

    func testFolderIsNeverReusedAndReplyBoundsAreEnforced() async throws {
        let root = try makeRoot(), runner = FakeRunner()
        runner.reply = ["response": "ok", "warnings": []]
        let id = UUID()
        _ = try await client(root, runner).call(request(TableFix.opus, run: id, index: 3))
        let again = await tableError { try await client(root, runner).call(request(TableFix.opus, run: id, index: 3)) }
        XCTAssertEqual(again?.code, "requestRejected")
        XCTAssertEqual(runner.calls().count, 1)
        _ = try await client(root, runner).call(request(TableFix.opus, run: id, index: 4))

        runner.replyBytes = 121_000
        let big = await tableError { try await client(root, runner).call(request(TableFix.opus)) }
        XCTAssertEqual(big?.code, "invalidReply")
        runner.replyBytes = nil; runner.hardLink = true
        let linked = await tableError { try await client(root, runner).call(request(TableFix.opus)) }
        XCTAssertEqual(linked?.code, "invalidReply")
        runner.hardLink = false; runner.reply = nil
        let missing = await tableError { try await client(root, runner).call(request(TableFix.opus)) }
        XCTAssertEqual(missing?.code, "invalidReply")
    }

    func testInvalidBoundsStopBeforeAnyProcess() async throws {
        let root = try makeRoot(), runner = FakeRunner()
        let c = client(root, runner)
        let slow = await tableError { try await c.call(request(TableFix.opus, timeout: 601)) }
        XCTAssertEqual(slow?.code, "requestRejected")
        let huge = await tableError { try await c.call(request(TableFix.opus, maxReply: 50_000)) }
        XCTAssertEqual(huge?.code, "requestRejected")
        XCTAssertTrue(runner.calls().isEmpty)
    }

    // MARK: OpenRouter

    private func orReply() -> [String: Any] {
        ["response": "answer", "model": "moonshotai/kimi-k3.1-pro", "tokens": 130, "inputTokens": 100, "outputTokens": 30, "costUSD": 0.0123,
         "keyLimitRemaining": 4.5, "keyUsageMonthly": 1.25]
    }

    func testOpenRouterKeyOnlyInChildEnvironmentNeverInFiles() async throws {
        let root = try makeRoot(), runner = FakeRunner(), status = KeyBox()
        runner.reply = orReply()
        let reply = try await client(root, runner, key: secretKey, status: status).call(request(TableFix.kimi, stage: .draft))
        XCTAssertEqual(reply.text, "answer"); XCTAssertEqual(reply.costUSD, 0.0123); XCTAssertEqual(reply.inputTokens, 100)
        XCTAssertEqual(reply.outputTokens, 30); XCTAssertEqual(reply.tokens, 130)
        XCTAssertEqual(status.get()?.0, 4.5); XCTAssertEqual(status.get()?.1, 1.25)
        let call = try XCTUnwrap(runner.calls().first)
        XCTAssertEqual(call.request.environment?["BEANIEKIT_OPENROUTER_KEY"], secretKey)
        XCTAssertFalse(call.request.arguments.joined().contains(secretKey))
        let files = try FileManager.default.contentsOfDirectory(at: call.folder, includingPropertiesForKeys: nil)
        XCTAssertFalse(files.isEmpty)
        for file in files { XCTAssertNil(try Data(contentsOf: file).range(of: Data(secretKey.utf8)), file.lastPathComponent) }
        XCTAssertTrue(call.request.arguments.contains { $0.hasSuffix("roundtable/api_turn.py") })
        let json = call.requestJSON
        XCTAssertEqual(json["version"] as? Int, 1); XCTAssertEqual(json["provider"] as? String, "openrouter")
        XCTAssertEqual(json["system"] as? String, TableCallClient.rulesLine)
        XCTAssertEqual(json["maxOutputTokens"] as? Int, 8000); XCTAssertEqual(json["zdr"] as? Bool, false, "Kimi is China-hosted: no ZDR in the seeded registry")
        XCTAssertNotNil(UUID(uuidString: json["sessionID"] as? String ?? ""))
        XCTAssertNotNil(json["deadlineNanoseconds"])
    }

    func testOpenRouterOutputTokensByStage() async throws {
        let root = try makeRoot(), runner = FakeRunner()
        runner.reply = orReply()
        // One shared function: reasoning is inside max_tokens, so long stages scale with effort and the rest stay at 3,000.
        for (stage, effort, expected) in [(TableStage.edit, Effort.medium, 8000), (.fix, .medium, 8000), (.draft, .high, 10_000), (.draft, .low, 6000),
                                          (.edit, .high, 10_000), (.review, .medium, 3000), (.gate, .high, 3000), (.audit, .low, 3000),
                                          (.challenge, .high, 3000)] {
            _ = try await client(root, runner, key: secretKey).call(request(TableFix.kimi, stage: stage, effort: effort))
            XCTAssertEqual(runner.calls().last?.requestJSON["maxOutputTokens"] as? Int, expected, "\(stage.rawValue) \(effort.rawValue)")
            XCTAssertEqual(TableBudget.maxOutputTokens(stage: stage, effort: effort), expected)
        }
    }

    func testChildEnvironmentIsMinimalAndTheInterpreterIsIsolated() async throws {
        let root = try makeRoot(), runner = FakeRunner()
        runner.reply = orReply()
        setenv("BEANIEKIT_TEST_APP_SECRET", "leak", 1); defer { unsetenv("BEANIEKIT_TEST_APP_SECRET") }
        _ = try await client(root, runner, key: secretKey).call(request(TableFix.kimi))
        runner.reply = ["response": "hi", "warnings": []]
        _ = try await client(root, runner).call(request(TableFix.opus))
        for call in runner.calls() {
            XCTAssertEqual(call.request.executable, PythonRuntime.executable)
            XCTAssertEqual(Array(call.request.arguments.prefix(2)), ["-I", "-B"])
            let keys = Set(call.request.environment?.keys.map { $0 } ?? [])
            XCTAssertTrue(keys.isSubset(of: ["PATH", "HOME", "PYTHONDONTWRITEBYTECODE", "PYTHONNOUSERSITE", "BEANIEKIT_OPENROUTER_KEY"]), "\(keys)")
            XCTAssertNil(call.request.environment?["BEANIEKIT_TEST_APP_SECRET"])
            XCTAssertEqual(call.request.environment?["PYTHONDONTWRITEBYTECODE"], "1")
            XCTAssertEqual(call.request.environment?["PYTHONNOUSERSITE"], "1")
            XCTAssertNotNil(call.request.environment?["PATH"])
        }
        XCTAssertNotNil(runner.calls()[0].request.environment?["BEANIEKIT_OPENROUTER_KEY"])
        XCTAssertNil(runner.calls()[1].request.environment?["BEANIEKIT_OPENROUTER_KEY"])
    }

    func testOpenRouterWithoutARegistryIsRefusedAndAutoRouterIsNeverAllowed() async throws {
        let root = try makeRoot(), runner = FakeRunner()
        runner.reply = orReply()
        let noRegistry = await tableError { try await client(root, runner, key: secretKey, noRegistry: true).call(request(TableFix.kimi)) }
        XCTAssertEqual(noRegistry?.code, "requestRejected")
        XCTAssertTrue(noRegistry?.message.contains("No model registry") == true)
        // The Auto Router itself (vendor "openrouter") is not a seat, in validation and in the client.
        let auto = TableFix.seat(.openrouter, "openrouter/auto", 44)
        XCTAssertThrowsError(try auto.validate())
        XCTAssertThrowsError(try TableFix.seat(.openrouter, "OpenRouter/auto", 45).validate())
        XCTAssertNoThrow(try TableFix.seat(.openrouter, "acme/openrouter-style", 46).validate())
        let refused = await tableError { try await client(root, runner, key: secretKey).call(request(auto)) }
        XCTAssertEqual(refused?.code, "requestRejected")
        XCTAssertTrue(runner.calls().isEmpty)
    }

    func testBilledFailureCarriesCostAndTokensIntoTheError() async throws {
        let root = try makeRoot(), runner = FakeRunner()
        runner.status = .failed
        runner.output = #"{"error":"x","errorCode":"outputLimit","costUSD":0.0123,"inputTokens":100,"outputTokens":50}"#
        let error = await tableError { try await client(root, runner, key: secretKey).call(request(TableFix.kimi)) }
        XCTAssertEqual(error?.code, "outputLimit")
        XCTAssertEqual(error?.costUSD, 0.0123); XCTAssertEqual(error?.inputTokens, 100); XCTAssertEqual(error?.outputTokens, 50)
        XCTAssertEqual(error?.tokens, 150)
        runner.output = #"{"errorCode":"usageUnknown","costUSD":-1,"inputTokens":"7","outputTokens":3}"#
        let bad = await tableError { try await client(root, runner, key: secretKey).call(request(TableFix.kimi)) }
        XCTAssertEqual(bad?.code, "usageUnknown"); XCTAssertNil(bad?.costUSD); XCTAssertNil(bad?.inputTokens); XCTAssertNil(bad?.tokens)
    }

    func testOpenRouterMissingKeyAndFreeAndAutoModelsRejected() async throws {
        let root = try makeRoot(), runner = FakeRunner()
        let missing = await tableError { try await client(root, runner, key: nil).call(request(TableFix.kimi)) }
        XCTAssertEqual(missing?.code, "authenticationRejected"); XCTAssertEqual(missing?.message, "OpenRouter key not found in Keychain")
        for model in ["meta/llama-4:free", "openrouter/auto", "meta/llama-4~x"] {
            let seat = TableFix.seat(.openrouter, model, 40)
            let error = await tableError { try await client(root, runner, key: secretKey).call(request(seat)) }
            XCTAssertEqual(error?.code, "requestRejected", model)
        }
        XCTAssertTrue(runner.calls().isEmpty)
    }

    func testNeedsApprovalGivesGuidanceAndLaunchesNothing() async throws {
        let root = try makeRoot(), runner = FakeRunner()
        let c = TableCallClient(root: root, claude: "/usr/bin/true", codex: "/usr/bin/true", secrets: StatusSecrets(status: .needsApproval),
                                registry: seededRegistry(), runner: { await runner.run($0) })
        let error = await tableError { try await c.call(request(TableFix.kimi)) }
        XCTAssertEqual(error?.code, "authenticationRejected")
        XCTAssertEqual(error?.message, OpenRouterKeyCache.approvalMessage)
        XCTAssertTrue(error?.message.contains("Always Allow") == true)
        XCTAssertTrue(runner.calls().isEmpty)
    }

    func testBlockingKeychainTimesOutWithinBound() async throws {
        let root = try makeRoot(), runner = FakeRunner()
        let c = TableCallClient(root: root, claude: "/usr/bin/true", codex: "/usr/bin/true",
                                secrets: StatusSecrets(status: .found("k"), delay: 30), registry: seededRegistry(), onKeyStatus: nil, keychainTimeoutSeconds: 0.5,
                                runner: { await runner.run($0) })
        let started = Date()
        let error = await tableError { try await c.call(request(TableFix.kimi)) }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        XCTAssertEqual(error?.code, "authenticationRejected")
        XCTAssertEqual(error?.message, OpenRouterKeyCache.approvalMessage)
        XCTAssertTrue(runner.calls().isEmpty)
    }

    func testKeyReadOnceAndCachedAcrossCalls() async throws {
        let root = try makeRoot(), runner = FakeRunner(), secrets = CountingSecrets()
        runner.reply = orReply()
        let c = TableCallClient(root: root, claude: "/usr/bin/true", codex: "/usr/bin/true", secrets: secrets, registry: seededRegistry(),
                                runner: { await runner.run($0) })
        _ = try await c.call(request(TableFix.kimi)); _ = try await c.call(request(TableFix.kimi, index: 1))
        XCTAssertEqual(secrets.reads, 1)
        XCTAssertEqual(runner.calls().count, 2)
    }

    func testConcurrentCallersShareOneKeychainReadOnItsOwnThread() async throws {
        let secrets = SlowSecrets(delayMicros: 300_000)
        let cache = OpenRouterKeyCache(secrets: secrets, timeoutSeconds: 10)
        let keys = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<8 { group.addTask { try await cache.key() } }
            var all: [String] = []
            for try await key in group { all.append(key) }
            return all
        }
        XCTAssertEqual(keys, Array(repeating: "sk-or-v1-slow", count: 8))
        XCTAssertEqual(secrets.reads, 1, "one read for every concurrent caller")
        XCTAssertEqual(secrets.threadNames, ["BeanieKit.OpenRouterKeychain"], "never on the cooperative pool")
        _ = try await cache.key()
        XCTAssertEqual(secrets.reads, 1, "cached afterwards")
    }

    func testALateSuccessfulKeychainReadIsCachedAfterTheCallerTimedOut() async throws {
        let secrets = SlowSecrets(delayMicros: 700_000)
        let cache = OpenRouterKeyCache(secrets: secrets, timeoutSeconds: 0.2)
        do { _ = try await cache.key(); XCTFail("the first caller times out") }
        catch let error as TableCallError { XCTAssertEqual(error.message, OpenRouterKeyCache.approvalMessage) }
        try await Task.sleep(nanoseconds: 1_200_000_000)
        let key = try await cache.key()
        XCTAssertEqual(key, "sk-or-v1-slow")
        XCTAssertEqual(secrets.reads, 1, "the late answer was kept; no second read")
    }

    func testKeyProblemMessagesForTheConveneCheck() async {
        XCTAssertNil(OpenRouterKeyGuidance.problem(for: .found("sk-or-x")))
        XCTAssertEqual(OpenRouterKeyGuidance.problem(for: .needsApproval), OpenRouterKeyGuidance.message)
        XCTAssertEqual(OpenRouterKeyGuidance.problem(for: nil), OpenRouterKeyGuidance.message)
        XCTAssertNotNil(OpenRouterKeyGuidance.problem(for: .notFound))
        XCTAssertNotNil(OpenRouterKeyGuidance.problem(for: .otherError(-25293)))
        let found = await OpenRouterKeyGuidance.check(SlowSecrets(delayMicros: 1_000), timeoutSeconds: 5)
        XCTAssertNil(found)
        let blocked = await OpenRouterKeyGuidance.check(SlowSecrets(delayMicros: 2_000_000), timeoutSeconds: 0.2)
        XCTAssertEqual(blocked, OpenRouterKeyGuidance.message)
        let missing = await OpenRouterKeyGuidance.check(SlowSecrets(delayMicros: 1_000, status: .notFound), timeoutSeconds: 5)
        XCTAssertTrue(missing?.contains("not found") == true)
    }

    func testOpenRouterAllowlistAndZDRFlagFromRegistry() async throws {
        let root = try makeRoot(), runner = FakeRunner()
        runner.reply = orReply()
        let registry = try await ModelRegistry(fileURL: RegFix.tempFile())
        let unknown = TableFix.seat(.openrouter, "nobody/unlisted-model", 41)
        let error = await tableError { try await client(root, runner, key: secretKey, registry: registry).call(request(unknown)) }
        XCTAssertEqual(error?.code, "requestRejected")
        XCTAssertTrue(runner.calls().isEmpty)
        let listed = try await registry.snapshot().first { $0.provider == .openrouter && $0.status == "seated" && $0.privacyClass == "noTraining" }
        let entry = try XCTUnwrap(listed)
        _ = try await client(root, runner, key: secretKey, registry: registry).call(request(TableFix.seat(.openrouter, entry.id, 42)))
        XCTAssertEqual(runner.calls().last?.requestJSON["zdr"] as? Bool, entry.zdr)
    }

    func testOpenRouterFailureMapsCodeAndRetryAfterWithoutLeakingKey() async throws {
        let root = try makeRoot(), runner = FakeRunner()
        runner.status = .failed
        runner.output = #"{"error":"Selected OpenRouter turn failed","errorCode":"rateLimited","retryAfterSeconds":42}"#
        let limited = await tableError { try await client(root, runner, key: secretKey).call(request(TableFix.kimi)) }
        XCTAssertEqual(limited, TableCallError(code: "rateLimited", message: "OpenRouter turn failed (rateLimited); no retry, substitution or fallback.", retryAfterSeconds: 42))
        runner.output = #"{"errorCode":"quotaOrBilling","retryAfterSeconds":99999}"#
        let quota = await tableError { try await client(root, runner, key: secretKey).call(request(TableFix.kimi)) }
        XCTAssertEqual(quota?.code, "quotaOrBilling"); XCTAssertNil(quota?.retryAfterSeconds)
        runner.output = "garbage \(secretKey)"; runner.status = .timedOut
        let timed = await tableError { try await client(root, runner, key: secretKey).call(request(TableFix.kimi)) }
        XCTAssertEqual(timed?.code, "timedOut"); XCTAssertFalse(timed?.message.contains(secretKey) ?? true)
        runner.status = .failed
        let junk = await tableError { try await client(root, runner, key: secretKey).call(request(TableFix.kimi)) }
        XCTAssertEqual(junk?.code, "providerRejected"); XCTAssertFalse(junk?.message.contains(secretKey) ?? true)
    }

    // MARK: local

    func testResetTimeFromTeamTurnIsBoundedISO8601() {
        let now = ISO8601DateFormatter().date(from: "2026-11-23T10:00:00+02:00")!
        XCTAssertEqual(TableCallClient.resetsAt(json: #"{"errorCode":"quotaOrBilling","resetsAt":"2026-11-24T17:05:00+02:00"}"#, now: now),
                       ISO8601DateFormatter().date(from: "2026-11-24T17:05:00+02:00"))
        XCTAssertNil(TableCallClient.resetsAt(json: #"{"resetsAt":"2027-06-01T00:00:00+02:00"}"#, now: now), "more than 40 days ahead")
        XCTAssertNil(TableCallClient.resetsAt(json: #"{"resetsAt":"tomorrow"}"#, now: now))
        XCTAssertNil(TableCallClient.resetsAt(json: "not json", now: now))
    }

    /// A fit whose model limit and free memory are both `limit` (total = limit + the system reserve).
    static func fit(_ limit: UInt64, free: UInt64? = nil) -> @Sendable () -> LocalMemoryFit? {
        { LocalMemoryFit(totalBytes: limit + LocalMemoryFit.systemReserve, workingSetBytes: limit, freeNowBytes: free ?? limit) }
    }

    func testLocalMemoryFitRule() {
        let gib = LocalMemoryFit.gib
        // Measured on the owner's 32 GB Mac: Metal working set 24.96 GiB; qwen3.5:35b file 20.4 GiB, wired +21.0 GiB at 8K.
        let mac = LocalMemoryFit(totalBytes: 32 * gib, workingSetBytes: 24_960 * gib / 1000, freeNowBytes: 10 * gib)
        XCTAssertEqual(mac.modelLimitBytes, 24_960 * gib / 1000)
        let q35: Int64 = 21_904_000_000, gemma: Int64 = 16_150_000_000, q9: Int64 = 7_640_000_000
        XCTAssertEqual(mac.verdict(weights: q35), .tight(context: 16_384, need: UInt64(q35) + 5 * gib / 2))
        XCTAssertEqual(mac.verdict(weights: q9), .fits(context: 16_384, need: UInt64(q9) + 5 * gib / 2))
        XCTAssertEqual(mac.verdict(weights: q35, alreadyResident: true).context, 16_384)
        if case .fits = mac.verdict(weights: q35, alreadyResident: true) {} else { XCTFail("a resident model needs nothing new free") }
        // No pair of the three fits together; small models do.
        XCTAssertFalse(mac.canShare([q35, gemma])); XCTAssertFalse(mac.canShare([q35, q9])); XCTAssertFalse(mac.canShare([gemma, q9]))
        XCTAssertTrue(mac.canShare([1_000_000_000, 2_000_000_000]))
        // 16K needs one GiB more than 8K; the window drops to 8K before refusing.
        let edge = LocalMemoryFit(totalBytes: 64 * gib, workingSetBytes: UInt64(q35) + 2 * gib, freeNowBytes: 64 * gib)
        XCTAssertEqual(edge.verdict(weights: q35).context, 8_192)
        let small = LocalMemoryFit(totalBytes: 16 * gib, workingSetBytes: 12 * gib, freeNowBytes: 12 * gib)
        XCTAssertEqual(small.verdict(weights: q35), .tooLarge(need: UInt64(q35) + 3 * gib / 2))
        XCTAssertEqual(small.note(model: "qwen3.5:35b", weights: q35), "Needs ~24 GB; this Mac can give a model at most ~11 GB.")
        XCTAssertNil(mac.note(model: "qwen3.5:9b", weights: q9))
        XCTAssertTrue(mac.note(model: "qwen3.5:35b", weights: q35)?.contains("free now") ?? false)
        // The system reserve caps the limit; a missing Metal figure falls back to two thirds of RAM.
        XCTAssertEqual(LocalMemoryFit(totalBytes: 8 * gib, workingSetBytes: 8 * gib, freeNowBytes: 0).modelLimitBytes, 2 * gib)
        XCTAssertEqual(LocalMemoryFit(totalBytes: 30 * gib, workingSetBytes: nil, freeNowBytes: 0).modelLimitBytes, 20 * gib)
        XCTAssertGreaterThan(LocalMemoryFit.needBytes(weights: .max, context: 16_384), UInt64(Int64.max))
        XCTAssertGreaterThan(LocalMemoryFit.current().totalBytes, 0)
        XCTAssertNotNil(LocalMemoryFit.freeNowBytes())
    }

    private func localTransport(extra: [String: Any] = [:]) async throws -> LocalFixtureTransport {
        let transport = LocalFixtureTransport()
        var chat: [String: Any] = ["model": "fixture:small", "done": true, "message": ["role": "assistant", "content": "LOCAL answer"],
                                   "prompt_eval_count": 50, "eval_count": 100, "eval_duration": 2_000_000_000, "done_reason": "stop"]
        chat.merge(extra) { _, new in new }
        try await transport.set(.chat, chat)
        return transport
    }
    private func localCall(_ turn: LocalTableTurn, digest: String? = nil, prompt: String = "p", tokens: Int = 800) async throws
        -> (text: String, model: String, inputTokens: Int?, outputTokens: Int?, tokensPerSecond: Double?, limited: Bool) {
        try await turn.call(model: "fixture:small", digest: digest ?? self.digest, bytes: 20_000_000, system: "s", prompt: prompt, maxOutputTokens: tokens, timeout: 60)
    }

    func testLocalCallBodyContextAndTokensPerSecond() async throws {
        let transport = try await localTransport()
        let turn = LocalTableTurn(transport: transport, fit: Self.fit(40 << 30))
        let result = try await turn.call(model: "fixture:small", digest: digest, bytes: 20_000_000, system: TableCallClient.rulesLine,
                                         prompt: "question", maxOutputTokens: 1500, timeout: 120)
        XCTAssertEqual(result.text, "LOCAL answer"); XCTAssertEqual(result.inputTokens, 50); XCTAssertEqual(result.outputTokens, 100)
        XCTAssertEqual(try XCTUnwrap(result.tokensPerSecond), 50, accuracy: 1e-9); XCTAssertFalse(result.limited)
        let log = await transport.log()
        let chat = try XCTUnwrap(log.first { $0.route == .chat })
        let data = try XCTUnwrap(chat.body)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let options = try XCTUnwrap(body["options"] as? [String: Any])
        XCTAssertEqual(options["num_ctx"] as? Int, 16_384); XCTAssertEqual(options["num_predict"] as? Int, 1500)
        XCTAssertEqual(body["keep_alive"] as? String, LocalTableTurn.keepAlive); XCTAssertEqual(body["stream"] as? Bool, false); XCTAssertEqual(body["think"] as? Bool, false)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("90 words")); XCTAssertFalse(text.contains("under 90"))
        XCTAssertFalse(TableCallClient.rulesLine.contains("90"))
        // Less free memory selects the smaller context.
        let tightTransport = try await localTransport()
        let tight = LocalTableTurn(transport: tightTransport, fit: Self.fit(UInt64(20_000_000) + (2 << 30)))
        _ = try await localCall(tight)
        let tightLog = await tightTransport.log()
        let tightBody = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(tightLog.first { $0.route == .chat }?.body)) as? [String: Any])
        XCTAssertEqual((tightBody["options"] as? [String: Any])?["num_ctx"] as? Int, 8_192)
    }

    func testLocalMemoryRefusalAndPromptCapSendNothing() async throws {
        let transport = try await localTransport()
        let low = LocalTableTurn(transport: transport, fit: Self.fit(1 << 30))
        do { _ = try await localCall(low); XCTFail("expected refusal") }
        catch let error as TableCallError { XCTAssertEqual(error.code, "localUnavailable"); XCTAssertTrue(error.message.contains("needs ~2 GB"), error.message) }
        let unknownMemory = LocalTableTurn(transport: transport, fit: { nil })
        do { _ = try await localCall(unknownMemory); XCTFail("expected refusal") }
        catch let error as TableCallError { XCTAssertEqual(error.code, "localUnavailable") }
        let ok = LocalTableTurn(transport: transport, fit: Self.fit(64 << 30))
        do { _ = try await localCall(ok, prompt: String(repeating: "x", count: 48 * 1024 + 1)); XCTFail("expected refusal") }
        catch let error as TableCallError { XCTAssertEqual(error.code, "promptTooLarge") }
        let log = await transport.log()
        XCTAssertTrue(log.allSatisfy { $0.route == .loaded }, "only the read-only loaded-models query may precede a refusal")
    }

    func testLocalPromptIsCappedByContextMinusReplyAtThreeBytesPerToken() async throws {
        let big = LocalTableTurn(transport: try await localTransport(), fit: Self.fit(40 << 30))       // context 16,384
        // (16,384 - 3,000) x 3 = 40,152 bytes.
        _ = try await localCall(big, prompt: String(repeating: "x", count: 40_152), tokens: 3000)
        do { _ = try await localCall(big, prompt: String(repeating: "x", count: 40_153), tokens: 3000); XCTFail("expected refusal") }
        catch let error as TableCallError { XCTAssertEqual(error.code, "promptTooLarge") }
        let transport = try await localTransport()
        let tight = LocalTableTurn(transport: transport, fit: Self.fit(UInt64(20_000_000) + (2 << 30)))  // context 8,192
        // (8,192 - 3,000) x 3 = 15,576 bytes.
        _ = try await localCall(tight, prompt: String(repeating: "x", count: 15_576), tokens: 3000)
        do { _ = try await localCall(tight, prompt: String(repeating: "x", count: 15_577), tokens: 3000); XCTFail("expected refusal") }
        catch let error as TableCallError { XCTAssertEqual(error.code, "promptTooLarge") }
        let chats = await transport.log().filter { $0.route == .chat }.count
        XCTAssertEqual(chats, 1, "the refused prompt never reached the chat route")
    }

    func testOtherResidentModelsAreUnloadedUnlessTheyFitTogether() async throws {
        let gib = LocalMemoryFit.gib
        func chats(_ transport: LocalFixtureTransport) async -> [[String: Any]] {
            await transport.log().filter { $0.route == .chat }.compactMap { $0.body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
        }
        // A 22 GB model is resident; with a 25 GiB limit it cannot share with this one, so it is unloaded first.
        let crowded = try await localTransport()
        try await crowded.set(.loaded, ["models": [["name": "other:big", "size": 22_000_000_000]]])
        _ = try await localCall(LocalTableTurn(transport: crowded, fit: Self.fit(25 * gib)))
        var bodies = await chats(crowded)
        XCTAssertEqual(bodies.count, 2)
        XCTAssertEqual(bodies[0]["model"] as? String, "other:big"); XCTAssertEqual(bodies[0]["keep_alive"] as? Int, 0)
        XCTAssertEqual((bodies[0]["messages"] as? [Any])?.count, 0)
        XCTAssertEqual(bodies[1]["model"] as? String, "fixture:small")
        // A small resident model stays: both fit with the margin.
        let roomy = try await localTransport()
        try await roomy.set(.loaded, ["models": [["name": "other:small", "size": 2_000_000_000], ["name": "fixture:small", "size": 20_000_000]]])
        _ = try await localCall(LocalTableTurn(transport: roomy, fit: Self.fit(25 * gib, free: 0)))
        bodies = await chats(roomy)
        XCTAssertEqual(bodies.count, 1); XCTAssertEqual(bodies[0]["model"] as? String, "fixture:small")
        // Refused calls unload nothing.
        let refused = try await localTransport()
        try await refused.set(.loaded, ["models": [["name": "other:big", "size": 22_000_000_000]]])
        do { _ = try await localCall(LocalTableTurn(transport: refused, fit: Self.fit(1 * gib))); XCTFail("expected refusal") }
        catch let error as TableCallError { XCTAssertEqual(error.code, "localUnavailable") }
        let refusedChats = await chats(refused)
        XCTAssertTrue(refusedChats.isEmpty)
    }

    func testLocalVerificationAndLoadErrorsAreLocalUnavailable() async throws {
        let transport = try await localTransport()
        let turn = LocalTableTurn(transport: transport, fit: Self.fit(64 << 30))
        // Digest drift: installed weights no longer match the seat.
        do { _ = try await localCall(turn, digest: String(repeating: "b", count: 64)); XCTFail("expected refusal") }
        catch let error as TableCallError { XCTAssertEqual(error.code, "localUnavailable") }
        var log = await transport.log()
        XCTAssertTrue(log.filter { $0.route == .chat }.isEmpty)
        // Cloud not disabled.
        try await transport.set(.status, ["cloud": ["disabled": false]])
        do { _ = try await localCall(turn); XCTFail("expected refusal") }
        catch let error as TableCallError { XCTAssertEqual(error.code, "localUnavailable") }
        try await transport.set(.status, ["cloud": ["disabled": true]])
        log = await transport.log()
        XCTAssertTrue(log.filter { $0.route == .chat }.isEmpty)
        // Ollama load error body, then a transport failure on chat.
        try await transport.set(.chat, ["error": "model failed to load"])
        do { _ = try await localCall(turn); XCTFail("expected refusal") }
        catch let error as TableCallError { XCTAssertEqual(error.code, "localUnavailable") }
        await transport.raw(.chat, nil)
        do { _ = try await localCall(turn); XCTFail("expected refusal") }
        catch let error as TableCallError { XCTAssertEqual(error.code, "localUnavailable") }
    }

    func testClientRoutesOllamaWithBoundedNumPredict() async throws {
        let root = try makeRoot(), runner = FakeRunner()
        let transport = try await localTransport(extra: ["done_reason": "length"])
        let local = LocalTableTurn(transport: transport, fit: Self.fit(64 << 30))
        let seat = TableSeat(provider: .ollama, model: "fixture:small", digest: digest, bytes: 20_000_000)
        for (maxReply, expected) in [(900, 800), (4_000, 1_333), (24_000, 3_000), (40_000, 3_000)] {
            let reply = try await client(root, runner, local: local).call(request(seat, maxReply: maxReply, timeout: 120))
            XCTAssertEqual(reply.text, "LOCAL answer"); XCTAssertEqual(reply.tokens, 150); XCTAssertTrue(reply.limited)
            XCTAssertNil(reply.costUSD)
            let log = await transport.log()
            let data = try XCTUnwrap(log.last { $0.route == .chat }?.body)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual((body["options"] as? [String: Any])?["num_predict"] as? Int, expected)
        }
        XCTAssertTrue(runner.calls().isEmpty)
        let bare = TableSeat(provider: .ollama, model: "fixture:small")
        let error = await tableError { try await client(root, runner, local: local).call(request(bare)) }
        XCTAssertEqual(error?.code, "requestRejected")  // seat validation requires digest and size for local weights
        let finalLog = await transport.log()
        XCTAssertEqual(finalLog.filter { $0.route == .chat }.count, 4)
    }
}
