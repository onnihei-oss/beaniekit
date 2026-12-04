import XCTest
@testable import BeanieKitCore

actor LocalFixtureTransport: LocalAITransport {
    struct Request: Sendable { let route: LocalRoute; let body: Data?; let timeout: TimeInterval }
    var requests: [Request] = []
    var responses: [LocalRoute: Data]
    var pauseChat = false
    var pauseShow = false
    var showReleased = false
    var showContinuation: CheckedContinuation<Void, Never>?
    var changePolicyOnShow = false
    init() {
        let model: [String: Any] = ["name": "fixture:small", "size": 20_000_000, "digest": String(repeating: "a", count: 64), "details": ["format": "gguf"]]
        responses = [:]
        for (route, value): (LocalRoute, [String: Any]) in [
            (.tags, ["models": [model]]), (.loaded, ["models": []]), (.status, ["cloud": ["disabled": true]]),
            (.studio, ["models": [["key": "local-fixture", "type": "llm"]]]),
            (.show, ["details": ["format": "gguf"], "model_info": ["general.architecture": "fixture"], "capabilities": ["completion"]]),
            (.chat, ["model": "fixture:small", "done": true, "message": ["role": "assistant", "content": "LOCAL FIXTURE: keep planning local.\nUnverified assumption."], "prompt_eval_count": 9, "eval_count": 12])
        ] { responses[route] = try! JSONSerialization.data(withJSONObject: value) }
    }
    func set(_ route: LocalRoute, _ value: [String: Any]) throws { responses[route] = try JSONSerialization.data(withJSONObject: value) }
    func raw(_ route: LocalRoute, _ data: Data?) { responses[route] = data }
    func pause() { pauseChat = true }
    func pauseMetadata() { pauseShow = true }
    func releaseMetadata() { showReleased = true; showContinuation?.resume(); showContinuation = nil }
    func changePolicy() { changePolicyOnShow = true }
    func log() -> [Request] { requests }
    func send(_ route: LocalRoute, body: Data?, timeout: TimeInterval) async throws -> Data {
        requests.append(Request(route: route, body: body, timeout: timeout))
        if route == .show && pauseShow && !showReleased { await withCheckedContinuation { showContinuation = $0 } }
        if route == .show && changePolicyOnShow { try set(.status, ["cloud": ["disabled": false]]) }
        if route == .chat && pauseChat { try await Task.sleep(for: .seconds(30)) }
        guard let response = responses[route] else { throw URLError(.cannotConnectToHost) }
        return response
    }
}

