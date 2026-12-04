import XCTest
import Foundation
import CSQLite
@testable import BeanieKitCore

private actor MultiFixtureClient:WorkGenerating {
    private(set) var calls=0
    var delay:Bool
    init(delay:Bool=false) {self.delay=delay}
    func count()->Int {calls}
    func generate(_ review:WorkRunReview,deadline:ExecutionDeadline) async throws -> TeamTurnReply {
        calls+=1;if delay {try await Task.sleep(for:.seconds(30))}
        let files:[[String:Any]]=review.attempt.files.map {file in
            if file.isNew {return ["id":file.id,"baseSHA256":file.hash,"content":"public func combined() -> Int { first() + second() }\n"]}
            let old=file.base.contains("{1}") ? "{1}" : file.base.contains("return 1;") ? "return 1;" : "version 1"
            let next=old.replacingOccurrences(of:"1",with:"2")
            return ["id":file.id,"baseSHA256":file.hash,"edits":[["old":old,"new":next]]]
        }
        let data=try JSONSerialization.data(withJSONObject:["version":1,"summary":"Coordinated fixture change","files":files])
        return TeamTurnReply(text:String(decoding:data,as:UTF8.self),reportedModel:review.attempt.model.model,tokens:80)
    }
}
private struct NeverWorkChecker:WorkChecking {
    func check(root:URL,attempt:WorkAttempt,record:WorkCheck,deadline:ExecutionDeadline) async throws -> String {fatalError("Stale/unapproved checks must never dispatch")}
}
final class MultiFileWorkTests:XCTestCase {
    private struct Fixture {let root:URL;let project:WorkspaceProject;let store:RoundtableStore;let task:ProjectWork;let selections:[WorkSelection];let client:MultiFixtureClient;let service:MultiFileService}
    private func fixture(cpp:Bool=false,new:Bool=true,delay:Bool=false) async throws -> Fixture {
        let root=URL(fileURLWithPath:NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Multi work café "+UUID().uuidString)
        let repo=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sourceNames=Set(Workspace.markers+WorkBuildContract.sources+["skills/multi-file-implementation/SKILL.md","skills/build-evidence-review/SKILL.md"])
        for name in sourceNames {let p=root.appendingPathComponent(name);try FileManager.default.createDirectory(at:p.deletingLastPathComponent(),withIntermediateDirectories:true);try FileManager.default.copyItem(at:repo.appendingPathComponent(name),to:p)}
        addTeardownBlock {try? FileManager.default.removeItem(at:root)}
        let folder=root.appendingPathComponent("external sample");try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let project=try WorkspaceProject(name:"External sample",goal:"A coherent change across source files",folder:folder.path)
        let store=RoundtableStore(root:root,projectID:project.id,createProjectStorage:true);_ = try await store.list()
        var task=ProjectWork(profileID:project.profile.id);task.title="Same task";task.outcome="Coordinate two helpers";task.acceptance="Build the exact snapshot; separately inspect runtime behavior";task.notes="PRIVATE_OWNER_NOTES"
        task=try await store.saveProjectWork(task)
        var caps=WorkCapabilities(projectID:project.id);caps.skills=[try WorkSkill.bundled(root:root,id:"multi-file-implementation"),try WorkSkill.bundled(root:root,id:"build-evidence-review")];caps.plugins=WorkPlugin.allCases
        _ = try await store.saveWorkCapabilities(caps)
        let names=cpp ? ["Counter.CPP","Counter.HPP"]:["First.SWIFT","Second.swift"]
        let bytes=cpp ? ["#include \"Counter.HPP\"\nint count() {return 1;}\n","#pragma once\nint count(); // version 1\n"]:["import SwiftUI\r\nfunc first() -> Int {1}\r\nstruct Example: View {var body: some View {Text(\"Example\")}}\r\n","func second() -> Int {1}"]
        var selections:[WorkSelection]=[]
        for (index,name) in names.enumerated() {let file=folder.appendingPathComponent(name);try Data(bytes[index].utf8).write(to:file);selections.append(try WorkSelection(project:project,url:file,id:"f"+String(index+1)))}
        if new && !cpp {selections.append(try WorkSelection(project:project,newPath:"Components/Combined.swift",id:"f3"))}
        let client=MultiFixtureClient(delay:delay),service=MultiFileService(root:root,project:project,generator:client)
        return Fixture(root:root,project:project,store:store,task:task,selections:selections,client:client,service:service)
    }
    private let model=TeamModel(provider:.codex,model:"gpt-multifile-fixture",source:"Fixed offline reply")
    private func proposal(_ f:Fixture) async throws -> WorkAttempt {
        let review=try await f.service.prepare(task:f.task,selections:f.selections,skillIDs:["multi-file-implementation"],model:model,executable:"/usr/bin/false")
        XCTAssertTrue(review.prompt.contains("Coordinate two helpers"));XCTAssertTrue(review.prompt.contains("REVIEWED SKILL"));XCTAssertFalse(review.prompt.contains("PRIVATE_OWNER_NOTES"));XCTAssertFalse(review.prompt.contains(f.project.folder))
        let job=try await f.service.generate(review)
        do {_ = try await f.service.generate(review);XCTFail("Replayed inference")} catch {}
        XCTAssertEqual(job.state,"proposed");return job
    }
    private func staged(_ f:Fixture) async throws -> WorkAttempt {
        let job=try await proposal(f),review=try await f.service.prepareStage(job.id,selections:f.selections)
        let result=try await f.service.stage(review);XCTAssertEqual(result.state,"staged",result.message)
        do {_ = try await f.service.stage(review);XCTFail("Replayed staging")} catch {}
        try WorkBundleFiles.verify(root:f.root,attempt:result);return result
    }
    func testExactMultiFileProposalStageAndFreshServiceReopenPreserveOriginals() async throws {
        let f=try await fixture(),job=try await staged(f)
        let material=try WorkBundleFiles.material(job)
        XCTAssertEqual(String(decoding:material.files["candidate/First.SWIFT"]!,as:UTF8.self),job.files[0].base.replacingOccurrences(of:"{1}",with:"{2}"))
        XCTAssertEqual(String(decoding:material.files["candidate/Second.swift"]!,as:UTF8.self),"func second() -> Int {2}")
        for selection in f.selections where !selection.file.isNew {XCTAssertEqual(try String(contentsOf:URL(fileURLWithPath:f.project.folder).appendingPathComponent(selection.file.path)),selection.file.base)}
        XCTAssertFalse(FileManager.default.fileExists(atPath:URL(fileURLWithPath:f.project.folder).appendingPathComponent("Components/Combined.swift").path))
        let reopened=MultiFileService(root:f.root,project:f.project,generator:f.client,checker:NeverWorkChecker())
        let history=try await reopened.history();XCTAssertEqual(history.attempts.first,job);XCTAssertEqual(history.checks,[])
        let calls=await f.client.count();XCTAssertEqual(calls,1)
    }
    func testActualSwiftMultiFileLibraryBuildAndReceiptTamperRefusal() async throws {
        let f=try await fixture(),job=try await staged(f)
        let review=try await f.service.prepareCheck(job.id,plugin:.swiftLibrary)
        let built=try await f.service.check(review)
        let diagnostic=(try? WorkCheckFiles.log(root:f.root,id:built.id)) ?? "No log"
        XCTAssertEqual(built.state,"built",built.message+" · "+diagnostic)
        try WorkCheckFiles.verify(root:f.root,attempt:job,record:built)
        do {_ = try await f.service.check(review);XCTFail("Replayed build")} catch {}
        let saved=try await RoundtableStore(root:f.root,projectID:f.project.id).workChecks();XCTAssertEqual(saved.first,built)
        let folder=f.root.appendingPathComponent("local-data/work-checks/"+built.id.uuidString),receiptURL=folder.appendingPathComponent("receipt.json"),original=try Data(contentsOf:receiptURL)
        let object=try XCTUnwrap(JSONSerialization.jsonObject(with:original) as? [String:Any]),hashes=try XCTUnwrap(object["files"] as? [String:String])
        for name in ["build.log","compile-result.json","compile.sb","compiler-scratch.txt","invocation.json","SourcePreview.app/Contents/MacOS/Candidate.dylib"] {
            var changed=object,newHashes=hashes;newHashes[name]=nil;changed["files"]=newHashes
            let raw=try JSONSerialization.data(withJSONObject:changed,options:[.sortedKeys]);try raw.write(to:receiptURL)
            var corrupted=built;corrupted.receiptHash=UIWorkerContract.hash(raw)
            XCTAssertThrowsError(try WorkCheckFiles.verify(root:f.root,attempt:job,record:corrupted),name)
        }
        try original.write(to:receiptURL);try WorkCheckFiles.verify(root:f.root,attempt:job,record:built)
        var task=f.task;task.acceptance="Changed owner criteria";_ = try await f.store.saveProjectWork(task)
        let message=try await f.service.verify(built.id);XCTAssertTrue(message.contains("Historical"))
        do {_ = try await f.service.prepareCheck(job.id,plugin:.swiftLibrary);XCTFail("Old criteria dispatched new build")} catch {}
    }
    func testActualCppSelectedHeaderBuild() async throws {
        let f=try await fixture(cpp:true,new:false),job=try await staged(f),review=try await f.service.prepareCheck(job.id,plugin:.cppLibrary)
        let built=try await f.service.check(review)
        XCTAssertEqual(built.state,"built",built.message+" · "+((try? WorkCheckFiles.log(root:f.root,id:built.id)) ?? "No log"))
        try WorkCheckFiles.verify(root:f.root,attempt:job,record:built)
    }
    private func sql(_ f:Fixture,_ query:String) throws {
        var db:OpaquePointer?;let path=f.root.appendingPathComponent("local-data/project-contexts/"+f.project.id.uuidString+"/roundtable/sessions.sqlite").path
        XCTAssertEqual(sqlite3_open(path,&db),SQLITE_OK);defer {sqlite3_close(db)}
        XCTAssertEqual(sqlite3_exec(db,query,nil,nil,nil),SQLITE_OK)
    }
    func testFailedTerminalSaveHistoryPreservesExactProposalAndRetryDoesNotGenerate() async throws {
        let f=try await fixture()
        let review=try await f.service.prepare(task:f.task,selections:f.selections,skillIDs:[],model:model,executable:"/usr/bin/false")
        // Initialize this additive table without dispatching a model.
        try sql(f,"CREATE TRIGGER reject_terminal BEFORE UPDATE ON work_records WHEN NEW.kind='attempt' BEGIN SELECT RAISE(ABORT,'fixture'); END")
        do {_ = try await f.service.generate(review);XCTFail("Unsaved result accepted")} catch {}
        let memory=try await f.service.history();let retained=try XCTUnwrap(memory.attempts.first)
        XCTAssertEqual(retained.state,"proposed");XCTAssertFalse(retained.response.isEmpty)
        try sql(f,"DROP TRIGGER reject_terminal");try await f.service.retryPersistence()
        let saved=try await f.store.workAttempts();XCTAssertEqual(saved.first?.id,retained.id);XCTAssertEqual(saved.first?.response,retained.response);XCTAssertEqual(saved.first?.state,"proposed")
        let count=await f.client.count();XCTAssertEqual(count,1)
    }
    func testUnsavedStagedAndBuiltResultsSurviveHistoryAndSaveOnlyRetry() async throws {
        let f=try await fixture(),proposed=try await proposal(f)
        let stage=try await f.service.prepareStage(proposed.id,selections:f.selections)
        try sql(f,"CREATE TRIGGER reject_stage BEFORE UPDATE ON work_records WHEN NEW.kind='attempt' AND json_extract(NEW.payload,'$.state')='staged' BEGIN SELECT RAISE(ABORT,'fixture'); END")
        do {_ = try await f.service.stage(stage);XCTFail("Staged save failure missed")} catch {}
        let retained=try await f.service.history();let staged=try XCTUnwrap(retained.attempts.first)
        XCTAssertEqual(staged.state,"staged");try WorkBundleFiles.verify(root:f.root,attempt:staged)
        let manifest=try Data(contentsOf:f.root.appendingPathComponent(staged.folder+"/manifest.json"))
        try sql(f,"DROP TRIGGER reject_stage");try await f.service.retryPersistence()
        let saved=try await f.store.workAttempts().first!;XCTAssertEqual(saved.manifestHash,staged.manifestHash)
        XCTAssertEqual(try Data(contentsOf:f.root.appendingPathComponent(saved.folder+"/manifest.json")),manifest)
        let review=try await f.service.prepareCheck(saved.id,plugin:.swiftLibrary)
        try sql(f,"CREATE TRIGGER reject_build BEFORE UPDATE ON work_records WHEN NEW.kind='check' AND json_extract(NEW.payload,'$.state')='built' BEGIN SELECT RAISE(ABORT,'fixture'); END")
        do {_ = try await f.service.check(review);XCTFail("Built save failure missed")} catch {}
        let terminal=try await f.service.history();let built=try XCTUnwrap(terminal.checks.first)
        XCTAssertEqual(built.state,"built",built.message);try WorkCheckFiles.verify(root:f.root,attempt:saved,record:built)
        let receiptURL=f.root.appendingPathComponent("local-data/work-checks/"+built.id.uuidString+"/receipt.json"),receipt=try Data(contentsOf:receiptURL)
        try sql(f,"DROP TRIGGER reject_build");try await f.service.retryPersistence()
        let checks=try await f.store.workChecks();XCTAssertEqual(checks.first?.receiptHash,built.receiptHash)
        XCTAssertEqual(try Data(contentsOf:receiptURL),receipt)
        let count=await f.client.count();XCTAssertEqual(count,1)
    }
    func testActualCppOutsideHeaderReadRefusedAndConstructorNeverRuns() async throws {
        let f=try await fixture(cpp:true,new:false),folder=URL(fileURLWithPath:f.project.folder)
        let secret=f.root.appendingPathComponent("outside-secret.hpp")
        try Data("#error PRIVATE_CANARY_MUST_NOT_BE_READ\n".utf8).write(to:secret)
        let path=folder.appendingPathComponent("Counter.CPP")
        try Data(("#include \""+secret.path+"\"\nint count() {return 1;}\n").utf8).write(to:path)
        let selections=[try WorkSelection(project:f.project,url:path,id:"f1"),f.selections[1]]
        let negative=Fixture(root:f.root,project:f.project,store:f.store,task:f.task,selections:selections,client:f.client,service:f.service)
        let staged=try await staged(negative),review=try await f.service.prepareCheck(staged.id,plugin:.cppLibrary),failed=try await f.service.check(review)
        XCTAssertEqual(failed.state,"failed");let log=try WorkCheckFiles.log(root:f.root,id:failed.id)
        XCTAssertFalse(log.contains("#error PRIVATE_CANARY"));XCTAssertFalse(FileManager.default.fileExists(atPath:f.root.appendingPathComponent("local-data/work-checks/"+failed.id.uuidString+"/receipt.json").path))
        let clean=try await fixture(cpp:true,new:false),canary=clean.root.appendingPathComponent("runtime-canary")
        let code="#include <fcntl.h>\n#include <unistd.h>\n__attribute__((constructor)) static void marker(){int f=open(\""+canary.path+"\",O_WRONLY|O_CREAT,0600);if(f>=0){write(f,\"x\",1);close(f);}}\nint count(){return 1;}\n"
        let unit=URL(fileURLWithPath:clean.project.folder).appendingPathComponent("Counter.CPP");try Data(code.utf8).write(to:unit)
        let selected=[try WorkSelection(project:clean.project,url:unit,id:"f1"),clean.selections[1]]
        let sample=Fixture(root:clean.root,project:clean.project,store:clean.store,task:clean.task,selections:selected,client:clean.client,service:clean.service)
        let candidate=try await self.staged(sample),approved=try await clean.service.prepareCheck(candidate.id,plugin:.cppLibrary),built=try await clean.service.check(approved)
        XCTAssertEqual(built.state,"built",built.message+" · "+((try? WorkCheckFiles.log(root:clean.root,id:built.id)) ?? "No log"));XCTAssertFalse(FileManager.default.fileExists(atPath:canary.path))
        let profile=clean.root.appendingPathComponent("local-data/work-checks/"+built.id.uuidString+"/compile.sb")
        let blocked=await ScriptRunner.run(ProcessRequest(executable:URL(fileURLWithPath:"/usr/bin/sandbox-exec"),arguments:["-f",profile.path,"/bin/sh","-c","exit 0"],directory:clean.root,environment:["PATH":"/usr/bin:/bin"],timeout:5,outputLimit:4096,isolatedProcessGroup:true))
        XCTAssertNotEqual(blocked.status,.succeeded)
    }

    func testChangedTaskAndCapabilitiesRefuseDispatchOrStagingTransaction() async throws {
        let f=try await fixture(),review=try await f.service.prepare(task:f.task,selections:f.selections,skillIDs:[],model:model,executable:"/usr/bin/false")
        var caps=try await f.store.workCapabilities();caps.behavior="Owner changed behavior";_ = try await f.store.saveWorkCapabilities(caps)
        do {_ = try await f.service.generate(review);XCTFail("Changed capabilities dispatched")} catch {}
        let count=await f.client.count();XCTAssertEqual(count,0)
        let job=try await proposal(f)
        var task=f.task;task.outcome="Different outcome";_ = try await f.store.saveProjectWork(task)
        var stale=job;stale.state="staging"
        do {_ = try await f.store.saveWorkAttempt(stale);XCTFail("Stale staging checkpoint committed")} catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath:f.root.appendingPathComponent(job.folder).path))
    }
    func testWrongProjectAndChangedOriginalRefuseBeforeInference() async throws {
        let a=try await fixture(),b=try await fixture()
        do {_ = try await b.service.prepare(task:b.task,selections:a.selections,skillIDs:[],model:model,executable:"/usr/bin/false");XCTFail("Other project selections accepted")} catch {}
        let review=try await a.service.prepare(task:a.task,selections:a.selections,skillIDs:[],model:model,executable:"/usr/bin/false")
        try Data("changed".utf8).write(to:URL(fileURLWithPath:a.project.folder).appendingPathComponent(a.selections[0].file.path))
        do {_ = try await a.service.generate(review);XCTFail("Changed original accepted")} catch {}
        let count=await a.client.count(),other=await b.client.count();XCTAssertEqual(count,0);XCTAssertEqual(other,0)
        let attempts=try await a.store.workAttempts();XCTAssertTrue(attempts.isEmpty)
    }
    func testPathsEmptyFilesLinksAndCollisions() async throws {
        let f=try await fixture()
        for path in ["../escape.swift","/absolute.swift","a/../b.swift","a/.env.json","x\\a.swift"] {XCTAssertThrowsError(try WorkSelection(project:f.project,newPath:path,id:"f1"))}
        for paths in [["Part.swift","Part.swift/Child.swift"],["Part.swift","part.SWIFT/Child.swift"],["Same.swift","same.SWIFT"]] {
            let files=try paths.enumerated().map {try WorkFile(id:"f"+String($0.offset+1),path:$0.element,base:"",isNew:true)}
            XCTAssertThrowsError(try MultiFileContract.validate(files))
        }
        let file=URL(fileURLWithPath:f.project.folder).appendingPathComponent("Empty.swift");try Data().write(to:file)
        let selection=try WorkSelection(project:f.project,url:file,id:"f1");XCTAssertEqual(selection.file.base,"");try selection.recheck()
        let link=URL(fileURLWithPath:f.project.folder).appendingPathComponent("Linked.swift");try FileManager.default.createSymbolicLink(at:link,withDestinationURL:file)
        XCTAssertThrowsError(try WorkSelection(project:f.project,url:link,id:"f1"))
        let hard=URL(fileURLWithPath:f.project.folder).appendingPathComponent("Hard.swift");try FileManager.default.linkItem(at:file,to:hard)
        XCTAssertThrowsError(try WorkSelection(project:f.project,url:hard,id:"f1"))
    }
    func testStrictProposalRefusesUnknownIdsDuplicateFieldsAndPartialNewSlots() throws {
        let file=try WorkFile(id:"f1",path:"File.swift",base:"let a = 1\r\n"),fresh=try WorkFile(id:"f2",path:"New.swift",base:"",isNew:true)
        let good:[String:Any]=["version":1,"summary":"Small change","files":[["id":"f1","baseSHA256":file.hash,"edits":[["old":"1","new":"2"]]]]]
        let raw=try JSONSerialization.data(withJSONObject:good)
        XCTAssertThrowsError(try MultiFileProposal.decode(String(decoding:raw,as:UTF8.self),files:[file,fresh]))
        XCTAssertThrowsError(try MultiFileProposal.decode("{\"version\":1,\"version\":1}",files:[file]))
        XCTAssertThrowsError(try MultiFileProposal.decode("{\"version\":true,\"summary\":\"x\",\"files\":[]}",files:[file]))
        let parsed=try MultiFileProposal.decode(String(decoding:raw,as:UTF8.self),files:[file]);XCTAssertEqual(parsed.candidates["f1"],"let a = 2\r\n")
    }
    func testCancellationPersistsAndReopenNeverResumes() async throws {
        let f=try await fixture(delay:true),review=try await f.service.prepare(task:f.task,selections:f.selections,skillIDs:[],model:model,executable:"/usr/bin/false")
        let action=Task {try await f.service.generate(review)}
        while await f.client.count()==0 {try await Task.sleep(for:.milliseconds(5))}
        action.cancel();let result=try await action.value;XCTAssertEqual(result.state,"cancelled")
        let history=try await MultiFileService(root:f.root,project:f.project,generator:f.client).history();XCTAssertEqual(history.attempts.first?.state,"cancelled")
        let count=await f.client.count();XCTAssertEqual(count,1)
    }
}
