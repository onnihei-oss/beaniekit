import XCTest
@testable import BeanieKitCore

final class DeadlineTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Double
    init(_ value: Double = 100) { self.value = value }
    func read() -> Double { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ value: Double) { lock.lock(); self.value = value; lock.unlock() }
}
private actor LateDeadlineClient: TeamTurnExecuting {
    let clock: DeadlineTestClock
    let atTurn: Int
    let unknown: Bool
    var calls = 0
    init(_ clock: DeadlineTestClock, atTurn: Int = 0, unknown: Bool = false) { self.clock=clock;self.atTurn=atTurn;self.unknown=unknown }
    func count() -> Int { calls }
    func turn(plan: LivePlan, index: Int, model: TeamModel, prompt: String) async throws -> TeamTurnReply {
        calls += 1
        if index == atTurn { clock.set(301) }
        return TeamTurnReply(text:"Valid bounded late evidence",reportedModel:model.model,tokens:unknown ? nil : 17)
    }
}
private actor DeadlineMetadataTransport: LocalAITransport {
    let base = LocalFixtureTransport()
    let clock: DeadlineTestClock
    let expireAt: Int
    var count = 0
    var routes: [LocalRoute] = []
    init(_ clock: DeadlineTestClock, expireAt: Int) { self.clock=clock;self.expireAt=expireAt }
    func log() -> [LocalRoute] { routes }
    func send(_ route: LocalRoute, body: Data?, timeout: TimeInterval) async throws -> Data {
        count += 1; routes.append(route)
        let value = try await base.send(route, body: body, timeout: timeout)
        if count == expireAt { clock.set(301) }
        return value
    }
}
final class ExecutionDeadlineTests: XCTestCase {
    private func plan(local: Bool = false) throws -> LivePlan {
        let model = local ? TeamModel(provider:.ollama,model:"fixture:small",source:"Offline fixture",digest:String(repeating:"a",count:64),bytes:20_000_000) : TeamModel(provider:.codex,model:"gpt-fixture-a",source:"Offline fixture")
        let members = [TeamMember(model:model,focus:"Product"),TeamMember(model:model,focus:"Risks")]
        let team = TeamConfiguration(members:members,reviewer:members[0].id,summarizer:members[1].id)
        var session=RoundtableSession();session.prompt="A simple BeanieKit planning question";session.teamConfiguration=team
        var limits=LiveLimits();limits.maxCalls=team.callCount
        return try LivePlan(session:session,claude:"/usr/bin/false",codex:"/usr/bin/false",limits:limits,team:team)
    }
    func testFrozenDeadlineBoundsDoNotRenewOnRepeatedReadsAndRejectBadClocks() throws {
        let clock=DeadlineTestClock(),deadline=try ExecutionDeadline(seconds:30,now:clock.read)
        clock.set(110);let child=try deadline.bounded(to:8)
        XCTAssertEqual(child.expiresAt,118);clock.set(117);XCTAssertEqual(try child.remaining(),1)
        XCTAssertEqual(try deadline.remaining(),13);clock.set(118);XCTAssertThrowsError(try child.remaining())
        clock.set(99);XCTAssertThrowsError(try deadline.remaining());clock.set(.nan);XCTAssertThrowsError(try deadline.remaining())
        for value in [0.0,-1,.nan,.infinity,301] { XCTAssertThrowsError(try ExecutionDeadline(seconds:value)) }
    }
    func testSharedBootClockRequestIsBoundedAndNotAnApprovalOrSavedField() throws {
        let before=ExecutionClock.seconds(),deadline=try ExecutionDeadline(seconds:15)
        let fields=try deadline.requestFields,ns=try XCTUnwrap(fields["deadlineNanoseconds"] as? UInt64)
        XCTAssertEqual(Set(fields.keys),["deadlineNanoseconds","bootSessionID"])
        XCTAssertNotNil(UUID(uuidString:try XCTUnwrap(fields["bootSessionID"] as? String)))
        XCTAssertGreaterThan(Double(ns)/1_000_000_000,before);XCTAssertLessThanOrEqual(try deadline.remaining(),15)
        let session=RoundtableSession(),encoded=String(decoding:try JSONEncoder().encode(session),as:UTF8.self)
        XCTAssertFalse(encoded.contains("bootSessionID"));XCTAssertFalse(encoded.contains("deadlineNanoseconds"))
    }
    func testValidLateReplyBeforeTimerWinsRetainsTextKnownUsageAndNeverCompletesOrDispatchesNext() async throws {
        for turn in [0,3] {
            let clock=DeadlineTestClock(),client=LateDeadlineClient(clock,atTurn:turn)
            let result=await TeamRoundtableService(client:client,now:clock.read).execute(plan:try plan())
            XCTAssertEqual(result.state,"failed");XCTAssertEqual(result.callsStarted,turn+1)
            XCTAssertEqual(result.turns.last?.response,"Valid bounded late evidence");XCTAssertEqual(result.turns.last?.state,"succeeded")
            XCTAssertEqual(result.reportedTokens,(turn+1)*17);XCTAssertFalse(result.usageUnknown)
            XCTAssertTrue(result.error?.contains("deadline") == true);try result.validate()
            let count=await client.count();XCTAssertEqual(count,turn+1)
        }
    }
    func testUnknownLateReplyRemainsUnknownAndCannotPermitAnotherCall() async throws {
        let clock=DeadlineTestClock(),client=LateDeadlineClient(clock,unknown:true)
        let result=await TeamRoundtableService(client:client,now:clock.read).execute(plan:try plan())
        XCTAssertEqual(result.state,"failed");XCTAssertTrue(result.usageUnknown);XCTAssertEqual(result.reportedTokens,0)
        XCTAssertEqual(result.turns.first?.response,"Valid bounded late evidence");let count=await client.count();XCTAssertEqual(count,1)
    }
    func testProductionExistentialDispatchStopsAfterEachLocalMetadataAwaitBeforeChat() async throws {
        for step in 1...4 {
            let clock=DeadlineTestClock(),transport=DeadlineMetadataTransport(clock,expireAt:step)
            let client: any TeamTurnExecuting=TeamTurnClient(root:URL(fileURLWithPath:"/invalid-workspace"),local:LocalAIAdapter(transport:transport))
            let approved=try plan(local:true),deadline=try ExecutionDeadline(seconds:15,now:clock.read)
            do { _ = try await client.turn(plan:approved,index:0,model:approved.team!.members[0].model,prompt:approved.question,deadline:deadline);XCTFail("Expired metadata permitted inference") } catch {}
            let log=await transport.log();XCTAssertEqual(log.count,step);XCTAssertFalse(log.contains(.chat))
        }
    }
    func testConcreteLocalLateReplyIsKeptByTeamAndStopsWithoutSecondInference() async throws {
        let clock=DeadlineTestClock(),transport=DeadlineMetadataTransport(clock,expireAt:5)
        let client=TeamTurnClient(root:URL(fileURLWithPath:"/invalid-workspace"),local:LocalAIAdapter(transport:transport))
        let result=await TeamRoundtableService(client:client,now:clock.read).execute(plan:try plan(local:true))
        XCTAssertEqual(result.state,"failed");XCTAssertEqual(result.callsStarted,1);XCTAssertEqual(result.reportedTokens,21)
        XCTAssertFalse(result.usageUnknown);XCTAssertTrue(result.turns[0].response.contains("LOCAL FIXTURE"))
        let log=await transport.log();XCTAssertEqual(log.filter { $0 == .chat }.count,1);try result.validate()
    }
    func testNativeSingleTurnDeadlineCrossesRealPythonClockWithoutAnyProviderProcess() async throws {
        let root=URL(fileURLWithPath:NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Deadline clock fixture \(UUID())")
        defer { try? FileManager.default.removeItem(at:root) }
        for marker in Workspace.markers {
            let path=root.appendingPathComponent(marker);try FileManager.default.createDirectory(at:path.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data("clock fixture".utf8).write(to:path)
        }
        let repo=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        try FileManager.default.copyItem(at:repo.appendingPathComponent("roundtable/live_service.py"),to:root.appendingPathComponent("roundtable/live_service.py"))
        let helper="""
        import json,pathlib
        import live_service as live
        root=pathlib.Path.cwd()
        request=json.loads((root/'request.json').read_text())
        end=live.request_deadline(request,request['timeout'])
        remaining=end-live.continuous_seconds()
        assert 0 < remaining <= request['timeout']
        live.atomic_checkpoint(root/'clock-check.json',{'sameBoot':request['bootSessionID']==live.boot_session_id(),'remainingWithinReviewedBound':0<remaining<=request['timeout']})
        live.atomic_checkpoint(root/'reply.json',{'response':'Native and Python deadline agree','model':None,'tokens':3,'warnings':[],'deadlineExceeded':False})
        print('{"state":"complete"}')
        """
        try Data(helper.utf8).write(to:root.appendingPathComponent("roundtable/team_turn.py"))
        let id=UUID(),model=TeamModel(provider:.codex,model:"gpt-fixture",source:"No provider process")
        let result=try await TeamTurnClient(root:root).singleTurn(id:id,sessionID:UUID(),model:model,prompt:"Clock fixture only",claude:"/usr/bin/false",codex:"/usr/bin/false",timeout:15)
        XCTAssertEqual(result.text,"Native and Python deadline agree");XCTAssertFalse(result.deadlineExceeded)
        let evidence=root.appendingPathComponent("local-data/roundtable/team-turns/"+id.uuidString+"-0/clock-check.json")
        let checks=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:evidence)) as? [String:Bool])
        XCTAssertEqual(checks,["sameBoot":true,"remainingWithinReviewedBound":true])
    }
    func testLegacyNativeBridgeCannotAcceptCompleteCheckpointAfterFrozenDeadline() async throws {
        let root=URL(fileURLWithPath:NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Legacy deadline fixture \(UUID())")
        defer { try? FileManager.default.removeItem(at:root) }
        for marker in Workspace.markers + ["roundtable/live_service.py"] {
            let path=root.appendingPathComponent(marker);try FileManager.default.createDirectory(at:path.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data("non-executable fixture".utf8).write(to:path)
        }
        var session=RoundtableSession();session.prompt="Legacy fixture only"
        let approved=try LivePlan(session:session,claude:"/usr/bin/false",codex:"/usr/bin/false",limits:LiveLimits())
        let clock=DeadlineTestClock(),service=SubscriptionLiveService(root:root,now:clock.read,runner: { request in
            var completed=LiveRunResult(plan:approved);completed.state="complete";completed.callsStarted=4;completed.reportedTokens=12
            completed.turns=(0..<4).map { index in LiveTurn(provider:index==0 || index==3 ? "claude" : "codex",role:"Fixture",state:"succeeded",response:"Complete validated fixture reply",tokens:3,model:nil,warnings:[],error:nil) }
            do { try JSONEncoder().encode(completed).write(to:request.directory.appendingPathComponent("result.json")) } catch { XCTFail("Fixture checkpoint failed: \(error)") }
            clock.set(301)
            return ScriptResult(status:.succeeded,exitCode:0,output:"fixed bridge",truncated:false)
        })
        let result=await service.execute(plan:approved)
        XCTAssertEqual(result.state,"failed");XCTAssertTrue(result.error?.contains("deadline") == true)
        XCTAssertEqual(result.reportedTokens,12);XCTAssertEqual(result.turns.count,4);XCTAssertTrue(result.turns.allSatisfy { $0.state == "succeeded" })
        XCTAssertFalse(result.usageUnknown);try result.validate()
    }
    func testAlreadyExpiredClientEntryPerformsNoMetadataOrFilesystemWork() async throws {
        let clock=DeadlineTestClock(),transport=DeadlineMetadataTransport(clock,expireAt:0)
        let client: any TeamTurnExecuting=TeamTurnClient(root:URL(fileURLWithPath:"/invalid-workspace"),local:LocalAIAdapter(transport:transport))
        let approved=try plan(local:true),deadline=try ExecutionDeadline(seconds:1,now:clock.read);clock.set(102)
        do { _ = try await client.turn(plan:approved,index:0,model:approved.team!.members[0].model,prompt:approved.question,deadline:deadline);XCTFail("Expired client invoked") } catch {}
        let log=await transport.log();XCTAssertTrue(log.isEmpty)
    }
}
