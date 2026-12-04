import XCTest
import Foundation
import Darwin
import CSQLite
@testable import BeanieKitCore

final class WorkMutationTests:XCTestCase {
    struct Fixture {let root:URL,folder:URL;let project:WorkspaceProject;let store:RoundtableStore;let task:ProjectWork;let attempt:WorkAttempt;var access:WorkProjectAccess {get throws {try WorkProjectAccess(project:project,url:folder)}}}
    func fixture() async throws -> Fixture {
        let root=URL(fileURLWithPath:NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("BeanieKit apply fixture "+UUID().uuidString)
        addTeardownBlock {try? FileManager.default.removeItem(at:root)}
        for name in Workspace.markers {let p=root.appendingPathComponent(name);try FileManager.default.createDirectory(at:p.deletingLastPathComponent(),withIntermediateDirectories:true);try Data("Inert workspace marker\n".utf8).write(to:p)}
        let folder=root.appendingPathComponent("Selected project café");try FileManager.default.createDirectory(at:folder.appendingPathComponent("Sub"),withIntermediateDirectories:true)
        let project=try WorkspaceProject(name:"Apply sample",goal:"Improve selected sample helpers",folder:folder.path),store=RoundtableStore(root:root,projectID:project.id,createProjectStorage:true);_ = try await store.list()
        var task=ProjectWork(profileID:project.profile.id);task.title="Coordinated change";task.outcome="Improve two helpers and add one";task.acceptance="Review source and rollback. Runtime unchecked.";task=try await store.saveProjectWork(task)
        _ = try await store.saveWorkCapabilities(WorkCapabilities(projectID:project.id))
        let files=try [WorkFile(id:"f1",path:"First.swift",base:"func first() -> Int {1}\r\n// café\r\n"),WorkFile(id:"f2",path:"Existing.txt",base:"version 1"),WorkFile(id:"f3",path:"Sub/New.swift",base:"",isNew:true),WorkFile(id:"f4",path:"Empty.txt",base:"")]
        for f in files where !f.isNew {try Data(f.base.utf8).write(to:folder.appendingPathComponent(f.path))}
        let name=folder.appendingPathComponent("First.swift").path;XCTAssertEqual(chmod(name,0o755),0)
        let attribute=Data("preserve metadata".utf8);XCTAssertEqual(attribute.withUnsafeBytes {setxattr(name,"com.beaniekit.fixture",$0.baseAddress,$0.count,0,0)},0)
        var attempt=try WorkAttempt(projectID:project.id,task:ProjectSourceWork(task),files:files,skills:[],behavior:WorkCapabilities(projectID:project.id).behavior,capabilitiesRevision:1,model:TeamModel(provider:.codex,model:"gpt-apply-fixture",source:"Fixed source only; no model call"))
        attempt=try await store.saveWorkAttempt(attempt)
        let response:[String:Any]=["version":1,"summary":"Coordinated sample changes","files":[["id":"f1","baseSHA256":files[0].hash,"edits":[["old":"{1}","new":"{2}"]]],["id":"f2","baseSHA256":files[1].hash,"edits":[["old":"version 1","new":"version 2"]]],["id":"f3","baseSHA256":files[2].hash,"content":"func combined() -> Int { first() + 2 }\n"]]]
        attempt.response=String(decoding:try JSONSerialization.data(withJSONObject:response),as:UTF8.self);attempt.tokens=80;attempt.state="proposed";attempt=try await store.saveWorkAttempt(attempt)
        attempt.state="staging";attempt=try await store.saveWorkAttempt(attempt);attempt.manifestHash=try WorkBundleFiles.stage(root:root,attempt:attempt);attempt.state="staged";attempt=try await store.saveWorkAttempt(attempt)
        return Fixture(root:root,folder:folder,project:project,store:store,task:task,attempt:attempt)
    }
    func original(_ f:Fixture,file:StaticString=#filePath,line:UInt=#line) throws {
        for slot in f.attempt.files {
            if slot.isNew {XCTAssertFalse(FileManager.default.fileExists(atPath:f.folder.appendingPathComponent(slot.path).path),file:file,line:line)}
            else {XCTAssertEqual(try Data(contentsOf:f.folder.appendingPathComponent(slot.path)),Data(slot.base.utf8),file:file,line:line)}
        }
    }
    func apply(_ f:Fixture,service:WorkMutationService?=nil) async throws -> WorkMutation {
        let service=service ?? WorkMutationService(root:f.root,project:f.project),review=try await service.prepareApply(f.attempt.id,access:f.access)
        let record=try await service.perform(review);XCTAssertEqual(record.state,"applied",record.message);return record
    }
    func sql(_ f:Fixture,_ value:String) {
        var db:OpaquePointer?;XCTAssertEqual(sqlite3_open(f.root.appendingPathComponent("local-data/project-contexts/"+f.project.id.uuidString+"/roundtable/sessions.sqlite").path,&db),SQLITE_OK);defer {sqlite3_close(db)}
        XCTAssertEqual(sqlite3_exec(db,value,nil,nil,nil),SQLITE_OK)
    }
    func testApplyBackupMetadataAndSeparateRollbackSurviveFreshService() async throws {
        let f=try await fixture(),service=WorkMutationService(root:f.root,project:f.project),review=try await service.prepareApply(f.attempt.id,access:f.access)
        XCTAssertEqual(review.record.plan.targets.map(\.path),["First.swift","Existing.txt","Sub/New.swift","Empty.txt"])
        XCTAssertFalse(FileManager.default.fileExists(atPath:f.folder.appendingPathComponent(".beaniekit-work").path));try original(f)
        let applied=try await service.perform(review);XCTAssertEqual(applied.state,"applied",applied.message)
        do {_ = try await service.perform(review);XCTFail("Replayed apply approval")} catch {}
        let reopened=WorkMutationService(root:f.root,project:f.project),history=try await reopened.history();XCTAssertEqual(history,[applied])
        let proof=try WorkMutationFiles.prepared(f.access,applied),job=try WorkMutationFiles.job(f.access,applied.id);defer {close(job)}
        let projectFD=try f.access.open();defer {close(projectFD)}
        for slot in applied.plan.targets where slot.operation != "none" {
            if slot.before != nil {XCTAssertEqual(try WorkMutationFiles.inspect(job,"backup-"+slot.id)?.1.hash,slot.baseHash)}
            let fd=try WorkMutationFiles.parent(projectFD,path:slot.path,device:applied.plan.root.device);defer {close(fd)}
            XCTAssertEqual(try WorkMutationFiles.inspect(fd,(slot.path as NSString).lastPathComponent)?.1.hash,slot.candidateHash)
            XCTAssertNotNil(proof.staged[slot.id])
        }
        let first=f.folder.appendingPathComponent("First.swift");var statValue=stat();XCTAssertEqual(stat(first.path,&statValue),0);XCTAssertEqual(statValue.st_mode & 0o777,0o755)
        let verified=try await reopened.verify(applied.id,access:f.access);XCTAssertTrue(verified.contains("metadata match"))
        var changedTask=f.task;changedTask.acceptance="Owner changed later criteria";_ = try await f.store.saveProjectWork(changedTask)
        let rollback=try await reopened.prepareRollback(applied.id,access:f.access);try originalUnchangedUntilRollback(f)
        let restored=try await reopened.perform(rollback);XCTAssertEqual(restored.state,"rolledBack",restored.message);try original(f)
        try WorkMutationFiles.verify(f.access,record:restored)
        XCTAssertTrue(FileManager.default.fileExists(atPath:f.folder.appendingPathComponent(restored.plan.folder+"/held-f3").path))
        let originalBackup=try WorkMutationFiles.inspect(job,"backup-f1");XCTAssertEqual(originalBackup?.0,Data(f.attempt.files[0].base.utf8))
        do {_ = try await reopened.perform(rollback);XCTFail("Replayed rollback")} catch {}
        let all=try await WorkMutationService(root:f.root,project:f.project).history();XCTAssertEqual(all.count,2)
    }
    private func originalUnchangedUntilRollback(_ f:Fixture) throws {XCTAssertEqual(try String(contentsOf:f.folder.appendingPathComponent("Existing.txt")),"version 2")}
    func testChangedOriginalTaskCandidateAndSameUUIDOtherFolderRefuse() async throws {
        let f=try await fixture(),service=WorkMutationService(root:f.root,project:f.project)
        let other=f.root.appendingPathComponent("Other project");try FileManager.default.createDirectory(at:other.appendingPathComponent("Sub"),withIntermediateDirectories:true)
        for file in f.attempt.files where !file.isNew {try Data(file.base.utf8).write(to:other.appendingPathComponent(file.path))}
        let forged=try WorkspaceProject(id:f.project.id,name:"Same ID wrong folder",goal:"No authority",folder:other.path),access=try WorkProjectAccess(project:forged,url:other)
        do {_ = try await service.prepareApply(f.attempt.id,access:access);XCTFail("Same UUID granted another folder")} catch {XCTAssertTrue(error.localizedDescription.contains("Folder access"))}
        let review=try await service.prepareApply(f.attempt.id,access:f.access)
        try Data("Owner edit".utf8).write(to:f.folder.appendingPathComponent("Existing.txt"))
        do {_ = try await service.perform(review);XCTFail("Stale original applied")} catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath:f.folder.appendingPathComponent(".beaniekit-work").path))
        try Data(f.attempt.files[1].base.utf8).write(to:f.folder.appendingPathComponent("Existing.txt"))
        let next=try await service.prepareApply(f.attempt.id,access:f.access);var task=f.task;task.acceptance="New criteria";_ = try await f.store.saveProjectWork(task)
        do {_ = try await service.perform(next);XCTFail("Stale task applied")} catch {}
        try original(f)
        let fresh=try await fixture(),freshService=WorkMutationService(root:fresh.root,project:fresh.project)
        let candidate=try await freshService.prepareApply(fresh.attempt.id,access:fresh.access)
        try Data("Tampered".utf8).write(to:fresh.root.appendingPathComponent(fresh.attempt.folder+"/candidate/First.swift"))
        do {_ = try await freshService.perform(candidate);XCTFail("Tampered candidate applied")} catch {}
        try original(fresh)
    }
    func testRollbackRejectsLaterEditsReplacementMissingNewFileAndDamagedBackups() async throws {
        for kind in ["edit","replacement","missing","backup"] {
            let f=try await fixture(),applied=try await apply(f),service=WorkMutationService(root:f.root,project:f.project)
            let path=f.folder.appendingPathComponent(kind=="missing" ? "Sub/New.swift":"Existing.txt")
            if kind=="edit" {try Data("Keep my edit".utf8).write(to:path)}
            if kind=="replacement" {let bytes=try Data(contentsOf:path);try FileManager.default.removeItem(at:path);try bytes.write(to:path)}
            if kind=="missing" {try FileManager.default.removeItem(at:path)}
            if kind=="backup" {try Data("Damaged".utf8).write(to:f.folder.appendingPathComponent(applied.plan.folder+"/backup-f1"))}
            let before=try? Data(contentsOf:path)
            do {_ = try await service.prepareRollback(applied.id,access:f.access);XCTFail("Conflicting rollback admitted: "+kind)} catch {}
            XCTAssertEqual(try? Data(contentsOf:path),before)
        }
    }
    func testRollbackReviewRechecksChangesBeforeDispatch() async throws {
        let f=try await fixture(),app=try await apply(f),service=WorkMutationService(root:f.root,project:f.project),review=try await service.prepareRollback(app.id,access:f.access)
        try Data("Owner edit after review".utf8).write(to:f.folder.appendingPathComponent("Existing.txt"))
        do {_ = try await service.perform(review);XCTFail("Changed reviewed rollback dispatched")} catch {}
        XCTAssertEqual(try String(contentsOf:f.folder.appendingPathComponent("Existing.txt")),"Owner edit after review")
    }
    func testMissingParentsLinksHardlinksAndBackupFolderCollisionRefuse() async throws {
        for kind in ["missingParent","symlink","hardlink","unknownBackup","linkedParent"] {
            let f=try await fixture(),service=WorkMutationService(root:f.root,project:f.project)
            if kind=="missingParent" {try FileManager.default.removeItem(at:f.folder.appendingPathComponent("Sub"))}
            if kind=="symlink" || kind=="hardlink" {
                let path=f.folder.appendingPathComponent("Existing.txt"),outside=f.root.appendingPathComponent("outside.txt");try FileManager.default.copyItem(at:path,to:outside);try FileManager.default.removeItem(at:path)
                if kind=="symlink" {try FileManager.default.createSymbolicLink(at:path,withDestinationURL:outside)} else {try FileManager.default.linkItem(at:outside,to:path)}
            }
            if kind=="linkedParent" {try FileManager.default.removeItem(at:f.folder.appendingPathComponent("Sub"));try FileManager.default.createSymbolicLink(at:f.folder.appendingPathComponent("Sub"),withDestinationURL:f.root)}
            if kind=="unknownBackup" {try FileManager.default.createDirectory(at:f.folder.appendingPathComponent(".beaniekit-work"),withIntermediateDirectories:false,attributes:[.posixPermissions:0o700]);try Data("Owner file".utf8).write(to:f.folder.appendingPathComponent(".beaniekit-work/mine"))}
            do {let review=try await service.prepareApply(f.attempt.id,access:f.access);let result=try await service.perform(review);XCTAssertEqual(result.state,"failed",kind+result.message)} catch {}
            XCTAssertFalse(FileManager.default.fileExists(atPath:f.folder.appendingPathComponent("Sub/New.swift").path))
            if kind=="unknownBackup" {XCTAssertFalse(FileManager.default.fileExists(atPath:f.folder.appendingPathComponent(".beaniekit-work/format.txt").path));try original(f)}
        }
    }
    func testInjectedApplyFailuresAtEveryFileBoundaryRetainBackupsAndAllowFreshRecovery() async throws {
        let events=["backup.f1","prepared","before.f1","moveIntent.f1","moved.f1","moveDone.f1","publishIntent.f1","published.f1","finished.f1","moved.f2","published.f2","before.f3","publishIntent.f3","published.f3","finished.f3","result"]
        for event in events {
            let f=try await fixture(),service=WorkMutationService(root:f.root,project:f.project,driver:WorkMutationDriver(hook:{name in if name==event {throw POSIXError(.ENOSPC)}}))
            let review=try await service.prepareApply(f.attempt.id,access:f.access),failed=try await service.perform(review)
            XCTAssertEqual(failed.state,"failed",event+failed.message)
            let reopened=WorkMutationService(root:f.root,project:f.project)
            if failed.preparedHash != nil {
                do {let recovery=try await reopened.prepareRollback(failed.id,access:f.access);let result=try await reopened.perform(recovery);XCTAssertEqual(result.state,"rolledBack",event+result.message)} catch {
                    // No touched slots before the first move is a truthful no-op.
                    XCTAssertTrue(error.localizedDescription.contains("No rollback is needed"),event+error.localizedDescription)
                }
            }
            try original(f)
        }
    }
    func testInjectedRollbackFailuresCanBeRecoveredWithAnotherFreshApproval() async throws {
        for event in ["prepared","moved.f1","publishIntent.f1","published.f1","finished.f1","moved.f2","published.f2","moved.f3","finished.f3","result"] {
            let f=try await fixture(),application=try await apply(f),service=WorkMutationService(root:f.root,project:f.project,driver:WorkMutationDriver(hook:{name in if name==event {throw POSIXError(.EIO)}}))
            let review=try await service.prepareRollback(application.id,access:f.access),failed=try await service.perform(review);XCTAssertEqual(failed.state,"failed",event+failed.message)
            let reopened=WorkMutationService(root:f.root,project:f.project)
            do {let recovery=try await reopened.prepareRollback(application.id,access:f.access),restored=try await reopened.perform(recovery);XCTAssertEqual(restored.state,"rolledBack",event+restored.message)} catch {XCTAssertTrue(error.localizedDescription.contains("No rollback is needed"),event+error.localizedDescription)}
            try original(f)
        }
    }
    func testConcurrentDestinationCreationIsNeverOverwritten() async throws {
        let f=try await fixture(),service=WorkMutationService(root:f.root,project:f.project,driver:WorkMutationDriver(hook:{event in if event=="moveDone.f1" {try Data("Concurrent owner file".utf8).write(to:f.folder.appendingPathComponent("First.swift"))}}))
        let review=try await service.prepareApply(f.attempt.id,access:f.access),failed=try await service.perform(review);XCTAssertEqual(failed.state,"failed",failed.message)
        XCTAssertEqual(try String(contentsOf:f.folder.appendingPathComponent("First.swift")),"Concurrent owner file")
        let fresh=WorkMutationService(root:f.root,project:f.project)
        do {_ = try await fresh.prepareRollback(failed.id,access:f.access);XCTFail("Conflicting new occupant replaced")} catch {}
        XCTAssertEqual(try String(contentsOf:f.folder.appendingPathComponent(failed.plan.folder+"/backup-f1")),f.attempt.files[0].base)
    }
    func testRejectedTerminalSaveRetainsExactOutcomeAndRetryDoesNotMutateFiles() async throws {
        let f=try await fixture(),service=WorkMutationService(root:f.root,project:f.project)
        let review=try await service.prepareApply(f.attempt.id,access:f.access)
        sql(f,"CREATE TRIGGER reject_apply_result BEFORE UPDATE ON work_records WHEN NEW.kind='mutation' AND json_extract(NEW.payload,'$.state')='applied' BEGIN SELECT RAISE(ABORT,'fixture terminal rejection'); END")
        do {_ = try await service.perform(review);XCTFail("Unsaved terminal result claimed saved")} catch {}
        let retainedHistory=try await service.history();let retained=try XCTUnwrap(retainedHistory.first);XCTAssertEqual(retained.state,"applied")
        let path=f.folder.appendingPathComponent("Existing.txt"),bytes=try Data(contentsOf:path)
        try Data("Owner later edit".utf8).write(to:path)
        sql(f,"DROP TRIGGER reject_apply_result");try await service.retryPersistence()
        let saved=try await f.store.workMutations();XCTAssertEqual(saved,[WorkMutation(plan:retained.plan,revision:retained.revision+1,state:retained.state,preparedHash:retained.preparedHash,receiptHash:retained.receiptHash,completed:retained.completed,message:retained.message,updatedAt:retained.updatedAt)])
        XCTAssertEqual(try String(contentsOf:path),"Owner later edit");XCTAssertNotEqual(bytes,try Data(contentsOf:path))
        do {_ = try await service.perform(review);XCTFail("Save retry restored approval")} catch {}
    }
}

