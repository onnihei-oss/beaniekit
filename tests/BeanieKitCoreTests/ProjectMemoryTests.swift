import XCTest
import CSQLite
@testable import BeanieKitCore

final class ProjectMemoryTests: XCTestCase {
    private func root() throws -> URL {
        let root=URL(fileURLWithPath:NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Memory café \(UUID())")
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        for marker in Workspace.markers {
            let file=root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data("fixture".utf8).write(to:file)
        }
        return root
    }
    private func profile(_ id:String="beaniekit") throws -> ProjectProfile {
        try XCTUnwrap(ProjectProfiles.decode(Data("{\"schema_version\":1,\"profiles\":{\"\(id)\":{\"description\":\"Native app\",\"review_gate\":\"Real test\",\"skills\":[],\"mcp\":[],\"cli\":[]}}}".utf8)).first)
    }
    private func sql(_ root:URL,_ sql:String)throws {
        var db:OpaquePointer?;XCTAssertEqual(sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path,&db),SQLITE_OK)
        defer {sqlite3_close(db)};XCTAssertEqual(sqlite3_exec(db,sql,nil,nil,nil),SQLITE_OK)
    }
    func testOwnerMemoryRoundTripsByProjectAndUsesOptimisticConcurrency()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)}
        let store=RoundtableStore(root:root)
        let empty=try await store.projectMemory("beaniekit");XCTAssertNil(empty)
        var memory=ProjectMemory(profileID:"beaniekit");memory.goals="Retro PC identity 🧶";memory.decisions="Keep readable body text";memory.assumptions="Unverified animation cost";memory.nextSteps="Measure frame timing"
        let saved=try await store.saveProjectMemory(memory);XCTAssertEqual(saved.revision,1)
        let reopened=try await RoundtableStore(root:root).projectMemory("beaniekit");XCTAssertEqual(reopened,saved)
        let other=try await store.projectMemory("game-prototype");XCTAssertNil(other)
        var updated=saved;updated.goals="New goals";let newer=try await store.saveProjectMemory(updated)
        do {_ = try await store.saveProjectMemory(saved);XCTFail("Stale memory overwrote new revision")}catch {}
        do {_ = try await store.saveProjectMemory(memory);XCTFail("Duplicate profile overwrote memory")}catch {}
        let kept=try await store.projectMemory("beaniekit");XCTAssertEqual(kept,newer)
    }
    func testExactSelectionDoesNotLeakOtherFieldsOrDecisionsAndNeverTruncates()throws {
        var memory=ProjectMemory(profileID:"beaniekit");memory.revision=1
        memory.goals="PUBLIC GOAL";memory.decisions="PRIVATE DECISION";memory.assumptions="PRIVATE ASSUMPTION";memory.nextSteps="PRIVATE TASK"
        let context=try ProjectContext(memory:memory,fields:[.goals],decisionIDs:[])
        XCTAssertTrue(context.text.contains("PUBLIC GOAL"));XCTAssertFalse(context.text.contains("PRIVATE"));XCTAssertTrue(context.text.contains("never tool access"))
        let starter=try ProjectStarter(profile:profile(),task:"Improve the UI",context:context)
        XCTAssertTrue(starter.question.hasSuffix(context.text))
        let plain=try ProjectStarter(profile:profile(),task:"Improve the UI");XCTAssertFalse(plain.question.contains("PUBLIC GOAL"))
        XCTAssertThrowsError(try ProjectStarter(profile:profile("game-prototype"),task:"Other project",context:context))
        XCTAssertThrowsError(try ProjectContext(memory:memory,fields:[],decisionIDs:[]))
        XCTAssertThrowsError(try ProjectContext(memory:memory,fields:[],decisionIDs:["missing"]))
        memory.goals=String(repeating:"g",count:4096);memory.decisions=String(repeating:"d",count:4096);memory.assumptions=String(repeating:"a",count:4096)
        XCTAssertThrowsError(try ProjectContext(memory:memory,fields:[.goals,.decisions,.assumptions],decisionIDs:[]))
        memory.goals=String(repeating:"🧶",count:1025);XCTAssertThrowsError(try memory.validate())
    }
    func testImportedDecisionRetainsQuestionRationaleDissentAndSourceWithoutOtherSessionData()throws {
        var session=RoundtableSession();session.revision=2;session.title="Saved design discussion";session.prompt="Original question";session.notes="PRIVATE SESSION NOTES";session.localPlanningBrief="PRIVATE LOCAL BRIEF"
        let decision=try RoundtableDecision(session:session,choice:"Use matching robotic arms",rationale:"Preserve identity",dissent:"Wrist motion still uncertain",nextSteps:"Review whole clips")
        session.decisions=[decision]
        let reference=try ProjectDecisionReference(session:session,decisionID:decision.id)
        var memory=ProjectMemory(profileID:"beaniekit");memory.revision=1;try memory.add(reference)
        XCTAssertThrowsError(try memory.add(reference))
        let context=try ProjectContext(memory:memory,fields:[],decisionIDs:[reference.id])
        for text in [decision.choice,decision.rationale,decision.dissent,decision.nextSteps,decision.question,session.id.uuidString,decision.id.uuidString,"revision 2"] {XCTAssertTrue(context.text.contains(text))}
        XCTAssertFalse(context.text.contains("PRIVATE"));XCTAssertFalse(context.text.contains("approve to run"))
        memory.removeReference(reference.id);XCTAssertTrue(memory.savedDecisions.isEmpty)
        XCTAssertEqual(session.decisions,[decision])
        session.revision=0;XCTAssertThrowsError(try ProjectDecisionReference(session:session,decisionID:decision.id))
    }
    func testFutureAndCorruptMemoryCannotBeLoadedOrOverwrittenByBlankRecord()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)}
        let store=RoundtableStore(root:root);var memory=ProjectMemory(profileID:"beaniekit");memory.goals="Keep me"
        let saved=try await store.saveProjectMemory(memory)
        var json=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(saved)) as? [String:Any]);json["version"]=2
        let future=String(decoding:try JSONSerialization.data(withJSONObject:json),as:UTF8.self).replacingOccurrences(of:"'",with:"''")
        try sql(root,"UPDATE project_memory SET payload='\(future)'")
        do {_ = try await store.projectMemory("beaniekit");XCTFail("Future memory accepted")}catch {}
        do {_ = try await store.saveProjectMemory(memory);XCTFail("Future memory overwritten")}catch {}
        try sql(root,"UPDATE project_memory SET payload='broken'")
        do {_ = try await store.projectMemory("beaniekit");XCTFail("Corrupt memory accepted")}catch {}
    }
    @MainActor func testSelectedMemoryCreatesIndependentSavedQuestionAndReopenGrantsNothing()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)}
        let store=RoundtableStore(root:root),library=RoundtableLibrary(root:root)
        var memory=ProjectMemory(profileID:"beaniekit");memory.goals="Use the retro PC";memory.assumptions="PRIVATE ASSUMPTION"
        let saved=try await store.saveProjectMemory(memory)
        let context=try ProjectContext(memory:saved,fields:[.goals],decisionIDs:[])
        let starter=try ProjectStarter(profile:profile(),task:"Polish the menu",context:context)
        library.editNotes("PRIVATE UNSAVED DRAFT");let reviewed=library.draft
        let created=await library.createProjectSession(starter,replacing:reviewed);XCTAssertTrue(created,library.error)
        XCTAssertEqual(library.draft.prompt,starter.question);XCTAssertFalse(library.draft.prompt.contains("PRIVATE"));XCTAssertEqual(library.draft.notes,"")
        let reopened=RoundtableLibrary(root:root);await reopened.open(library.draft.id)
        XCTAssertEqual(reopened.draft,library.draft);XCTAssertNil(reopened.pendingLivePlan);XCTAssertFalse(reopened.liveWorkPending)
        var newer=saved;newer.goals="Changed later";_ = try await store.saveProjectMemory(newer)
        XCTAssertTrue(reopened.draft.prompt.contains("Use the retro PC"));XCTAssertFalse(reopened.draft.prompt.contains("Changed later"))
    }
    @MainActor func testStaleMemoryFailsAtomicallyBeforeNewSessionWriteAndPreservesDraft()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)}
        let store=RoundtableStore(root:root),library=RoundtableLibrary(root:root)
        var memory=ProjectMemory(profileID:"beaniekit");memory.goals="Reviewed goals"
        let saved=try await store.saveProjectMemory(memory),context=try ProjectContext(memory:saved,fields:[.goals],decisionIDs:[])
        let starter=try ProjectStarter(profile:profile(),task:"Task",context:context)
        library.editNotes("Keep this draft");let reviewed=library.draft
        var changed=saved;changed.goals="Changed in another window";_ = try await store.saveProjectMemory(changed)
        let created=await library.createProjectSession(starter,replacing:reviewed);XCTAssertFalse(created)
        XCTAssertEqual(library.draft,reviewed);XCTAssertTrue(library.error.contains("memory changed"));XCTAssertNil(library.pendingLivePlan)
        let sessions=try await store.list();XCTAssertTrue(sessions.isEmpty)
    }
    func testLinkedStorageAndInvalidProjectIDsAreRefusedWithoutOutsideWrite()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)}
        XCTAssertThrowsError(try ProjectMemory(profileID:"../private").validate())
        let outside=root.appendingPathComponent("outside");try FileManager.default.createDirectory(at:outside,withIntermediateDirectories:true)
        try FileManager.default.createSymbolicLink(at:root.appendingPathComponent("local-data"),withDestinationURL:outside)
        do {_ = try await RoundtableStore(root:root).saveProjectMemory(ProjectMemory(profileID:"beaniekit"));XCTFail("Linked storage accepted")}catch {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath:outside.path).isEmpty)
    }
    @MainActor func testLargerSelectedMemoryReachesCloudTeamReviewExactlyAndEditsRevokeIt()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)}
        let store=RoundtableStore(root:root),library=RoundtableLibrary(root:root)
        var memory=ProjectMemory(profileID:"beaniekit");memory.goals=String(repeating:"Reviewed goal. ",count:220);memory.assumptions="PRIVATE ASSUMPTION"
        let saved=try await store.saveProjectMemory(memory),context=try ProjectContext(memory:saved,fields:[.goals],decisionIDs:[])
        let starter=try ProjectStarter(profile:profile(),task:"A focused task",context:context)
        let created=await library.createProjectSession(starter,replacing:library.draft);XCTAssertTrue(created)
        XCTAssertGreaterThan(library.draft.prompt.utf8.count,2048)
        let models=[TeamModel(provider:.codex,model:"gpt-a",source:"offline fixture"),TeamModel(provider:.claude,model:"claude-sonnet-memory-fixture",source:"offline fixture")]
        let team=try TeamConfiguration.auto(providers:[.codex,.claude],catalog:models,size:2)
        var limits=LiveLimits();limits.maxCalls=team.callCount
        await library.prepareTeam(team,catalog:models,claude:"/usr/bin/false",codex:"/usr/bin/false",limits:limits)
        let plan=try XCTUnwrap(library.pendingLivePlan,library.error)
        XCTAssertEqual(plan.question,starter.question);XCTAssertFalse(plan.question.contains("PRIVATE"));XCTAssertFalse(library.liveWorkPending)
        XCTAssertEqual(try team.prompt(question:plan.question,turn:0,turns:[]),try team.proposalPrompt(question:plan.question,participant:0))
        library.editInputs(prompt:"Changed after review",mode:"quick",objective:"plan");XCTAssertNil(library.pendingLivePlan)
        library.approveLive(plan);XCTAssertFalse(library.liveWorkPending)
    }
    @MainActor func testOversizedLocalInitialContextIsRefusedBeforeSaveOrAnyCloudTurn()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)}
        let library=RoundtableLibrary(root:root)
        library.editInputs(prompt:String(repeating:"q",count:4000),mode:"quick",objective:"plan")
        let original=library.draft
        let models=[TeamModel(provider:.codex,model:"gpt-a",source:"fixture"),TeamModel(provider:.ollama,model:"fixture:3b",source:"fixture",digest:String(repeating:"a",count:64),bytes:20_000_000)]
        let team=try TeamConfiguration.auto(providers:[.codex,.ollama],catalog:models,size:2)
        var limits=LiveLimits();limits.maxCalls=team.callCount
        await library.prepareTeam(team,catalog:models,claude:"",codex:"/usr/bin/false",limits:limits)
        XCTAssertNil(library.pendingLivePlan);XCTAssertFalse(library.liveWorkPending);XCTAssertEqual(library.draft,original)
        XCTAssertTrue(library.error.contains("4096"));XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent("local-data").path))
        XCTAssertThrowsError(try LivePlan(session:original,claude:"",codex:"/usr/bin/false",limits:limits,team:team))
    }

    func testMemoryChangeCommittedByAnotherConnectionBeforeSessionTransactionIsRechecked()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)}
        let store=RoundtableStore(root:root);var memory=ProjectMemory(profileID:"beaniekit");memory.goals="Reviewed"
        let saved=try await store.saveProjectMemory(memory)
        var changed=saved;changed.revision+=1;changed.goals="Changed under a concurrent writer lock"
        let hex=try JSONEncoder().encode(changed).map {String(format:"%02x",$0)}.joined()
        let ready=DispatchSemaphore(value:0),done=DispatchSemaphore(value:0)
        let path=root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path
        DispatchQueue.global().async {
            var db:OpaquePointer?;XCTAssertEqual(sqlite3_open(path,&db),SQLITE_OK)
            defer {sqlite3_close(db);done.signal()}
            XCTAssertEqual(sqlite3_exec(db,"BEGIN IMMEDIATE",nil,nil,nil),SQLITE_OK)
            XCTAssertEqual(sqlite3_exec(db,"UPDATE project_memory SET revision=2,payload=x'\(hex)' WHERE profile_id='beaniekit'",nil,nil,nil),SQLITE_OK)
            ready.signal();Thread.sleep(forTimeInterval:0.4)
            XCTAssertEqual(sqlite3_exec(db,"COMMIT",nil,nil,nil),SQLITE_OK)
        }
        XCTAssertEqual(ready.wait(timeout:.now()+2),.success)
        do {_ = try await store.save(RoundtableSession(),matchingProjectMemory:saved);XCTFail("Stale snapshot wrote a session after concurrent commit")}catch {XCTAssertTrue(error.localizedDescription.contains("memory changed"))}
        XCTAssertEqual(done.wait(timeout:.now()+2),.success)
        let sessions=try await store.list();XCTAssertTrue(sessions.isEmpty)
        let latest=try await store.projectMemory("beaniekit");XCTAssertEqual(latest,changed)
    }
    func testThirtyTwoRecordCapDoesNotBlockUpdatesOrRemoveOldMemory()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)}
        let store=RoundtableStore(root:root)
        for index in 0..<32 {_ = try await store.saveProjectMemory(ProjectMemory(profileID:"project-\(index)"))}
        do {_ = try await store.saveProjectMemory(ProjectMemory(profileID:"one-more"));XCTFail("Record cap bypassed")}catch {}
        let loaded=try await store.projectMemory("project-0");var prior=try XCTUnwrap(loaded);prior.goals="Update remains available at capacity"
        let saved=try await store.saveProjectMemory(prior);XCTAssertEqual(saved.revision,2)
        let other=try await store.projectMemory("project-31");XCTAssertNotNil(other)
    }

}
