import XCTest
import Foundation
import CSQLite
@testable import BeanieKitCore

final class WorkResultReviewTests:XCTestCase {
    struct Fixture {let root:URL;let project:WorkspaceProject;let store:RoundtableStore;let task:ProjectWork;let attempt:WorkAttempt}
    func fixture(staged:Bool=true,realFolder:Bool=false) async throws -> Fixture {
        let root=URL(fileURLWithPath:NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("BeanieKit result fixture "+UUID().uuidString)
        addTeardownBlock {try? FileManager.default.removeItem(at:root)}
        for name in Workspace.markers {let p=root.appendingPathComponent(name);try FileManager.default.createDirectory(at:p.deletingLastPathComponent(),withIntermediateDirectories:true);try Data("Inert fixture\n".utf8).write(to:p)}
        let folder=root.appendingPathComponent("external-project"),project=try WorkspaceProject(name:"External portfolio",goal:"Improve the gallery",folder:folder.path)
        let store=RoundtableStore(root:root,projectID:project.id,createProjectStorage:true);_ = try await store.list()
        var task=ProjectWork(profileID:project.profile.id);task.title="Improve gallery";task.outcome="Coordinate helper values";task.acceptance="Inspect the helpers; verify runtime separately";task.notes="PRIVATE_TASK_NOTE"
        task=try await store.saveProjectWork(task)
        _ = try await store.saveWorkCapabilities(WorkCapabilities(projectID:project.id))
        let file=try WorkFile(id:"f1",path:"Gallery.swift",base:"func gallery() -> Int {1}\n")
        if realFolder {try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false);try Data(file.base.utf8).write(to:folder.appendingPathComponent(file.path))}
        var attempt=try WorkAttempt(projectID:project.id,task:ProjectSourceWork(task),files:[file],skills:[],behavior:WorkCapabilities(projectID:project.id).behavior,capabilitiesRevision:1,model:TeamModel(provider:.codex,model:"gpt-result-fixture",source:"No call"))
        attempt=try await store.saveWorkAttempt(attempt)
        attempt.response=String(decoding:try JSONSerialization.data(withJSONObject:["version":1,"summary":"Improve gallery helper","files":[["id":"f1","baseSHA256":file.hash,"edits":[["old":"{1}","new":"{2}"]]]]]),as:UTF8.self)
        attempt.state="proposed";attempt.tokens=80;attempt=try await store.saveWorkAttempt(attempt)
        if staged {attempt.state="staging";attempt=try await store.saveWorkAttempt(attempt);attempt.manifestHash=try WorkBundleFiles.stage(root:root,attempt:attempt);attempt.state="staged";attempt=try await store.saveWorkAttempt(attempt)}
        return Fixture(root:root,project:project,store:store,task:task,attempt:attempt)
    }
    func value(_ f:Fixture,verdict:WorkResultVerdict = .needsChanges) async throws -> WorkResultAssessment {
        try WorkResultAssessment(snapshot:await f.store.workResultSnapshot(f.attempt.id),verdict:verdict,performed:"Reviewed the exact helper source; runtime not run",reason:"The helper is clearer",unresolved:"Runtime behavior remains unchecked",nextStep:"Test the gallery in its real project")
    }
    func sql(_ f:Fixture,_ text:String) throws {
        var db:OpaquePointer?;let path=f.root.appendingPathComponent("local-data/project-contexts/"+f.project.id.uuidString+"/roundtable/sessions.sqlite").path
        XCTAssertEqual(sqlite3_open(path,&db),SQLITE_OK);defer {sqlite3_close(db)};XCTAssertEqual(sqlite3_exec(db,text,nil,nil,nil),SQLITE_OK)
    }
    func failedCheck(_ f:Fixture) async throws -> WorkCheck {
        var check=try WorkCheck(attempt:f.attempt,plugin:.swiftLibrary,sources:Dictionary(uniqueKeysWithValues:WorkBuildContract.sources.map {($0,String(repeating:"a",count:64))}))
        var caps=try await f.store.workCapabilities();caps.plugins=[.swiftLibrary];_ = try await f.store.saveWorkCapabilities(caps)
        check=try await f.store.saveWorkCheck(check);check.state="failed";check.message="Fixed failure evidence; compiler was not invoked";return try await f.store.saveWorkCheck(check)
    }
    func testDurableOwnerReviewWithoutProjectReadOrAutomaticActions() async throws {
        let f=try await fixture(),value=try await value(f),saved=try await f.store.saveWorkResult(value)
        XCTAssertEqual(saved.revision,1);let reopened=RoundtableStore(root:f.root,projectID:f.project.id)
        let rows=try await reopened.workResults();XCTAssertEqual(rows,[saved]);XCTAssertEqual(saved.snapshot.task.acceptance,f.task.acceptance)
        let encoded=String(decoding:try JSONEncoder().encode(saved),as:UTF8.self)
        XCTAssertFalse(encoded.contains("PRIVATE_TASK_NOTE"));XCTAssertFalse(encoded.contains(f.project.folder))
        XCTAssertFalse(FileManager.default.fileExists(atPath:f.project.folder))
        let checks=try await reopened.workChecks(),mutations=try await reopened.workMutations();XCTAssertTrue(checks.isEmpty);XCTAssertTrue(mutations.isEmpty)
    }
    func testAcceptedReviewIsOwnerReportNotARequiredSuccessfulCompiler() async throws {
        let f=try await fixture();_ = try await failedCheck(f)
        let saved=try await f.store.saveWorkResult(value(f,verdict:.accepted));XCTAssertEqual(saved.verdict,.accepted)
        XCTAssertTrue(saved.snapshot.checks.first!.summary.contains("failed"));XCTAssertTrue(saved.performed.contains("runtime not run"))
        let work=try await f.store.projectWork(f.task.id);XCTAssertEqual(work,f.task);XCTAssertTrue(work!.assessments.isEmpty)
    }
    func testUnstagedCandidateCannotBeReviewed() async throws {
        let f=try await fixture(staged:false)
        do {_ = try await value(f);XCTFail("Unstaged result reviewed")} catch {}
    }
    func testChangedTaskRefusesFirstSaveButExactCommittedRetryReconciles() async throws {
        let f=try await fixture(),pending=try await value(f),committed=try await f.store.saveWorkResult(pending)
        var task=f.task;task.acceptance="New owner checks";_ = try await f.store.saveProjectWork(task)
        let retried=try await f.store.saveWorkResult(pending);XCTAssertEqual(retried,committed)
        let fresh=try WorkResultAssessment(snapshot:pending.snapshot,verdict:.accepted,performed:"Reviewed source",reason:"Looks good",unresolved:"",nextStep:"")
        do {_ = try await f.store.saveWorkResult(fresh);XCTFail("Stale first save admitted")} catch {}
        do {_ = try await f.store.workResultSnapshot(f.attempt.id);XCTFail("Old task reviewed as current")} catch {}
        let rows=try await f.store.workResults();XCTAssertEqual(rows.count,1);XCTAssertEqual(rows[0].snapshot.task.acceptance,f.task.acceptance)
    }
    func testNewFailedCheckMakesAnOpenReviewStale() async throws {
        let f=try await fixture(),pending=try await value(f);_ = try await failedCheck(f)
        do {_ = try await f.store.saveWorkResult(pending);XCTFail("Changed evidence ignored")} catch {}
        let snapshot=try await f.store.workResultSnapshot(f.attempt.id);XCTAssertNotEqual(snapshot,pending.snapshot);XCTAssertEqual(snapshot.checks.count,1)
        _ = try await f.store.saveWorkResult(value(f))
    }
    func testActiveCheckBlocksReviewUntilTerminalEvidenceSaved() async throws {
        let f=try await fixture();var caps=try await f.store.workCapabilities();caps.plugins=[.swiftLibrary];_ = try await f.store.saveWorkCapabilities(caps)
        let check=try WorkCheck(attempt:f.attempt,plugin:.swiftLibrary,sources:Dictionary(uniqueKeysWithValues:WorkBuildContract.sources.map {($0,String(repeating:"b",count:64))}))
        _ = try await f.store.saveWorkCheck(check)
        do {_ = try await value(f);XCTFail("In-progress evidence captured")} catch {}
    }
    func testWrongProjectAndAlteredIdentityAreRefused() async throws {
        let a=try await fixture(),b=try await fixture(),value=try await value(a)
        do {_ = try await b.store.saveWorkResult(value);XCTFail("Cross-project review")} catch {}
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(value)) as? [String:Any])
        var snapshot=try XCTUnwrap(object["snapshot"] as? [String:Any]);snapshot["manifestHash"]=String(repeating:"c",count:64);object["snapshot"]=snapshot
        let altered=try JSONDecoder().decode(WorkResultAssessment.self,from:JSONSerialization.data(withJSONObject:object))
        do {_ = try await a.store.saveWorkResult(altered);XCTFail("Forged manifest admitted")} catch {}
    }
    func testImmutableReviewsAndBoundedAppendOnlyHistory() async throws {
        let f=try await fixture(),value=try await value(f);let first=try await f.store.saveWorkResult(value)
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(value)) as? [String:Any]);object["reason"]="Rewrite earlier verdict"
        let altered=try JSONDecoder().decode(WorkResultAssessment.self,from:JSONSerialization.data(withJSONObject:object))
        do {_ = try await f.store.saveWorkResult(altered);XCTFail("Owner history rewritten")} catch {}
        for _ in 1..<16 {_ = try await f.store.saveWorkResult(self.value(f))}
        do {_ = try await f.store.saveWorkResult(self.value(f));XCTFail("History cap ignored")} catch {}
        let rows=try await f.store.workResults();XCTAssertEqual(rows.count,16);XCTAssertTrue(rows.contains(first))
        let retried=try await f.store.saveWorkResult(value);XCTAssertEqual(retried,first)
    }
    func testRejectedInsertRetainsExactIdentityForSaveOnlyRetry() async throws {
        let f=try await fixture(),value=try await value(f)
        try sql(f,"CREATE TRIGGER reject_review BEFORE INSERT ON work_records WHEN NEW.kind='result-review' BEGIN SELECT RAISE(ABORT,'fixture'); END")
        do {_ = try await f.store.saveWorkResult(value);XCTFail("Rejected insert succeeded")} catch {}
        let empty=try await f.store.workResults();XCTAssertTrue(empty.isEmpty)
        try sql(f,"DROP TRIGGER reject_review")
        let saved=try await f.store.saveWorkResult(value);XCTAssertEqual(saved.id,value.id)
        let rows=try await f.store.workResults();XCTAssertEqual(rows,[saved])
    }
    func testCancelledFirstSaveDoesNotCreateReview() async throws {
        let f=try await fixture(),value=try await value(f)
        let job=Task {try await Task.sleep(for:.milliseconds(50));return try await f.store.saveWorkResult(value)};job.cancel()
        do {_ = try await job.value;XCTFail("Cancelled save committed")} catch {}
        let rows=try await f.store.workResults();XCTAssertTrue(rows.isEmpty)
    }
    func testReviewFieldBoundsAndControlCharactersAreEnforcedWithoutTruncation() async throws {
        let f=try await fixture(),snapshot=try await f.store.workResultSnapshot(f.attempt.id)
        for performed in ["  \n",String(repeating:"é",count:2049),"hidden\u{0}control"] {
            XCTAssertThrowsError(try WorkResultAssessment(snapshot:snapshot,verdict:.accepted,performed:performed,reason:"Reason",unresolved:"",nextStep:""))
        }
        XCTAssertThrowsError(try WorkResultAssessment(snapshot:snapshot,verdict:.needsChanges,performed:"Source review",reason:"Needs test",unresolved:"",nextStep:" \n"))
    }
    func testActualApplyAndRollbackChangeSavedReviewEvidenceWithoutAutomaticProjectRead() async throws {
        let f=try await fixture(realFolder:true),initial=try await value(f),service=WorkMutationService(root:f.root,project:f.project)
        let access=try WorkProjectAccess(project:f.project,url:URL(fileURLWithPath:f.project.folder))
        let apply=try await service.prepareApply(f.attempt.id,access:access),applied=try await service.perform(apply)
        XCTAssertEqual(applied.state,"applied")
        do {_ = try await f.store.saveWorkResult(initial);XCTFail("Apply not reflected")} catch {}
        let accepted=try await f.store.saveWorkResult(value(f,verdict:.accepted));XCTAssertTrue(accepted.snapshot.mutations.first!.summary.contains("applied"))
        let rollback=try await service.prepareRollback(applied.id,access:access),restored=try await service.perform(rollback);XCTAssertEqual(restored.state,"rolledBack")
        let current=try await f.store.workResultSnapshot(f.attempt.id);XCTAssertNotEqual(current,accepted.snapshot);XCTAssertEqual(current.mutations.count,2)
        let reopened=try await RoundtableStore(root:f.root,projectID:f.project.id).workResults();XCTAssertEqual(reopened,[accepted])
    }
}