extension WorkMutationTests {
    func testUnchangedInputDriftIsRefusedBeforeAndAfterReview() async throws {
        for after in [false,true] {
            let f=try await fixture(),service=WorkMutationService(root:f.root,project:f.project)
            let review=after ? try await service.prepareApply(f.attempt.id,access:f.access):nil
            try Data("Later dependency text".utf8).write(to:f.folder.appendingPathComponent("Empty.txt"))
            do {if let review {_ = try await service.perform(review)} else {_ = try await service.prepareApply(f.attempt.id,access:f.access)};XCTFail("Changed unchanged dependency accepted")} catch {}
            XCTAssertEqual(try String(contentsOf:f.folder.appendingPathComponent("First.swift")),f.attempt.files[0].base)
        }
    }
    func testStoppedCheckpointPersistsAfterTaskChangesAndUncertainCommitReconciles() async throws {
        let f=try await fixture(),service=WorkMutationService(root:f.root,project:f.project),review=try await service.prepareApply(f.attempt.id,access:f.access)
        sql(f,"CREATE TRIGGER reject_dispatch BEFORE UPDATE ON work_records WHEN NEW.kind='mutation' AND json_extract(NEW.payload,'$.state')='mutating' BEGIN SELECT RAISE(ABORT,'fixture dispatch rejection'); END")
        do {_ = try await service.perform(review);XCTFail("Rejected dispatch proceeded")} catch {}
        try original(f)
        let history=try await service.history(),stopped=try XCTUnwrap(history.first);XCTAssertEqual(stopped.state,"failed");XCTAssertTrue(stopped.message.contains("no project file mutation"))
        var changed=f.task;changed.acceptance="Changed while dispatch checkpoint was unsaved";_ = try await f.store.saveProjectWork(changed)
        sql(f,"DROP TRIGGER reject_dispatch");try await service.retryPersistence();try original(f)
        let saved=try await f.store.workMutations();XCTAssertEqual(saved.first?.state,"failed")
        let replay=try await f.store.saveWorkMutation(stopped);XCTAssertEqual(replay,saved.first)
        // Simulate a successfully committed dispatch checkpoint whose return was
        // lost: only stopped evidence may reconcile, never renewed dispatch.
        let fresh=try await fixture(),freshService=WorkMutationService(root:fresh.root,project:fresh.project),prepared=try await freshService.prepareApply(fresh.attempt.id,access:fresh.access)
        let initial=try await fresh.store.saveWorkMutation(prepared.record)
        let lease=try WorkMutationFiles.begin(fresh.access,plan:initial.plan);defer {withExtendedLifetime(lease) {}}
        var checkpoint=initial;checkpoint.preparedHash=try WorkMutationFiles.prepare(fresh.access,record:initial,attempt:fresh.attempt,application:nil,lease:lease);checkpoint.state="mutating"
        _ = try await fresh.store.saveWorkMutation(checkpoint)
        var failed=checkpoint;failed.state="failed";failed.message="No dispatch after uncertain checkpoint return"
        let reconciled=try await fresh.store.saveWorkMutation(failed);XCTAssertEqual(reconciled.state,"failed");XCTAssertEqual(reconciled.revision,3);try original(fresh)
    }
    func testRetainedOriginalDescriptorWritesAreConflictsNotHiddenByBackup() async throws {
        for after in [false,true] {
            let f=try await fixture(),path=f.folder.appendingPathComponent("First.swift")
            let fd=open(path.path,O_WRONLY);XCTAssertGreaterThanOrEqual(fd,0);defer {close(fd)}
            let writeLater:@Sendable()throws->Void={let data=Data("Later editor version".utf8);guard ftruncate(fd,0)==0,lseek(fd,0,SEEK_SET)==0 else {throw POSIXError(.EIO)};try data.withUnsafeBytes {raw in guard Darwin.write(fd,raw.baseAddress,raw.count)==raw.count,fsync(fd)==0 else {throw POSIXError(.EIO)}}}
            let service=WorkMutationService(root:f.root,project:f.project,driver:WorkMutationDriver(hook:{event in if !after && event=="moveDone.f1" {try writeLater()}}))
            let review=try await service.prepareApply(f.attempt.id,access:f.access),record=try await service.perform(review)
            if after {XCTAssertEqual(record.state,"applied",record.message);try writeLater()} else {XCTAssertEqual(record.state,"failed",record.message)}
            let fresh=WorkMutationService(root:f.root,project:f.project)
            do {_ = try await fresh.prepareRollback(record.id,access:f.access);XCTFail("Later held-original edit hidden")} catch {XCTAssertTrue(error.localizedDescription.contains("later edits"))}
            XCTAssertEqual(try String(contentsOf:f.folder.appendingPathComponent(record.plan.folder+"/held-f1")),"Later editor version")
            XCTAssertEqual(try String(contentsOf:f.folder.appendingPathComponent(record.plan.folder+"/backup-f1")),f.attempt.files[0].base)
        }
    }
    func testRealEmptyAndCustomDarwinACLAndCaseFoldedProtectedRoots() async throws {
        let f=try await fixture(),fd=open(f.folder.appendingPathComponent("Existing.txt").path,O_RDONLY);defer {close(fd)}
        let empty=try XCTUnwrap(acl_init(0));defer {acl_free(UnsafeMutableRawPointer(empty))};XCTAssertEqual(acl_set_fd(fd,empty),0);try WorkMutationFiles.noACL(fd)
        let environment=["PATH":"/usr/bin:/bin:/usr/sbin:/sbin"]
        let file=f.folder.appendingPathComponent("Existing.txt")
        let result=await ScriptRunner.run(ProcessRequest(executable:URL(fileURLWithPath:"/bin/chmod"),arguments:["+a","everyone allow read",file.path],directory:f.root,environment:environment));XCTAssertEqual(result.exitCode,0,result.output)
        XCTAssertThrowsError(try WorkMutationFiles.noACL(fd))
        let dir=f.folder.appendingPathComponent("Sub")
        let directory=await ScriptRunner.run(ProcessRequest(executable:URL(fileURLWithPath:"/bin/chmod"),arguments:["+a","everyone allow read",dir.path],directory:f.root,environment:environment));XCTAssertEqual(directory.exitCode,0,directory.output)
        let directoryFD=open(dir.path,O_RDONLY|O_DIRECTORY);defer {close(directoryFD)};XCTAssertThrowsError(try WorkMutationFiles.directoryIdentity(directoryFD))
        let fake=f.root.appendingPathComponent("Fake home"),protected=fake.appendingPathComponent(".codex")
        try FileManager.default.createDirectory(at:protected,withIntermediateDirectories:true)
        let mixed=fake.appendingPathComponent(".CODEX")
        var a=stat(),b=stat();XCTAssertEqual(stat(protected.path,&a),0);XCTAssertEqual(stat(mixed.path,&b),0);XCTAssertEqual(a.st_ino,b.st_ino)
        XCTAssertTrue(WorkProjectAccess.isProtected(mixed.path,home:fake.path));XCTAssertTrue(WorkProjectAccess.isProtected(mixed.appendingPathComponent("nested").path,home:fake.path))
        XCTAssertTrue(WorkProjectAccess.isProtected(fake.appendingPathComponent("LIBRARY").path,home:fake.path));XCTAssertFalse(WorkProjectAccess.isProtected(fake.appendingPathComponent("Projects/Website").path,home:fake.path))
    }
    func testAbruptProcessExitAtWriteBoundariesReopensWithoutEffectsReplayAndRecovers() async throws {
        let compileFixture=try await fixture(),repo=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        // Link the crash probe against the exact test build, including custom
        // scratch paths. A removed or stale historical cache is not evidence.
        let build=Bundle(for:WorkMutationTests.self).bundleURL.deletingLastPathComponent()
        let objects=try FileManager.default.contentsOfDirectory(at:build.appendingPathComponent("BeanieKitCore.build"),includingPropertiesForKeys:nil).filter {$0.pathExtension=="o"}.map(\.path)
        let binary=compileFixture.root.appendingPathComponent("CrashProbe")
        let environment=["PATH":"/usr/bin:/bin:/usr/sbin:/sbin","DEVELOPER_DIR":"/Applications/Xcode.app/Contents/Developer","CLANG_MODULE_CACHE_PATH":compileFixture.root.appendingPathComponent("ModuleCache").path]
        let args=["swiftc","-parse-as-library","-I",build.appendingPathComponent("Modules").path,"-Xcc","-fmodule-map-file="+repo.appendingPathComponent("Sources/CSQLite/module.modulemap").path,"-module-cache-path",compileFixture.root.appendingPathComponent("ModuleCache").path,repo.appendingPathComponent("tests/WorkMutationCrashProbe.swift").path]+objects+["-o",binary.path,"-lsqlite3"]
        let compilation=await ScriptRunner.run(ProcessRequest(executable:URL(fileURLWithPath:"/usr/bin/xcrun"),arguments:args,directory:repo,environment:environment,timeout:60,outputLimit:8192));XCTAssertEqual(compilation.status,.succeeded,compilation.displayText)
        guard compilation.status == .succeeded else {return}
        for event in ["prepared","moveIntent.f1","moved.f1","publishIntent.f1","published.f1","finished.f1","moved.f2","published.f3","result"] {
            let f=try await fixture();try JSONEncoder().encode(f.project).write(to:f.root.appendingPathComponent("probe-project.json"))
            let exit=await ScriptRunner.run(ProcessRequest(executable:binary,arguments:[f.root.path,"apply",f.attempt.id.uuidString,event],directory:f.root,environment:environment,timeout:15,outputLimit:4096));XCTAssertEqual(exit.exitCode,77,event+exit.displayText)
            let service=WorkMutationService(root:f.root,project:f.project),history=try await service.history(),record=try XCTUnwrap(history.first)
            XCTAssertTrue(["preparing","mutating"].contains(record.state));let before=try? Data(contentsOf:f.folder.appendingPathComponent("First.swift"));_ = try await service.history();XCTAssertEqual(try? Data(contentsOf:f.folder.appendingPathComponent("First.swift")),before)
            if record.preparedHash != nil {do {let review=try await service.prepareRollback(record.id,access:f.access),restored=try await service.perform(review);XCTAssertEqual(restored.state,"rolledBack",event+restored.message)} catch {XCTAssertTrue(error.localizedDescription.contains("No rollback is needed"),event+error.localizedDescription)}}
            try original(f)
        }
        // A process dies during rollback too; a second fresh review repairs only
        // physically proven gaps and leaves prior journals/backups untouched.
        let f=try await fixture(),application=try await apply(f);try JSONEncoder().encode(f.project).write(to:f.root.appendingPathComponent("probe-project.json"))
        let exit=await ScriptRunner.run(ProcessRequest(executable:binary,arguments:[f.root.path,"rollback",application.id.uuidString,"moved.f1"],directory:f.root,environment:environment,timeout:15));XCTAssertEqual(exit.exitCode,77,exit.displayText)
        let service=WorkMutationService(root:f.root,project:f.project),review=try await service.prepareRollback(application.id,access:f.access),restored=try await service.perform(review);XCTAssertEqual(restored.state,"rolledBack",restored.message);try original(f)
    }
}

