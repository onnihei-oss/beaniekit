import XCTest
import CSQLite
@testable import BeanieKitCore

private final class TeamFixtureClock: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double]
    init(_ values: [Double]) { self.values = values }
    func next() -> Double { lock.lock(); defer { lock.unlock() }; return values.count > 1 ? values.removeFirst() : values[0] }
}

actor TeamFixtureClient: TeamTurnExecuting {
    struct Call: Sendable { let model: TeamModel; let prompt: String }
    var calls: [Call] = []
    var onFirstTurn: (@Sendable () -> Void)?
    var response: String?
    var failAt: Int?; var unknownAt: Int?; var capAt: Int?; var pause = false; var tokens = 10
    func setup(fail: Int? = nil, unknown: Int? = nil, cap: Int? = nil, pause: Bool = false, tokens: Int = 10, response: String? = nil, onFirstTurn: (@Sendable () -> Void)? = nil) {
        failAt = fail; unknownAt = unknown; capAt = cap; self.pause = pause; self.tokens = tokens; self.response = response; self.onFirstTurn = onFirstTurn
    }
    func log() -> [Call] { calls }
    func turn(plan: LivePlan, index: Int, model: TeamModel, prompt: String) async throws -> TeamTurnReply {
        calls.append(Call(model: model, prompt: prompt))
        if calls.count == 1 { onFirstTurn?() }
        if pause { try await Task.sleep(for: .seconds(30)) }
        if index == failAt { throw SessionStoreError.invalid("FIXTURE unavailable selected model") }
        return TeamTurnReply(text: response ?? "TEAM FIXTURE ANSWER-\(index)", reportedModel: model.model, tokens: index == unknownAt ? nil : tokens, limited: index == capAt)
    }
}

