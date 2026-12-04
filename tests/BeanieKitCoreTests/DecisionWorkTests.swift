import XCTest
import Foundation
import CSQLite
@testable import BeanieKitCore

final class DecisionWorkTests:XCTestCase {
    struct Fixture {let root:URL;let project:WorkspaceProject;let store:RoundtableStore;let session:RoundtableSession;let decision:RoundtableDecision;let intent:DecisionWorkIntent}
    func fixture(question:String="Review the external website helpers") async throws -> Fixture {
        let root=URL(fileURLWithPath:NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("BeanieKit decision task "+UUID().uuidString)
        addTeardownBlock {try? FileManager.default.removeItem(at:root)}
        for marker in Workspace.markers {let url=root.appendingPathComponent(marker);try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true);try Data("Offline fixture only".utf8).write(to:url)}
        let project=try WorkspaceProject(name:"External gallery website",goal:"Improve the gallery project",folder:root.appendingPathComponent("never-read-project").path)
        let store=RoundtableStore(root:root,projectID:project.id,createProjectStorage:true);_ = try await store.list()
        var session=RoundtableSession();session.title="Gallery planning";session.prompt=question;session.notes="PRIVATE_SESSION_NOTE"
        let decision=try RoundtableDecision(session:session,choice:"Coordinate the website helpers",rationale:"ORIGIN_ONLY_RATIONALE",dissent:"ORIGIN_ONLY_DISSENT",nextSteps:"Keep the gallery behavior explicit")
        let unrelated=try RoundtableDecision(session:session,choice:"PRIVATE_OTHER_DECISION",rationale:"",dissent:"",nextSteps:"")
        session.decisions=[decision,unrelated];session=try await store.save(session)
        let origin=try ProjectDecisionReference(session:session,decisionID:decision.id)
        let intent=try DecisionWorkIntent(projectID:project.id,source:origin).editing(title:"Coordinate gallery helpers",outcome:"Update the selected helpers together",acceptance:"Compile the exact selected snapshot; browser behavior remains unchecked")
        return Fixture(root:root,project:project,store:store,session:session,decision:decision,intent:intent)
    }
    func sql(_ f:Fixture,_ query:String) throws {
        var db:OpaquePointer?;let url=f.root.appendingPathComponent("local-data/project-contexts/"+f.project.id.uuidString+"/roundtable/sessions.sqlite")
        guard sqlite3_open(url.path,&db)==SQLITE_OK else {throw POSIXError(.EIO)};defer {sqlite3_close(db)}
        guard sqlite3_exec(db,query,nil,nil,nil)==SQLITE_OK else {throw POSIXError(.EIO)}
    }
    func testCompleteOriginSavedAndReopenedWithoutReadingProjectOrGrantingAuthority() async throws {
        let f=try await fixture(),saved=try await f.store.createDecisionWork(f.intent)
        XCTAssertEqual(saved.id,f.intent.task.id);XCTAssertEqual(saved.revision,1);XCTAssertEqual(saved.scopeVersion,1)
        let reopened=try await RoundtableStore(root:f.root,projectID:f.project.id).projectWork(saved.id);XCTAssertEqual(reopened,saved)
        XCTAssertEqual(saved.source?.decision,f.decision);XCTAssertEqual(saved.source?.sessionRevision,f.session.revision)
        let text=try XCTUnwrap(saved.source?.context)
        for value in [f.decision.question,f.decision.choice,f.decision.rationale,f.decision.dissent,f.decision.nextSteps] {XCTAssertTrue(text.contains(value))}
        XCTAssertFalse(text.contains("PRIVATE_"));XCTAssertTrue(saved.notes.isEmpty && saved.builds.isEmpty && saved.assessments.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath:f.project.folder))
        XCTAssertFalse(FileManager.default.fileExists(atPath:f.root.appendingPathComponent("local-data/work-bundles").path))
    }
    func testTaskModelPromptIncludesOnlyReviewedCriteriaNotAutomaticOrigin() async throws {
        let f=try await fixture(),saved=try await f.store.createDecisionWork(f.intent)
        let snapshot=try ProjectSourceWork(saved),file=try WorkFile(id:"f1",path:"Gallery.swift",base:"func gallery() -> Int {1}\n")
        let attempt=try WorkAttempt(projectID:f.project.id,task:snapshot,files:[file],skills:[],behavior:WorkCapabilities(projectID:f.project.id).behavior,capabilitiesRevision:1,model:TeamModel(provider:.codex,model:"gpt-offline-review",source:"No model call"))
        let prompt=try MultiFileContract.prompt(attempt)
        for value in [saved.title,saved.outcome,saved.acceptance] {XCTAssertTrue(prompt.contains(value))}
        for value in ["PRIVATE_","ORIGIN_ONLY_",f.decision.question,f.project.folder] {XCTAssertFalse(prompt.contains(value))}
    }
    func testRetryMatchesExactInitialSaveEvenWhenSourceChangedAndNeverUpdatesCollision() async throws {
        let f=try await fixture(),saved=try await f.store.createDecisionWork(f.intent)
        var session=f.session;session.title="Changed source later";_ = try await f.store.save(session)
        let retry=try await f.store.createDecisionWork(f.intent);XCTAssertEqual(retry,saved)
        let rows=try await f.store.projectWorks(f.project.profile.id);XCTAssertEqual(rows,[saved])
        do {_ = try await f.store.createDecisionWork(f.intent.editing(title:"Different payload",outcome:saved.outcome,acceptance:saved.acceptance));XCTFail("Conflicting identity overwritten")} catch {}
        var edited=saved;edited.acceptance="Later owner criteria";edited=try await f.store.saveProjectWork(edited)
        do {_ = try await f.store.createDecisionWork(f.intent);XCTFail("Later edit overwritten or acknowledged as initial save")} catch {}
        let unchanged=try await f.store.projectWork(saved.id);XCTAssertEqual(unchanged,edited)
    }
    func testStaleSourceWrongProjectAndLegacyStoreCannotCreateTask() async throws {
        let f=try await fixture();var session=f.session;session.notes="Owner's later private edit";_ = try await f.store.save(session)
        do {_ = try await f.store.createDecisionWork(f.intent);XCTFail("Stale source accepted")} catch {}
        let other=RoundtableStore(root:f.root,projectID:UUID(),createProjectStorage:true)
        do {_ = try await other.createDecisionWork(f.intent);XCTFail("Cross project accepted")} catch {}
        do {_ = try await RoundtableStore(root:f.root).createDecisionWork(f.intent);XCTFail("Legacy context adopted") } catch {}
        let work=try await f.store.projectWorks(f.project.profile.id);XCTAssertTrue(work.isEmpty)
    }
    func testUnconfirmedMissingAndOversizedOriginsRefuseWithoutTruncation() async throws {
        let f=try await fixture();XCTAssertThrowsError(try ProjectDecisionReference(session:f.session,decisionID:UUID()))
        do {_ = try await fixture(question:String(repeating:"界",count:50000));XCTFail("Oversized complete origin accepted")} catch {XCTAssertTrue(error.localizedDescription.contains("128KB"),error.localizedDescription)}
    }
    func testFieldBoundsAndFullRecordBoundAreCheckedBeforeCreation() async throws {
        let f=try await fixture()
        for candidate in [f.intent.editing(title:"",outcome:"G",acceptance:"C"),f.intent.editing(title:String(repeating:"界",count:86),outcome:"G",acceptance:"C"),f.intent.editing(title:"T",outcome:String(repeating:"a",count:1201),acceptance:"C"),f.intent.editing(title:"T",outcome:"G",acceptance:String(repeating:"a",count:2049))] {
            do {_ = try await f.store.createDecisionWork(candidate);XCTFail("Invalid task created")} catch {}
        }
        let rows=try await f.store.projectWorks(f.project.profile.id);XCTAssertTrue(rows.isEmpty)
    }
    func testCompleteEncodedOriginAndCriteriaCanExceedBoundEvenWhenEveryFieldFits() async throws {
        let f=try await fixture(question:String(repeating:"q",count:128000))
        let large=f.intent.editing(title:String(repeating:"t",count:256),outcome:String(repeating:"o",count:1200),acceptance:String(repeating:"a",count:2048))
        XCTAssertLessThan(try JSONEncoder().encode(f.intent.task).count,131072)
        XCTAssertGreaterThan(try JSONEncoder().encode(large.task).count,131072)
        do {_ = try await f.store.createDecisionWork(large);XCTFail("Complete record was truncated or accepted over its bound")} catch {}
        let rows=try await f.store.projectWorks(f.project.profile.id);XCTAssertTrue(rows.isEmpty)
    }
    func testRejectedInsertRetainsSameIDForRetryAndSourceChangesStillRefuseAbsentTask() async throws {
        let f=try await fixture()
        // Initialize the existing work table, retaining unrelated owner work.
        var unrelated=ProjectWork(profileID:f.project.profile.id);unrelated.title="Other task";unrelated.outcome="Other";unrelated.acceptance="Inspect";_ = try await f.store.saveProjectWork(unrelated)
        try sql(f,"CREATE TRIGGER reject_decision_task BEFORE INSERT ON project_work BEGIN SELECT RAISE(ABORT,'fixture rejection'); END")
        do {_ = try await f.store.createDecisionWork(f.intent);XCTFail("Rejected insert succeeded")} catch {}
        try sql(f,"DROP TRIGGER reject_decision_task")
        let saved=try await f.store.createDecisionWork(f.intent);XCTAssertEqual(saved.id,f.intent.task.id)
        let rows=try await f.store.projectWorks(f.project.profile.id);XCTAssertEqual(rows.count,2)
        let fresh=try await fixture();var session=fresh.session;session.title="Later saved source";_ = try await fresh.store.save(session)
        do {_ = try await fresh.store.createDecisionWork(fresh.intent);XCTFail("Absent stale intent forced through")} catch {}
    }
    func testCancelledCreationDoesNotReadOrCreateReplacementStorage() async throws {
        let f=try await fixture(),absent=f.root.appendingPathComponent("never-created"),store=RoundtableStore(root:absent,projectID:f.project.id)
        let task=Task {withUnsafeCurrentTask {$0?.cancel()};return try await store.createDecisionWork(f.intent)}
        do {_ = try await task.value;XCTFail("Cancelled task saved")} catch {XCTAssertTrue(error is CancellationError)}
        XCTAssertFalse(FileManager.default.fileExists(atPath:absent.path))
    }
    @MainActor func testSourceReservationBlocksEditsAndRejectsWrongContextAndDirtyDraft() async throws {
        let f=try await fixture(),library=RoundtableLibrary(root:f.root,project:f.project);await library.open(f.session.id)
        let source=try await library.decisionSourceForWork(f.decision.id,replacing:f.session,root:f.root,projectID:f.project.id);XCTAssertEqual(source,f.intent.task.source)
        let token=try library.reserveDecisionWorkSave(f.session,root:f.root,projectID:f.project.id)
        XCTAssertTrue(library.busy);library.editTitle("Must not change");XCTAssertEqual(library.draft,f.session)
        library.releaseDecisionWorkSave(UUID());XCTAssertTrue(library.busy);library.releaseDecisionWorkSave(token);XCTAssertFalse(library.busy)
        library.editNotes("Keep this dirty draft")
        do {_ = try await library.decisionSourceForWork(f.decision.id,replacing:library.draft,root:f.root,projectID:f.project.id);XCTFail("Dirty source accepted")} catch {}
        XCTAssertEqual(library.draft.notes,"Keep this dirty draft")
        XCTAssertThrowsError(try library.reserveDecisionWorkSave(f.session,root:f.root,projectID:UUID()))
    }
}