private final class WorkMutationTestGate:@unchecked Sendable {
    let entered=DispatchSemaphore(value:0),released=DispatchSemaphore(value:0)
    func wait() throws {entered.signal();guard released.wait(timeout:.now()+10) == .success else {throw POSIXError(.ETIMEDOUT)}}
}
extension WorkMutationTests {
    func testCancellationInPublicationGapKeepsVersionsAndAllowsFreshRollback() async throws {
        let f=try await fixture(),gate=WorkMutationTestGate(),service=WorkMutationService(root:f.root,project:f.project,driver:WorkMutationDriver(hook:{event in if event=="moveDone.f1" {try gate.wait()}})),review=try await service.prepareApply(f.attempt.id,access:f.access)
        let run=Task {try await service.perform(review)}
        let entered=await Task.detached {gate.entered.wait(timeout:.now()+5) == .success}.value;XCTAssertTrue(entered)
        run.cancel();gate.released.signal();let stopped=try await run.value
        XCTAssertEqual(stopped.state,"cancelled",stopped.message);XCTAssertTrue(stopped.completed.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath:f.folder.appendingPathComponent("First.swift").path))
        let fresh=WorkMutationService(root:f.root,project:f.project),recovery=try await fresh.prepareRollback(stopped.id,access:f.access),restored=try await fresh.perform(recovery)
        XCTAssertEqual(restored.state,"rolledBack",restored.message);try original(f)
    }
    func testPhysicalRootLockSerializesDifferentProjectIdentities() async throws {
        let f=try await fixture(),access=try f.access
        let review=try await WorkMutationService(root:f.root,project:f.project).prepareApply(f.attempt.id,access:access)
        let first=try WorkMutationFiles.begin(access,plan:review.record.plan);defer {withExtendedLifetime(first) {}}
        let alias=try WorkspaceProject(name:"Another profile same folder",goal:"Same real directory",folder:f.folder.path)
        let aliasAccess=try WorkProjectAccess(project:alias,url:f.folder);XCTAssertEqual(aliasAccess.identity,access.identity)
        var plan=review.record.plan
        plan=WorkMutationPlan(version:1,id:UUID(),projectID:alias.id,attemptID:plan.attemptID,attemptRevision:plan.attemptRevision,taskID:plan.taskID,taskRevision:plan.taskRevision,scopeVersion:plan.scopeVersion,manifestHash:plan.manifestHash,direction:"apply",applyID:nil,root:plan.root,targets:plan.targets,related:[])
        XCTAssertThrowsError(try WorkMutationFiles.begin(aliasAccess,plan:plan)) {error in XCTAssertTrue(error.localizedDescription.contains("Another Work mutation"))}
        try original(f)
    }
    func testReservedCaseAliasesAndMovedParentAreRefused() async throws {
        let f=try await fixture(),root=try f.access.open();defer {close(root)}
        try FileManager.default.createDirectory(at:f.folder.appendingPathComponent("local-config"),withIntermediateDirectories:true)
        for path in ["local-config/test.json","LOCAL-CONFIG/test.json","Local-Data/file.swift"] {XCTAssertThrowsError(try WorkMutationFiles.parent(root,path:path,device:f.access.identity.device))}
        for parent in ["Child/LOCAL-DATA","Preview.APP/Contents/Resources","Child/Assets.BUNDLE","Child/Core.FRAMEWORK","Child/.CLAUDE"] {
            let directory=f.folder.appendingPathComponent(parent);try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            let source=directory.appendingPathComponent("code.swift");try Data("Keep nested owner file".utf8).write(to:source)
            XCTAssertThrowsError(try WorkMutationFiles.parent(root,path:parent+"/code.swift",device:f.access.identity.device))
            XCTAssertEqual(try String(contentsOf:source),"Keep nested owner file")
        }
        for part in [".GIT",".CODEX","LOCAL-CONFIG","Preview.APP"] {XCTAssertTrue(WorkProjectAccess.isProtected(f.folder.appendingPathComponent(part).path,home:f.root.path))}
        let service=WorkMutationService(root:f.root,project:f.project,driver:WorkMutationDriver(hook:{event in
            if event=="publishIntent.f3" {try FileManager.default.moveItem(at:f.folder.appendingPathComponent("Sub"),to:f.folder.appendingPathComponent("Old sub"));try FileManager.default.createDirectory(at:f.folder.appendingPathComponent("Sub"),withIntermediateDirectories:false)}
        }))
        let review=try await service.prepareApply(f.attempt.id,access:f.access),failed=try await service.perform(review);XCTAssertEqual(failed.state,"failed",failed.message)
        XCTAssertFalse(FileManager.default.fileExists(atPath:f.folder.appendingPathComponent("Sub/New.swift").path));XCTAssertFalse(FileManager.default.fileExists(atPath:f.folder.appendingPathComponent("Old sub/New.swift").path))
    }
}