final class LocalAITests: XCTestCase {
    func testRouteAllowlistIsLiteralLoopbackAndHasNoManagementOrAuthEndpoints() {
        for route in [LocalRoute.tags, .loaded, .status, .show, .chat, .studio] {
            XCTAssertEqual(route.url.scheme, "http"); XCTAssertEqual(route.url.host, "127.0.0.1")
            XCTAssertNil(route.url.user); XCTAssertNil(route.url.query); XCTAssertNil(route.url.fragment)
            XCTAssertTrue([11434, 1234].contains(route.url.port!))
        }
        XCTAssertEqual(LocalRoute.chat.method, "POST"); XCTAssertEqual(LocalRoute.show.method, "POST")
        XCTAssertEqual(LocalRoute.studio.method, "GET")
    }
    func testReadinessUsesMetadataOnlyAndSeparatesInstalledFromLoaded() async throws {
        let transport = LocalFixtureTransport(), adapter = LocalAIAdapter(transport: LocalFixtureTransport())
        let observed = LocalAIAdapter(transport: transport), state = await observed.readiness()
        XCTAssertEqual(state.models.count, 1); XCTAssertTrue(state.models[0].localWeights)
        XCTAssertTrue(state.loadedKnown); XCTAssertTrue(state.loaded.isEmpty); XCTAssertTrue(state.cloudDisabled)
        XCTAssertEqual(state.studioModels, ["local-fixture"]); XCTAssertNotNil(state.checkedAt)
        let log = await transport.log()
        XCTAssertEqual(log.map(\.route), [.tags, .status, .loaded, .studio]); XCTAssertTrue(log.allSatisfy { $0.body == nil })
        _ = adapter // constructing an adapter does not probe or generate
    }
    func testMissingInvalidAndCloudMetadataFailClosedWithoutInference() async throws {
        let transport = LocalFixtureTransport(), adapter = LocalAIAdapter(transport: LocalFixtureTransport())
        await transport.raw(.tags, Data("not JSON".utf8)); await transport.raw(.studio, nil)
        let state = await LocalAIAdapter(transport: transport).readiness()
        XCTAssertTrue(state.models.isEmpty); XCTAssertFalse(state.cloudDisabled); XCTAssertFalse(state.loadedKnown)
        let requests = await transport.log(); XCTAssertFalse(requests.contains { $0.route == .chat })
        let baseline = await adapter.readiness(), model = try XCTUnwrap(baseline.models.first)
        for value: Any in [false, 1, "true"] {
            try await transport.set(.status, ["cloud": ["disabled": value]])
            do { try await LocalAIAdapter(transport: transport).verify(model); XCTFail("Unsafe cloud status allowed") } catch {}
        }
    }
    func testRemoteAliasesTinyStubsAndDuplicateModelsCannotBecomeLocalWeights() async throws {
        let transport = LocalFixtureTransport()
        let digest = String(repeating: "a", count: 64)
        for extra in [["remote_host": "https://example.invalid"], ["remote_model": "remote"]] {
            var row: [String: Any] = ["name": "alias", "size": 20_000_000, "digest": digest, "details": ["format": "gguf"]]
            for (key, value) in extra { row[key] = value }
            try await transport.set(.tags, ["models": [row]])
            let state = await LocalAIAdapter(transport: transport).readiness(); XCTAssertFalse(try XCTUnwrap(state.models.first).localWeights)
        }
        let row: [String: Any] = ["name": "test:cloud", "size": 300, "digest": digest, "details": ["format": "gguf"]]
        try await transport.set(.tags, ["models": [row, row]])
        let duplicate = await LocalAIAdapter(transport: transport).readiness(); XCTAssertTrue(duplicate.models.isEmpty)
    }
    func testMLXSafetensorsCountAsLocalWeightsButOtherFormatsAndRemoteDoNot() async throws {
        let transport = LocalFixtureTransport()
        let digest = String(repeating: "b", count: 64)
        let mlx: [String: Any] = ["name": "qwen3.5:35b", "size": 20_000_000, "digest": digest, "details": ["format": "safetensors", "runner": "mlx"]]
        var other = mlx; other["name"] = "other:1b"; other["details"] = ["format": "safetensors", "runner": "remote"]
        var remote = mlx; remote["name"] = "remote:1b"; remote["remote_host"] = "https://example.invalid"
        try await transport.set(.tags, ["models": [mlx, other, remote]])
        let state = await LocalAIAdapter(transport: transport).readiness()
        XCTAssertEqual(state.models.filter(\.localWeights).map(\.name), ["qwen3.5:35b"])
    }
    @MainActor func testReviewDoesNotGenerateAndOneUseApprovalCannotReplay() async throws {
        let transport = LocalFixtureTransport(), local = LocalAIController(adapter: LocalAIAdapter(transport: LocalFixtureTransport()))
        let observed = LocalAIController(adapter: LocalAIAdapter(transport: transport))
        await observed.check(); var session = RoundtableSession(); session.notes = "PRIVATE NOTES"; session.prompt = "Simple BeanieKit planning?"
        await observed.review(session: session, model: try XCTUnwrap(observed.readiness.models.first))
        let plan = try XCTUnwrap(observed.pending)
        let before = await transport.log(); XCTAssertFalse(before.contains { $0.route == .chat })
        observed.approve(plan); observed.approve(plan); await observed.wait()
        XCTAssertNil(observed.pending); XCTAssertFalse(observed.running); XCTAssertNotNil(observed.reply)
        observed.approve(plan); await observed.wait()
        let log = await transport.log(), chats = log.filter { $0.route == .chat }
        XCTAssertEqual(chats.count, 1); XCTAssertGreaterThan(chats[0].timeout, 0); XCTAssertLessThanOrEqual(chats[0].timeout, 60)
        let body = try JSONSerialization.jsonObject(with: XCTUnwrap(chats[0].body)) as! [String: Any]
        let messages = body["messages"] as! [[String: String]]
        XCTAssertEqual(messages.last?["content"], session.prompt)
        XCTAssertTrue(messages.first?["content"]?.contains("under 90 words") == true)
        XCTAssertFalse(String(decoding: chats[0].body!, as: UTF8.self).contains("PRIVATE NOTES"))
        XCTAssertEqual((body["options"] as? [String: Int])?["num_predict"], 256)
        XCTAssertEqual((body["options"] as? [String: Int])?["num_ctx"], 2048)
        XCTAssertEqual(body["stream"] as? Bool, false); XCTAssertNil(body["tools"])
        XCTAssertNil(local.pending); XCTAssertNil(local.reply) // fresh controller restores no permission/result
    }
    @MainActor func testDismissAndMetadataChangeStopBeforeGeneration() async throws {
        let transport = LocalFixtureTransport(), observed = LocalAIController(adapter: LocalAIAdapter(transport: LocalFixtureTransport()))
        let local = LocalAIController(adapter: LocalAIAdapter(transport: transport)); await local.check()
        let session = RoundtableSession(), model = try XCTUnwrap(local.readiness.models.first)
        await local.review(session: session, model: model); let plan = try XCTUnwrap(local.pending)
        local.dismissApproval(); local.approve(plan); await local.wait()
        await local.review(session: session, model: model); let fresh = try XCTUnwrap(local.pending)
        try await transport.set(.tags, ["models": []])
        local.approve(fresh); await local.wait()
        XCTAssertNil(local.reply); XCTAssertFalse(local.error.isEmpty)
        XCTAssertNil(local.completedReply)
        let log = await transport.log(); XCTAssertFalse(log.contains { $0.route == .chat })
        XCTAssertNil(observed.pending)
    }
    @MainActor func testCancellationConsumesApprovalAndRetainsNoReply() async throws {
        let transport = LocalFixtureTransport(); await transport.pause()
        let local = LocalAIController(adapter: LocalAIAdapter(transport: transport)); await local.check()
        await local.review(session: RoundtableSession(), model: try XCTUnwrap(local.readiness.models.first))
        let plan = try XCTUnwrap(local.pending); local.approve(plan)
        for _ in 0..<100 { if await transport.log().contains(where: { $0.route == .chat }) { break }; await Task.yield() }
        local.cancel(); await local.wait()
        XCTAssertNil(local.pending); XCTAssertNil(local.reply); XCTAssertFalse(local.running)
        XCTAssertNil(local.completedReply)
        XCTAssertTrue(local.error.contains("Cancelled"))
        local.approve(plan); await local.wait()
        let log = await transport.log(); XCTAssertLessThanOrEqual(log.filter { $0.route == .chat }.count, 1)
    }
    func testShowRemoteAndNonCompletionMetadataRejectBeforeChat() async throws {
        let transport = LocalFixtureTransport(), adapter = LocalAIAdapter(transport: LocalFixtureTransport())
        let state = await adapter.readiness(), model = try XCTUnwrap(state.models.first)
        for show: [String: Any] in [
            ["remote_host": "https://example.invalid", "details": ["format": "gguf"], "model_info": ["x": 1], "capabilities": ["completion"]],
            ["details": ["format": "gguf"], "model_info": ["x": 1], "capabilities": ["embedding"]]
        ] {
            try await transport.set(.show, show)
            do { _ = try await LocalAIAdapter(transport: transport).trial(LocalTrialPlan(session: RoundtableSession(), model: model)); XCTFail("Unsupported model allowed") } catch {}
        }
        let log = await transport.log(); XCTAssertFalse(log.contains { $0.route == .chat })
    }
    func testInvalidQuestionAndRemoteIncompleteOversizedRepliesReject() async throws {
        let transport = LocalFixtureTransport(), adapter = LocalAIAdapter(transport: LocalFixtureTransport())
        let state = await adapter.readiness(), model = try XCTUnwrap(state.models.first)
        var session = RoundtableSession(); session.prompt = String(repeating: "x", count: 4097)
        XCTAssertThrowsError(try LocalTrialPlan(session: session, model: model))
        session.prompt = "  "; XCTAssertThrowsError(try LocalTrialPlan(session: session, model: model))
        let plan = try LocalTrialPlan(session: RoundtableSession(), model: model)
        for response: [String: Any] in [
            ["done": false], ["done": 1],
            ["done": true, "model": "fixture:small", "remote_host": "cloud", "message": ["content": "Text"]],
            ["done": true, "model": "fixture:small", "message": ["content": String(repeating: "x", count: 40_001)]],
            ["done": true, "model": "fixture:small", "message": ["content": "Text", "tool_calls": [["name": "unapproved"]]]]
        ] {
            try await transport.set(.chat, response)
            do { _ = try await LocalAIAdapter(transport: transport).trial(plan); XCTFail("Invalid reply allowed") } catch {}
        }
        await transport.raw(.tags, Data(repeating: 32, count: 1_048_577))
        let oversized = await LocalAIAdapter(transport: transport).readiness(); XCTAssertTrue(oversized.models.isEmpty)
    }
    func testMalformedLoadedAndStudioModelsStayUnknownAndPolicyChangeStopsChat() async throws {
        let transport = LocalFixtureTransport(), adapter = LocalAIAdapter(transport: LocalFixtureTransport())
        let baseline = await adapter.readiness(), model = try XCTUnwrap(baseline.models.first)
        try await transport.set(.loaded, ["models": [["name": 123]]])
        try await transport.set(.studio, ["models": [["key": 123]]])
        let state = await LocalAIAdapter(transport: transport).readiness()
        XCTAssertFalse(state.loadedKnown); XCTAssertTrue(state.studioModels.isEmpty)
        XCTAssertFalse(state.studio.contains("reachable"))
        await transport.changePolicy()
        do { _ = try await LocalAIAdapter(transport: transport).trial(LocalTrialPlan(session: RoundtableSession(), model: model)); XCTFail("Stale policy allowed") } catch {}
        let log = await transport.log(); XCTAssertFalse(log.contains { $0.route == .chat })
    }
    @MainActor func testCancelledMetadataReviewCannotRestoreLateApproval() async throws {
        let transport = LocalFixtureTransport(), local = LocalAIController(adapter: LocalAIAdapter(transport: LocalFixtureTransport()))
        let observed = LocalAIController(adapter: LocalAIAdapter(transport: transport)); await observed.check()
        let model = try XCTUnwrap(observed.readiness.models.first)
        await transport.pauseMetadata()
        let review = Task { await observed.review(session: RoundtableSession(), model: model) }
        for _ in 0..<100 { if await transport.log().contains(where: { $0.route == .show }) { break }; await Task.yield() }
        observed.cancel(); await transport.releaseMetadata(); await review.value
        XCTAssertNil(observed.pending); XCTAssertFalse(observed.busy)
        let log = await transport.log(); XCTAssertFalse(log.contains { $0.route == .chat })
        XCTAssertNil(local.pending)
    }
    func testCappedReplyIsExplicitlyIncompleteEvenWhenTransportIsDone() async throws {
        let transport = LocalFixtureTransport(), adapter = LocalAIAdapter(transport: LocalFixtureTransport())
        let state = await adapter.readiness(), model = try XCTUnwrap(state.models.first)
        let plan = try LocalTrialPlan(session: RoundtableSession(), model: model)
        for (reason, count, limited) in [("length", 10, true), ("stop", 256, true), ("stop", 50, false)] {
            try await transport.set(.chat, ["model": model.name, "done": true, "done_reason": reason,
                "eval_count": count, "message": ["content": "LOCAL FIXTURE reply."]])
            let reply = try await LocalAIAdapter(transport: transport).trial(plan)
            XCTAssertEqual(reply.outputLimitReached, limited)
        }
    }
    @MainActor func testSavedBriefIsExcludedByDefaultAndExplicitInclusionFreezesExactText() async throws {
        let transport = LocalFixtureTransport(), local = LocalAIController(adapter: LocalAIAdapter(transport: LocalFixtureTransport()))
        let observed = LocalAIController(adapter: LocalAIAdapter(transport: transport)); await observed.check()
        let model = try XCTUnwrap(observed.readiness.models.first)
        var session = RoundtableSession(); session.prompt = "Exact planning question?"; session.notes = "PRIVATE NOTES NEVER SEND"
        let brief = "Already works: approvals.\nStill missing: local history. ää ``` $(touch never)"
        session.localPlanningBrief = brief
        await observed.review(session: session, model: model)
        let without = try XCTUnwrap(observed.pending); XCTAssertEqual(without.brief, "")
        observed.approve(without); await observed.wait()
        var log = await transport.log(), chats = log.filter { $0.route == .chat }
        var raw = String(decoding: try XCTUnwrap(chats.first?.body), as: UTF8.self)
        XCTAssertFalse(raw.contains("Already works:")); XCTAssertFalse(raw.contains(session.notes))
        await observed.review(session: session, model: model, brief: brief)
        let with = try XCTUnwrap(observed.pending); XCTAssertEqual(with.brief, brief)
        session.localPlanningBrief = "Later edited context"
        observed.approve(with); await observed.wait()
        XCTAssertEqual(observed.replyPlan?.brief, brief); XCTAssertEqual(observed.replyPlan?.question, session.prompt)
        log = await transport.log(); chats = log.filter { $0.route == .chat }; XCTAssertEqual(chats.count, 2)
        let body = try JSONSerialization.jsonObject(with: XCTUnwrap(chats.last?.body)) as! [String: Any]
        let messages = body["messages"] as! [[String: String]]
        XCTAssertEqual(messages.count, 3)
        XCTAssertEqual(messages[1], ["role": "user", "content": "Owner-provided project brief (unverified context):\n" + brief])
        XCTAssertEqual(messages.last, ["role": "user", "content": session.prompt])
        raw = String(decoding: chats.last!.body!, as: UTF8.self)
        XCTAssertFalse(raw.contains(session.notes)); XCTAssertFalse(raw.contains("Later edited context"))
        XCTAssertNil(local.replyPlan) // no reply or inclusion approval is restored in a new controller
    }
    func testBriefAndCombinedLimitsUseUTF8BytesWithoutTruncatingInput() async throws {
        let transport = LocalFixtureTransport(), adapter = LocalAIAdapter(transport: transport)
        let state = await adapter.readiness(), model = try XCTUnwrap(state.models.first)
        var session = RoundtableSession(); session.prompt = String(repeating: "q", count: 2048)
        let brief = String(repeating: "🧶", count: 512) // 2048 UTF-8 bytes
        XCTAssertEqual(try LocalTrialPlan(session: session, model: model, brief: brief).brief, brief)
        XCTAssertThrowsError(try LocalTrialPlan(session: session, model: model, brief: brief + "x"))
        session.prompt += "q"
        XCTAssertThrowsError(try LocalTrialPlan(session: session, model: model, brief: brief))
        session.localPlanningBrief = brief
        XCTAssertEqual(try LocalTrialPlan(session: session, model: model).brief, "", "Saved context is never an automatic opt-in")
        let log = await transport.log(); XCTAssertFalse(log.contains { $0.route == .chat })
    }
    @MainActor func testChangingBriefReviewRevokesOldTicketAndInvalidBriefCannotCreateOne() async throws {
        let transport = LocalFixtureTransport(), local = LocalAIController(adapter: LocalAIAdapter(transport: LocalFixtureTransport()))
        let observed = LocalAIController(adapter: LocalAIAdapter(transport: transport)); await observed.check()
        let session = RoundtableSession(), model = try XCTUnwrap(observed.readiness.models.first)
        await observed.review(session: session, model: model, brief: "Old brief")
        let old = try XCTUnwrap(observed.pending)
        observed.dismissApproval()
        await observed.review(session: session, model: model, brief: "New brief")
        let new = try XCTUnwrap(observed.pending)
        observed.approve(old); XCTAssertNotNil(observed.pending); XCTAssertFalse(observed.running)
        observed.approve(new); await observed.wait()
        let log = await transport.log(), chats = log.filter { $0.route == .chat }
        XCTAssertEqual(chats.count, 1)
        let raw = String(decoding: try XCTUnwrap(chats.first?.body), as: UTF8.self)
        XCTAssertTrue(raw.contains("New brief")); XCTAssertFalse(raw.contains("Old brief"))
        await observed.review(session: session, model: model, brief: String(repeating: "x", count: 2049))
        XCTAssertNil(observed.pending); XCTAssertFalse(observed.error.isEmpty)
        XCTAssertNil(local.pending)
    }
}