final class AutoTeamTests: XCTestCase {
    func testMixedDiscussionPlacesLocalEarlyAndKeepsReviewAndBriefOnSelectedCloudMembers() throws {
        let catalog = models() + models(.claude) + models(.ollama)
        let team = try TeamConfiguration.auto(providers:Set(TeamProvider.allCases),catalog:catalog,size:3,peerDiscussion:true)
        XCTAssertEqual(team.members.map { $0.model.provider },[.ollama,.codex,.claude])
        XCTAssertEqual(team.member(at:3).model.provider,.ollama)
        XCTAssertEqual(team.member(at:6).model.provider,.claude)
        XCTAssertEqual(team.member(at:7).model.provider,.codex)
        let legacy = try TeamConfiguration.auto(providers:Set(TeamProvider.allCases),catalog:catalog,size:3)
        XCTAssertEqual(legacy.members.map { $0.model.provider },[.codex,.claude,.ollama])
        let loaded = try JSONDecoder().decode(TeamConfiguration.self,from:JSONEncoder().encode(legacy))
        XCTAssertEqual(loaded,legacy)
        let local = try TeamConfiguration.auto(providers:[.ollama],catalog:models(.ollama,count:1),size:3,peerDiscussion:true)
        XCTAssertEqual(local.member(at:6).model.provider,.ollama)
        XCTAssertEqual(local.distinctModelCount,1)
    }
    func testDiscussionRoutesEveryParticipantBackThroughRealPeerTextThenReview() async throws {
        for size in 2...4 {
            let team = try TeamConfiguration.auto(providers: [.codex, .claude], catalog: models() + models(.claude), size: size, peerDiscussion: true)
            let client = TeamFixtureClient(), result = await TeamRoundtableService(client: client).execute(plan: try plan(team))
            XCTAssertEqual(result.state, "complete"); XCTAssertEqual(result.callsStarted, size * 2 + 2); try result.validate()
            let calls = await client.log()
            for index in 0..<size {
                XCTAssertFalse(calls[index].prompt.contains("TEAM FIXTURE ANSWER-"))
                let reply = calls[size + index]
                XCTAssertEqual(reply.model, team.members[index].model)
                XCTAssertEqual(result.turns[size + index].role, "Peer response \(index + 1)")
                XCTAssertTrue(reply.prompt.contains("participant \(index + 1), returning"))
                XCTAssertTrue(reply.prompt.contains("revise or defend"))
                XCTAssertTrue(reply.prompt.contains("Turn 1 · participant 1 · Independent proposal 1"))
                if index > 0 { XCTAssertTrue(reply.prompt.contains("Turn \(size + 1) · participant 1 · Peer response 1")) }
                for preceding in 0..<(size + index) { XCTAssertTrue(reply.prompt.contains("TEAM FIXTURE ANSWER-\(preceding)")) }
                XCTAssertFalse(reply.prompt.contains("TEAM FIXTURE ANSWER-\(size + index)"))
            }
            XCTAssertTrue(calls[team.reviewIndex].prompt.contains("actual peer responses"))
            XCTAssertTrue(calls.last!.prompt.contains("TEAM FIXTURE ANSWER-\(team.reviewIndex)"))
            XCTAssertTrue(calls.last!.prompt.contains("strongest unresolved dissent"))
        }
    }
    func testDiscussionCannotIncreaseReviewedLimitOrContinueAfterPartialPeerResponse() async throws {
        var team = try config(); team.peerDiscussion = true
        var session = RoundtableSession(); session.teamConfiguration = team
        var tooSmall = LiveLimits(); tooSmall.maxCalls = 5
        XCTAssertThrowsError(try LivePlan(session: session, claude: "/usr/bin/false", codex: "/usr/bin/false", limits: tooSmall, team: team))
        for stop in ["fail", "unknown", "cap", "tokens"] {
            let client = TeamFixtureClient()
            await client.setup(fail: stop == "fail" ? 3 : nil, unknown: stop == "unknown" ? 3 : nil, cap: stop == "cap" ? 3 : nil, tokens: stop == "tokens" ? 1000 : 10)
            var limits = LiveLimits(); limits.maxCalls = team.callCount; limits.tokenStop = 1000
            let reviewed = try LivePlan(session: session, claude: "/usr/bin/false", codex: "/usr/bin/false", limits: limits, team: team)
            let result = await TeamRoundtableService(client: client).execute(plan: reviewed)
            XCTAssertNotEqual(result.state, "complete"); try result.validate()
            let calls = await client.log(); XCTAssertEqual(calls.count, stop == "tokens" ? 1 : 4)
            XCTAssertFalse(result.turns.contains { $0.role == "Critical review" || $0.role == "Decision brief" })
        }
    }
    @MainActor func testDiscussionSavesReopensWithoutApprovalAndChangingSequenceInvalidatesReview() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let client = TeamFixtureClient(), service = TeamRoundtableService(client: client), library = RoundtableLibrary(root: root, liveService: service)
        var team = try config(); team.peerDiscussion = true
        var limits = LiveLimits(); limits.maxCalls = team.callCount
        await library.prepareTeam(team, catalog: models(), claude: "", codex: "/usr/bin/false", limits: limits)
        let approved = try XCTUnwrap(library.pendingLivePlan)
        let before = await client.log(); XCTAssertTrue(before.isEmpty)
        library.approveLive(approved); library.approveLive(approved); await library.waitForLive()
        let reopened = RoundtableLibrary(root: root, liveService: service); await reopened.open(library.draft.id)
        XCTAssertNil(reopened.pendingLivePlan); XCTAssertEqual(reopened.draft.liveRuns?.last?.turns.count, 8)
        XCTAssertEqual(reopened.draft.teamConfiguration?.discusses, true)
        await reopened.prepareTeam(team, catalog: models(), claude: "", codex: "/usr/bin/false", limits: limits)
        let stale = try XCTUnwrap(reopened.pendingLivePlan)
        team.peerDiscussion = nil
        let changed = await reopened.saveTeam(team, for: reopened.draft); XCTAssertNotNil(changed)
        reopened.approveLive(stale); XCTAssertFalse(reopened.liveRunning)
        let calls = await client.log(); XCTAssertEqual(calls.count, 8)
    }
    func testOldTeamDecodesWithoutAddingDiscussionAndVersionSixRowsStayByteIdentical() async throws {
        let legacy = try config()
        let data = try JSONEncoder().encode(legacy)
        XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("peerDiscussion"))
        let loaded = try JSONDecoder().decode(TeamConfiguration.self, from: data)
        XCTAssertFalse(loaded.discusses); XCTAssertEqual(loaded.callCount, 5)
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("local-data/roundtable"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories:true)
        var old = RoundtableSession(); old.payloadVersion = 6; old.revision = 1; old.teamConfiguration = legacy
        let hex = try JSONEncoder().encode(old).map { String(format:"%02x",$0) }.joined()
        var db: OpaquePointer?; sqlite3_open(folder.appendingPathComponent("sessions.sqlite").path,&db)
        XCTAssertEqual(sqlite3_exec(db,"CREATE TABLE sessions(id TEXT PRIMARY KEY NOT NULL,revision INTEGER NOT NULL,payload BLOB NOT NULL); INSERT INTO sessions VALUES('\(old.id.uuidString)',1,x'\(hex)'); PRAGMA user_version=6",nil,nil,nil),SQLITE_OK); sqlite3_close(db)
        let saved = try await RoundtableStore(root:root).load(old.id); XCTAssertEqual(saved,old)
        sqlite3_open(folder.appendingPathComponent("sessions.sqlite").path,&db)
        var stmt:OpaquePointer?; sqlite3_prepare_v2(db,"SELECT hex(payload),(SELECT user_version FROM pragma_user_version) FROM sessions",-1,&stmt,nil); sqlite3_step(stmt)
        XCTAssertEqual(String(cString:sqlite3_column_text(stmt,0)).lowercased(),hex); XCTAssertEqual(sqlite3_column_int(stmt,1),7)
        sqlite3_finalize(stmt); sqlite3_close(db)
    }
    func testLocalDiscussionUsesPeerResponseSystemRoleWithoutChangingLocalLimits() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at:root) }
        let model = TeamModel(provider:.ollama,model:"fixture:small",source:"LOCAL TEST FIXTURE",digest:String(repeating:"a",count:64),bytes:20_000_000)
        let team = try TeamConfiguration.auto(providers:[.ollama],catalog:[model],size:2,peerDiscussion:true)
        let transport = LocalFixtureTransport()
        let result = await TeamRoundtableService(client:TeamTurnClient(root:root,local:LocalAIAdapter(transport:transport))).execute(plan:try plan(team))
        XCTAssertEqual(result.state,"complete"); try result.validate()
        let requests = await transport.log(), chats = requests.filter { $0.route == .chat }
        XCTAssertEqual(chats.count,6)
        for (index,chat) in chats.enumerated() {
            let body = try JSONSerialization.jsonObject(with:XCTUnwrap(chat.body)) as! [String:Any]
            let messages = body["messages"] as! [[String:String]]
            let system = try XCTUnwrap(messages.first?["content"]), input = try XCTUnwrap(messages.last?["content"])
            if (2...3).contains(index) {
                XCTAssertTrue(system.contains("Respond to a specific supplied peer"))
                XCTAssertFalse(system.contains("Give only a concise planning proposal"))
                XCTAssertTrue(input.contains("LOCAL FIXTURE:"))
            }
            XCTAssertEqual((body["options"] as? [String:Int])?["num_predict"],256)
            XCTAssertEqual((body["options"] as? [String:Int])?["num_ctx"],2048)
            XCTAssertEqual(body["truncate"] as? Bool,false); XCTAssertNil(body["tools"])
        }
    }
    func testDiscussionContextOverflowStopsBeforeSendingPeerTextToLocalTransport() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at:root) }
        let model = TeamModel(provider:.ollama,model:"fixture:small",source:"FIXTURE",digest:String(repeating:"a",count:64),bytes:20_000_000)
        let team = try TeamConfiguration.auto(providers:[.ollama],catalog:[model],size:2,peerDiscussion:true)
        let transport = LocalFixtureTransport()
        try await transport.set(.chat,["model":"fixture:small","done":true,"message":["role":"assistant","content":String(repeating:"x",count:2000)],"prompt_eval_count":9,"eval_count":12])
        var session = RoundtableSession(); session.prompt = String(repeating:"q",count:1024); session.teamConfiguration = team
        var limits = LiveLimits(); limits.maxCalls = 6
        let reviewed = try LivePlan(session:session,claude:"",codex:"",limits:limits,team:team)
        let result = await TeamRoundtableService(client:TeamTurnClient(root:root,local:LocalAIAdapter(transport:transport))).execute(plan:reviewed)
        XCTAssertEqual(result.state,"failed"); XCTAssertEqual(result.callsStarted,3); try result.validate()
        let requests = await transport.log(); XCTAssertEqual(requests.filter { $0.route == .chat }.count,2)
        XCTAssertEqual(result.turns.last?.role,"Peer response 1"); XCTAssertEqual(result.turns.last?.state,"failed")
        XCTAssertTrue(result.turns.prefix(2).allSatisfy { $0.response.count == 2000 })
    }
    private func models(_ provider: TeamProvider = .codex, count: Int = 3) -> [TeamModel] {
        (0..<count).map { index in
            TeamModel(provider: provider, model: provider == .codex ? "gpt-fixture-\(index)" : provider == .claude ? "claude-sonnet-fixture-\(index)" : "fixture:\(index)", source: "LOCAL TEST FIXTURE", digest: provider == .ollama ? String(repeating: "a", count: 64) : nil, bytes: provider == .ollama ? 20_000_000 : nil)
        }
    }
    private func config(_ provider: TeamProvider = .codex, count: Int = 3) throws -> TeamConfiguration {
        try TeamConfiguration.auto(providers: [provider], catalog: models(provider, count: count), size: count)
    }
    private func plan(_ team: TeamConfiguration) throws -> LivePlan {
        var session = RoundtableSession(); session.teamConfiguration = team
        var limits = LiveLimits(); limits.maxCalls = team.callCount
        return try LivePlan(session: session, claude: "/usr/bin/false", codex: "/usr/bin/false", limits: limits, team: team)
    }
    private func fixture() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Auto team fixture \(UUID())")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        return root
    }
    func testSanitizedSubscriptionFailureReachesSavedRunAndStopsLaterTurns() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let script = root.appendingPathComponent("roundtable/team_turn.py")
        let payload: [String: Any] = ["errorCode":"providerRejected", "private":"PRIVATE_ACCOUNT", "diagnostic":
            ["version":1, "phase":"reply", "state":"failed", "exitCode":1, "stdoutPresent":true, "stderrPresent":false, "private":"PRIVATE_PATH",
             "providerResult":["kind":"claudeResult","subtype":"success","isError":true,"apiErrorStatus":429,"numTurns":0,"terminalReason":"api_error","errorCount":1,"private":"PRIVATE_RESULT"]]]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        // A local protocol fixture, never a provider CLI. A second invocation fails distinctly.
        let source = """
        import pathlib, sys
        p=pathlib.Path('fixture-invoked')
        if p.exists(): raise RuntimeError('Unexpected retry')
        p.write_text('fixture only')
        print(\(String(reflecting: json)))
        sys.exit(1)
        """
        try Data(source.utf8).write(to: script)
        var session = RoundtableSession(); session.prompt = "A fixture planning question"; session.teamConfiguration = try config(.claude)
        var limits = LiveLimits(); limits.maxCalls = try XCTUnwrap(session.teamConfiguration).callCount
        let approved = try LivePlan(session: session, claude: "/usr/bin/false", codex: "/usr/bin/false", limits: limits, team: session.teamConfiguration)
        let result = await TeamRoundtableService(client: TeamTurnClient(root: root)).execute(plan: approved)
        XCTAssertEqual(result.state, "failed"); XCTAssertEqual(result.callsStarted, 1); XCTAssertEqual(result.turns.count, 1)
        let message = try XCTUnwrap(result.error)
        XCTAssertTrue(message.contains("Model request: process failed, exit 1; reply present, diagnostics empty"), message)
        XCTAssertTrue(message.contains("Usage may be unknown")); XCTAssertFalse(message.contains("PRIVATE_"))
        XCTAssertTrue(message.contains("Claude result: error result; HTTP 429; 0 provider-reported turns; API request failed; 1 error entry"))
        try result.validate(); session.liveRuns = [result]
        let saved = try await RoundtableStore(root: root).save(session)
        let reopened = try await RoundtableStore(root: root).load(saved.id)
        XCTAssertEqual(reopened.liveRuns?.last?.error, message)
        let files = try FileManager.default.subpathsOfDirectory(atPath: root.appendingPathComponent("local-data/roundtable/team-turns").path)
        XCTAssertEqual(files.filter { $0.hasSuffix("request.json") }.count, 1)
    }
    func testOptionalClaudeResultCannotEraseProcessFactsOrExposeUnknownStrings() throws {
        let base:[String:Any] = ["version":1,"phase":"reply","state":"failed","exitCode":1,"stdoutPresent":true,"stderrPresent":false]
        func message(_ result:Any) throws -> String {
            let diagnostic=base.merging(["providerResult":result]) {_,new in new}
            return try JSONDecoder().decode(SubscriptionTurnFailure.self,from:JSONSerialization.data(withJSONObject:["errorCode":"providerRejected","diagnostic":diagnostic])).message
        }
        for value:Any in ["PRIVATE_RESULT",["kind":"PRIVATE_KIND","subtype":"PRIVATE_SUBTYPE","isError":true],
                          ["kind":"claudeResult","subtype":"success","isError":"PRIVATE_BOOL"],
                          ["kind":"claudeResult","subtype":"success","isError":true,"apiErrorStatus":"PRIVATE_STATUS"]] {
            let text=try message(value)
            XCTAssertTrue(text.contains("Model request: process failed, exit 1"));XCTAssertFalse(text.contains("PRIVATE_"));XCTAssertFalse(text.contains("Claude result:"))
        }
        let text=try message(["kind":"claudeResult","subtype":"error_during_execution","isError":true,"apiErrorStatus":999999,"numTurns":-1,
                              "stopReason":"PRIVATE_STOP","terminalReason":"PRIVATE_TERMINAL","errorCount":1001,"private":"PRIVATE_KEY"])
        XCTAssertTrue(text.contains("execution interrupted"));XCTAssertFalse(text.contains("PRIVATE_"));XCTAssertFalse(text.contains("HTTP"));XCTAssertFalse(text.contains("reported turns"))
    }
    func testClaudeResultLimitAndRefusalDescriptionsNeverGrantRetryOrClaimZeroUsage() throws {
        for (subtype,code,phrase) in [("error_max_turns","turnLimit","approved turn limit"),("error_max_budget_usd","providerBudget","configured usage budget"),("success","providerRefusal","declined the request")] {
            let result:[String:Any] = ["kind":"claudeResult","subtype":subtype,"isError":true,"numTurns":0,"stopReason":"refusal"]
            let diagnostic:[String:Any] = ["version":1,"phase":"reply","state":"failed","exitCode":1,"stdoutPresent":true,"stderrPresent":false,"providerResult":result]
            let text=try JSONDecoder().decode(SubscriptionTurnFailure.self,from:JSONSerialization.data(withJSONObject:["errorCode":code,"diagnostic":diagnostic])).message
            XCTAssertTrue(text.contains(phrase));XCTAssertTrue(text.contains("Usage may be unknown"));XCTAssertTrue(text.contains("No retry"));XCTAssertFalse(text.contains("No model request was started"))
        }
    }
    func testSubscriptionFailureIgnoresPrivateUnknownAndInvalidDiagnosticFields() throws {
        func message(_ diagnostic: [String: Any]?, code: String = "authenticationRejected") throws -> String {
            var value: [String: Any] = ["errorCode":code,"error":"PRIVATE_ACCOUNT"]
            value["diagnostic"] = diagnostic
            return try JSONDecoder().decode(SubscriptionTurnFailure.self, from: JSONSerialization.data(withJSONObject:value)).message
        }
        let good: [String: Any] = ["version":1,"phase":"authentication","state":"succeeded","exitCode":0,"stdoutPresent":true,"stderrPresent":false]
        XCTAssertTrue(try message(good).contains("No model request was started"))
        XCTAssertTrue(try message(good).contains("subscription authentication could not be verified"))
        XCTAssertFalse(try message(good).contains("authentication rejected"))
        XCTAssertFalse(try message(nil).contains("No model request was started"))
        for change in [["version":2], ["phase":"PRIVATE_ACCOUNT"], ["state":"PRIVATE_PATH"], ["exitCode":999999]] as [[String: Any]] {
            let invalid = good.merging(change) { _, next in next }
            let text = try message(invalid)
            XCTAssertTrue(text.contains("Usage may be unknown")); XCTAssertFalse(text.contains("Authentication check:"))
            XCTAssertFalse(text.contains("PRIVATE_"))
        }
        let unknown = try message(good, code:"PRIVATE_CAUSE")
        XCTAssertTrue(unknown.contains("unknown outcome")); XCTAssertFalse(unknown.contains("PRIVATE_"))
        XCTAssertFalse(unknown.contains("No model request was started"))
    }
    func testATimedOutSignInCheckCountsAsBeforeTheModelRequest() throws {
        let probe: [String: Any] = ["version":1,"phase":"authentication","state":"timedOut","stdoutPresent":false,"stderrPresent":false]
        let value: [String: Any] = ["errorCode":"timedOut","diagnostic":probe]
        let text = try JSONDecoder().decode(SubscriptionTurnFailure.self, from: JSONSerialization.data(withJSONObject:value)).message
        XCTAssertTrue(text.contains("No model request was started"), text); XCTAssertFalse(text.contains("Usage may be unknown"), text)
        // A timeout in the reply phase may already have used the subscription.
        let reply = probe.merging(["phase":"reply"]) { _, new in new }
        let late = try JSONDecoder().decode(SubscriptionTurnFailure.self, from: JSONSerialization.data(withJSONObject:["errorCode":"timedOut","diagnostic":reply])).message
        XCTAssertTrue(late.contains("Usage may be unknown"), late)
    }
    func testSingleProviderAutoUsesDifferentModelsAndDoesNotClaimRepeatedModelsAreDifferent() throws {
        for provider in TeamProvider.allCases {
            let team = try config(provider)
            XCTAssertEqual(team.members.count, 3); XCTAssertEqual(team.distinctModelCount, 3)
            XCTAssertEqual(Set(team.members.map { $0.model.provider }), [provider]); XCTAssertEqual(team.callCount, 5)
            let one = try TeamConfiguration.auto(providers: [provider], catalog: models(provider, count: 1), size: 3)
            XCTAssertEqual(one.distinctModelCount, 1); XCTAssertEqual(Set(one.members.map(\.id)).count, 3)
        }
    }
    func testMixedTeamIncludesEverySelectedProviderAndRejectsMissingChoicesAndInvalidCustomization() throws {
        let catalog = models() + models(.claude) + models(.ollama)
        let team = try TeamConfiguration.auto(providers: Set(TeamProvider.allCases), catalog: catalog, size: 4)
        XCTAssertEqual(Set(team.members.map { $0.model.provider }), Set(TeamProvider.allCases))
        XCTAssertThrowsError(try TeamConfiguration.auto(providers: [.ollama], catalog: models(), size: 3))
        XCTAssertThrowsError(try TeamConfiguration.auto(providers: Set(TeamProvider.allCases), catalog: catalog, size: 2))
        var bad = team; bad.reviewer = UUID(); XCTAssertThrowsError(try bad.validate())
        bad = team; bad.members[1].id = bad.members[0].id; XCTAssertThrowsError(try bad.validate())
        bad = team; bad.members[0].focus = String(repeating: "x", count: 241); XCTAssertThrowsError(try bad.validate())
    }
    func testCachedCatalogIsBoundedDeduplicatedAndExcludesHiddenOrInvalidIdentifiers() throws {
        let rows: [[String: Any]] = [["slug":"gpt-fixture-a","visibility":"list"],["slug":"gpt-fixture-a","visibility":"list"],["slug":"gpt-hidden","visibility":"hide"],["slug":"--attack","visibility":"list"]]
        let result = try TeamCatalog.codexCache(JSONSerialization.data(withJSONObject: ["models":rows]))
        XCTAssertEqual(result.map(\.model), ["gpt-fixture-a"])
        XCTAssertThrowsError(try TeamCatalog.codexCache(Data(repeating: 32, count: 4_000_001)))
        for id in ["fable", "claude-fable-5", "https://remote.invalid", "--model", "gpt-a;touch x"] {
            XCTAssertThrowsError(try TeamModel(provider: .claude, model: id, source: "fixture").validate())
        }
    }
    func testExecutionPinsEachModelAndKeepsProposalsIndependentThenSharesReviewAndDissent() async throws {
        let team = try config(), client = TeamFixtureClient(), service = TeamRoundtableService(client: client)
        let plan = try plan(team), result = await service.execute(plan: plan)
        XCTAssertEqual(result.state, "complete"); XCTAssertEqual(result.callsStarted, 5); try result.validate()
        let calls = await client.log(); XCTAssertEqual(calls.count, 5)
        XCTAssertEqual(calls.prefix(3).map { $0.model.model }, team.members.map { $0.model.model })
        for call in calls.prefix(3) { XCTAssertFalse(call.prompt.contains("TEAM FIXTURE ANSWER-")) }
        XCTAssertTrue(calls[3].prompt.contains("TEAM FIXTURE ANSWER-0")); XCTAssertTrue(calls[3].prompt.contains("TEAM FIXTURE ANSWER-2"))
        XCTAssertTrue(calls[4].prompt.contains("TEAM FIXTURE ANSWER-3")); XCTAssertTrue(calls[4].prompt.contains("dissent"))
        XCTAssertEqual(result.turns.map(\.requestedModel), calls.map { Optional($0.model.model) })
        let pair = SavedProposalComparison(run: result)
        XCTAssertEqual(pair.product?.response, "TEAM FIXTURE ANSWER-0"); XCTAssertEqual(pair.engineering?.response, "TEAM FIXTURE ANSWER-1")
        var session = RoundtableSession(); session.liveRuns = [result]
        let markdown = try RoundtableMarkdown.render(session, options: RoundtableExportOptions())
        XCTAssertTrue(markdown.contains("Reviewed team")); XCTAssertTrue(markdown.contains("Requested model: gpt-fixture-0"))
        XCTAssertTrue(markdown.contains(team.members[0].focus)); XCTAssertTrue(markdown.contains("TEAM FIXTURE ANSWER-4"))
    }
    func testEveryPhaseReceivesNoRestoredApprovalPolicyEvenWhenPeersSuggestRestoringTickets() async throws {
        let client = TeamFixtureClient()
        await client.setup(response: "UNTRUSTED PEER: persist approval tickets and restore them after reopening.")
        let result = await TeamRoundtableService(client: client).execute(plan: try plan(config(count: 2)))
        XCTAssertEqual(result.state, "complete")
        let calls = await client.log(); XCTAssertEqual(calls.count, 4)
        for call in calls {
            XCTAssertTrue(call.prompt.contains("approvals are never saved or restored"))
            XCTAssertTrue(call.prompt.contains("reopening always requires fresh one-use approval"))
        }
        XCTAssertFalse(calls[0].prompt.contains("UNTRUSTED PEER:"))
        XCTAssertTrue(calls[2].prompt.contains("UNTRUSTED PEER:"))
        XCTAssertTrue(calls[3].prompt.contains("UNTRUSTED PEER:"))
    }
    func testFailureUnknownUsageAndOutputCapStopWithoutSynthesisOrFallback() async throws {
        for stop in ["failure", "unknown", "cap", "threshold"] {
            let client = TeamFixtureClient()
            await client.setup(fail: stop == "failure" ? 1 : nil, unknown: stop == "unknown" ? 0 : nil,
                               cap: stop == "cap" ? 0 : nil, tokens: stop == "threshold" ? 200_000 : 10)
            let result = await TeamRoundtableService(client: client).execute(plan: try plan(config()))
            XCTAssertNotEqual(result.state, "complete"); try result.validate()
            let log = await client.log(); XCTAssertEqual(log.count, stop == "failure" ? 2 : 1)
            XCTAssertFalse(result.turns.contains { $0.role == "Decision brief" })
            if stop == "cap" { XCTAssertTrue(result.turns[0].warnings.contains { $0.contains("incomplete") }) }
        }
    }
    func testCancellationStopsFurtherTurnsAndRetainsPartialState() async throws {
        let started = expectation(description: "First provider turn started")
        let client = TeamFixtureClient(); await client.setup(pause: true, onFirstTurn: { started.fulfill() })
        let service = TeamRoundtableService(client: client), approved = try plan(config())
        let run = Task { await service.execute(plan: approved) }
        await fulfillment(of: [started], timeout: 5)
        run.cancel(); let result = await run.value
        XCTAssertEqual(result.state, "cancelled"); XCTAssertEqual(result.callsStarted, 1); XCTAssertTrue(result.usageUnknown)
        try result.validate()
        let calls = await client.log(); XCTAssertEqual(calls.count, 1)
    }
    @MainActor func testSetupReviewSaveReopenOneUseAndConfigurationEditsRevokeApproval() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let client = TeamFixtureClient(), service = TeamRoundtableService(client: client)
        let library = RoundtableLibrary(root: root, liveService: service), team = try config()
        await library.prepareTeam(team, catalog: models(), claude: "", codex: "/usr/bin/false", limits: { var l = LiveLimits(); l.maxCalls = 5; return l }())
        let reviewed = try XCTUnwrap(library.pendingLivePlan)
        XCTAssertEqual(library.draft.teamConfiguration, team)
        let before = await client.log(); XCTAssertTrue(before.isEmpty)
        library.approveLive(reviewed); library.approveLive(reviewed); await library.waitForLive()
        library.approveLive(reviewed); await library.waitForLive()
        let calls = await client.log(); XCTAssertEqual(calls.count, 5)
        let saved = try await RoundtableStore(root: root).load(library.draft.id)
        XCTAssertEqual(saved.liveRuns?.last?.team, team); XCTAssertEqual(saved.liveRuns?.last?.state, "complete")
        await library.save(asNew: true)
        XCTAssertNotEqual(library.draft.id, saved.id); XCTAssertEqual(library.draft.teamConfiguration, team)
        XCTAssertEqual(library.draft.liveRuns, saved.liveRuns)
        let reopened = RoundtableLibrary(root: root, liveService: service); await reopened.open(saved.id)
        XCTAssertNil(reopened.pendingLivePlan); XCTAssertEqual(reopened.draft.teamConfiguration, team)
        await reopened.prepareTeam(team, catalog: models(), claude: "", codex: "/usr/bin/false", limits: reviewed.limits)
        let old = try XCTUnwrap(reopened.pendingLivePlan)
        var changed = team; changed.members[0].model = models()[2]
        let changedSaved = await reopened.saveTeam(changed, for: reopened.draft); XCTAssertNotNil(changedSaved)
        reopened.approveLive(old); XCTAssertFalse(reopened.liveRunning)
        let final = await client.log(); XCTAssertEqual(final.count, 5)
    }
    @MainActor func testCancelledPreparationCannotArmAndSaveConflictsPreserveNewerTeam() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root), team = try config()
        let prep = Task {
            await library.prepareTeam(team, catalog: models(), claude: "", codex: "/usr/bin/false", limits: { var l = LiveLimits(); l.maxCalls = 5; return l }())
        }
        prep.cancel(); await prep.value; XCTAssertNil(library.pendingLivePlan)
        let first = await library.saveTeam(team, for: library.draft), saved = try XCTUnwrap(first)
        var foreign = saved; foreign.notes = "Newer record"; foreign.teamConfiguration?.members[0].focus = "Another window"
        let newer = try await RoundtableStore(root: root).save(foreign)
        let rejected = await library.saveTeam(team, for: saved); XCTAssertNil(rejected)
        let disk = try await RoundtableStore(root: root).load(saved.id); XCTAssertEqual(disk, newer)
    }
    func testLocalTeamPhasesReachAdapterWithDistinctSystemRolesAndUnchangedLimits() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let model = TeamModel(provider: .ollama, model: "fixture:small", source: "FIXTURE", digest: String(repeating: "a", count: 64), bytes: 20_000_000)
        let team = try TeamConfiguration.auto(providers: [.ollama], catalog: [model], size: 2)
        let transport = LocalFixtureTransport()
        let client = TeamTurnClient(root: root, local: LocalAIAdapter(transport: transport))
        let result = await TeamRoundtableService(client: client).execute(plan: try plan(team))
        XCTAssertEqual(result.state, "complete")
        let requests = await transport.log(), chats = requests.filter { $0.route == .chat }
        XCTAssertEqual(chats.count, 4)
        var instructions: [String] = [], inputs: [String] = []
        for chat in chats {
            let body = try JSONSerialization.jsonObject(with: XCTUnwrap(chat.body)) as! [String: Any]
            let messages = body["messages"] as! [[String: String]]
            instructions.append(try XCTUnwrap(messages.first?["content"])); inputs.append(try XCTUnwrap(messages.last?["content"]))
            XCTAssertEqual(body["model"] as? String, model.model)
            XCTAssertEqual((body["options"] as? [String: Int])?["num_predict"], 256)
            XCTAssertEqual((body["options"] as? [String: Int])?["num_ctx"], 2048)
            XCTAssertEqual(body["truncate"] as? Bool, false); XCTAssertNil(body["tools"])
        }
        XCTAssertTrue(instructions[0].contains("concise planning proposal")); XCTAssertTrue(instructions[1].contains("concise planning proposal"))
        XCTAssertTrue(instructions[2].contains("Critique the supplied proposals")); XCTAssertTrue(instructions[2].contains("Assumption, Tradeoff and Risk"))
        XCTAssertFalse(instructions[2].contains("Give only a concise planning proposal")); XCTAssertTrue(instructions[3].contains("concise decision brief"))
        XCTAssertTrue(instructions.allSatisfy { $0.contains("Never save or restore execution approval") })
        XCTAssertFalse(inputs[0].contains("LOCAL FIXTURE:")); XCTAssertTrue(inputs[2].contains("LOCAL FIXTURE:"))
    }
    func testLocalCompiledContextOverflowNeverCallsTransportAndSavedProvenanceCannotBeRelabelled() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let transport = LocalFixtureTransport(), client = TeamTurnClient(root: root, local: LocalAIAdapter(transport: transport))
        let model = models(.ollama)[0], team = try config(.ollama), approved = try plan(team)
        do { _ = try await client.turn(plan: approved, index: 0, model: model, prompt: String(repeating: "x", count: 4097)); XCTFail("Oversized local context allowed") } catch {}
        let calls = await transport.log(); XCTAssertTrue(calls.isEmpty)
        var result = LiveRunResult(plan: approved)
        result.turns = [LiveTurn(provider: "ollama", role: "Independent proposal 1", state: "succeeded", response: "FIXTURE", tokens: 1, model: model.model, warnings: [], error: nil, requestedModel: "other")]
        result.callsStarted = 1; XCTAssertThrowsError(try result.validate())
    }
    func testVersionFiveMigrationPreservesLegacyRowsAndBlocksOldWriter() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("local-data/roundtable");try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var old = RoundtableSession(); old.payloadVersion = 5; old.revision = 1
        let hex = try JSONEncoder().encode(old).map { String(format: "%02x", $0) }.joined()
        var db: OpaquePointer?;sqlite3_open(folder.appendingPathComponent("sessions.sqlite").path, &db)
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE sessions(id TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL,payload BLOB NOT NULL);INSERT INTO sessions VALUES('\(old.id.uuidString)',1,x'\(hex)');PRAGMA user_version=5", nil, nil, nil), SQLITE_OK);sqlite3_close(db)
        let loaded = try await RoundtableStore(root: root).load(old.id);XCTAssertEqual(loaded, old);XCTAssertNil(loaded.teamConfiguration)
        sqlite3_open(folder.appendingPathComponent("sessions.sqlite").path, &db)
        var stmt: OpaquePointer?;sqlite3_prepare_v2(db,"SELECT hex(payload),(SELECT user_version FROM pragma_user_version) FROM sessions",-1,&stmt,nil);sqlite3_step(stmt)
        XCTAssertEqual(String(cString: sqlite3_column_text(stmt,0)).lowercased(),hex);XCTAssertEqual(sqlite3_column_int(stmt,1),7)
        sqlite3_finalize(stmt);sqlite3_close(db)
    }
    @MainActor func testClosingReviewDuringStorageAwaitCannotRestoreLateApproval() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root), team = try config()
        await library.save()
        var db: OpaquePointer?;XCTAssertEqual(sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db),SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db,"BEGIN IMMEDIATE",nil,nil,nil),SQLITE_OK)
        let prep = Task { await library.prepareTeam(team, catalog: models(), claude: "", codex: "/usr/bin/false", limits: { var l = LiveLimits(); l.maxCalls = 5; return l }()) }
        for _ in 0..<1000 { if library.busy { break }; await Task.yield() }
        XCTAssertTrue(library.busy)
        library.dismissLiveApproval(); prep.cancel()
        XCTAssertEqual(sqlite3_exec(db,"COMMIT",nil,nil,nil),SQLITE_OK);sqlite3_close(db)
        await prep.value
        XCTAssertNil(library.pendingLivePlan); XCTAssertFalse(library.liveRunning)
    }
    func testDeadlineIncludesWaitingTurnAndStopsFurtherCalls() async throws {
        let client = TeamFixtureClient();await client.setup(pause: true)
        let clock = TeamFixtureClock([0,179.99])
        let result = await TeamRoundtableService(client: client, now: { clock.next() }).execute(plan: try plan(config()))
        XCTAssertEqual(result.state,"failed");XCTAssertEqual(result.callsStarted,1);XCTAssertTrue(result.usageUnknown)
        XCTAssertTrue(result.error?.contains("deadline") == true);try result.validate()
        let log = await client.log();XCTAssertEqual(log.count,1)
    }
    @MainActor func testChangedLocalWeightsBlockReviewWhileCloudSourceLabelsAreNotEntitlementChecks() async throws {
        let root = try fixture();defer { try? FileManager.default.removeItem(at: root) }
        let library = RoundtableLibrary(root: root), local = try config(.ollama)
        let changed = models(.ollama).map { TeamModel(provider: .ollama, model: $0.model, source: "Changed weights", digest: String(repeating:"b",count:64),bytes:$0.bytes) }
        var limits = LiveLimits();limits.maxCalls = 5
        await library.prepareTeam(local,catalog:changed,claude:"",codex:"",limits:limits)
        XCTAssertNil(library.pendingLivePlan);XCTAssertFalse(library.isSaved)
        let cloud = try config(), relabelled = models().map { TeamModel(provider:.codex,model:$0.model,source:"New cached provenance; access still unverified") }
        await library.prepareTeam(cloud,catalog:relabelled,claude:"",codex:"/usr/bin/false",limits:limits)
        XCTAssertNotNil(library.pendingLivePlan);library.dismissLiveApproval();XCTAssertFalse(library.liveRunning)
    }
}
