import XCTest
import Foundation
import CSQLite
@testable import BeanieKitCore

private actor ProjectPatchClient: SourcePatchGenerating {
    private(set) var calls=0
    func generate(_ review: SourcePatchReview,deadline:ExecutionDeadline) async throws -> TeamTurnReply {
        calls+=1
        let reply=try JSONSerialization.data(withJSONObject:["version":1,"baseSHA256":review.job.baseHash,"summary":"A reviewed fixture change","edits":[["old":"Good ideas","new":"Better ideas"]]])
        return TeamTurnReply(text:String(decoding:reply,as:UTF8.self),reportedModel:"gpt-project-fixture",tokens:40)
    }
}
final class WorkspaceProjectTests: XCTestCase {
    private func root() throws -> URL {
        let root=URL(fileURLWithPath:NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("workspace-project-"+UUID().uuidString)
        for name in Workspace.markers {let p=root.appendingPathComponent(name);try FileManager.default.createDirectory(at:p.deletingLastPathComponent(),withIntermediateDirectories:true);try Data("fixed fixture".utf8).write(to:p)}
        addTeardownBlock {try? FileManager.default.removeItem(at:root)};return root
    }
    private func project(_ name:String="Same name") throws -> WorkspaceProject {try WorkspaceProject(name:name,goal:"Build a useful external project",folder:"/explicitly-selected-fixture-folder")}
    private func initialized(_ root:URL,_ project:WorkspaceProject) async throws -> RoundtableStore {
        let store=RoundtableStore(root:root,projectID:project.id,createProjectStorage:true);_ = try await store.list();return RoundtableStore(root:root,projectID:project.id)
    }
    func testMetadataIsBoundedAndFolderIsNeverSharedOrRead() throws {
        let p=try project();XCTAssertEqual(p.profile.title,"Same name");XCTAssertTrue(p.profile.id.hasPrefix("project-"))
        XCTAssertFalse(p.planningQuestion.contains(p.folder));XCTAssertFalse(p.sourceTask.contains(p.folder))
        for path in ["relative","/a/../b","/a\u{0}b"] {XCTAssertThrowsError(try WorkspaceProject(name:"P",goal:"G",folder:path))}
        let chosen=try WorkspaceProject(name:"Temporary sample",goal:"G",folder:"/private/tmp/selected sample")
        XCTAssertEqual(chosen.folder,"/private/tmp/selected sample")
        var catalog=WorkspaceProjectCatalog();let same=try project();catalog.projects=[p,same]
        XCTAssertEqual(catalog.displayName(for:p),"Same name · Project 1")
        XCTAssertEqual(catalog.displayName(for:same),"Same name · Project 2")
        XCTAssertThrowsError(try WorkspaceProject(name:"\n",goal:"G",folder:"/x"))
        XCTAssertThrowsError(try WorkspaceProject(name:String(repeating:"a",count:97),goal:"G",folder:"/x"))
    }
    func testRegistryCASSelectedProjectAndLegacyRowsSurviveReopen() async throws {
        let root=try root(),store=RoundtableStore(root:root),p=try project()
        var session=RoundtableSession();session.title="Earlier history";let legacy=try await store.save(session)
        var catalog=try await store.projectCatalog();XCTAssertEqual(catalog.revision,0)
        catalog.projects=[p];catalog.selectedID=p.id;let saved=try await store.saveProjectCatalog(catalog)
        do {_ = try await store.saveProjectCatalog(catalog);XCTFail("Stale registry saved")} catch {}
        let reopened=RoundtableStore(root:root)
        let actual=try await reopened.projectCatalog(),loaded=try await reopened.load(legacy.id)
        XCTAssertEqual(actual,saved);XCTAssertEqual(loaded,legacy)
        var changed=saved;changed.projects=[];changed.selectedID=nil
        do {_ = try await store.saveProjectCatalog(changed);XCTFail("Existing identity removed")} catch {}
    }
    func testTwoNamespacesKeepSessionsMemoryAndWorkSeparate() async throws {
        let root=try root(),a=try project(),b=try project()
        let sa=try await initialized(root,a),sb=try await initialized(root,b)
        var session=RoundtableSession();session.title="Same title";session.notes="A only"
        let av=try await sa.save(session);session.id=UUID();session.notes="B only";let bv=try await sb.save(session)
        var ma=ProjectMemory(profileID:a.profile.id);ma.goals="Private A"
        _ = try await sa.saveProjectMemory(ma)
        let missing=try await sb.projectMemory(a.profile.id);XCTAssertNil(missing)
        var work=ProjectWork(profileID:a.profile.id);work.title="Work A";work.outcome="Outcome";work.acceptance="Owner checks"
        let wa=try await sa.saveProjectWork(work)
        let absent=try await sb.projectWork(wa.id);XCTAssertNil(absent)
        do {_ = try await sb.load(av.id);XCTFail("Cross-project session opened")} catch {}
        let idsA=try await RoundtableStore(root:root,projectID:a.id).list().map(\.id)
        let idsB=try await RoundtableStore(root:root,projectID:b.id).list().map(\.id)
        let earlier=try await RoundtableStore(root:root).list()
        XCTAssertEqual(idsA,[av.id]);XCTAssertEqual(idsB,[bv.id]);XCTAssertTrue(earlier.isEmpty)
    }
    func testMissingAndSwappedStorageRefuseWithoutReplacement() async throws {
        let root=try root(),a=try project(),b=try project()
        do {_ = try await RoundtableStore(root:root,projectID:a.id).list();XCTFail("Missing DB replaced")} catch {}
        _ = try await initialized(root,a);_ = try await initialized(root,b)
        let folder=root.appendingPathComponent("local-data/project-contexts")
        let original=folder.appendingPathComponent(a.id.uuidString+"/roundtable/sessions.sqlite")
        let other=folder.appendingPathComponent(b.id.uuidString+"/roundtable/sessions.sqlite")
        try FileManager.default.removeItem(at:other);try FileManager.default.copyItem(at:original,to:other)
        let before=try Data(contentsOf:other)
        do {_ = try await RoundtableStore(root:root,projectID:b.id).list();XCTFail("Swapped DB accepted")} catch {}
        XCTAssertEqual(try Data(contentsOf:other),before)
        try Data().write(to:other)
        do {_ = try await RoundtableStore(root:root,projectID:b.id).list();XCTFail("Empty scoped DB adopted")} catch {}
        XCTAssertEqual(try Data(contentsOf:other),Data())
    }
    func testSourceProposalAndCompilationLookupCannotCrossProjects() async throws {
        let root=try root(),a=try project(),b=try project();_ = try await initialized(root,a);_ = try await initialized(root,b)
        let file=root.appendingPathComponent("sample.swift");try Data("let title = \"Good ideas\"\n".utf8).write(to:file)
        let client=ProjectPatchClient(),model=TeamModel(provider:.codex,model:"gpt-project-fixture",source:"Fixed offline client")
        let service=SourcePatchService(root:root,client:client,projectID:a.id)
        let source=try SelectedProjectSource.read(file)
        let review=try await service.prepare(source:source,brief:"Improve the title",model:model,executable:"/usr/bin/false")
        let result=try await service.perform(review)
        let other=SourcePatchService(root:root,client:client,projectID:b.id)
        let jobs=try await other.jobs();XCTAssertTrue(jobs.isEmpty)
        do {_ = try await other.prepareStage(result.id,source:source);XCTFail("Cross-project stage")} catch {}
        do {_ = try await SourcePreviewService(root:root,projectID:b.id).prepare(result.id,viewType:"CandidateView");XCTFail("Cross-project compile")} catch {}
        let stage=try await service.prepareStage(result.id,source:source);let staged=try await service.perform(stage)
        XCTAssertEqual(staged.state,"staged");XCTAssertEqual(try String(contentsOf:file),source.text)
        let hashes=Dictionary(uniqueKeysWithValues:SourcePreviewContract.sources.map {($0,String(repeating:"a",count:64))})
        let build=try SourcePreviewBuild(source:staged,viewType:"CandidateView",sources:hashes,harnessHash:String(repeating:"b",count:64))
        let savedBuild=try await RoundtableStore(root:root,projectID:a.id).saveSourcePreviewBuild(build)
        let hiddenBuilds=try await RoundtableStore(root:root,projectID:b.id).sourcePreviewBuilds()
        let retained=try await RoundtableStore(root:root,projectID:a.id).sourcePreviewBuilds()
        XCTAssertTrue(hiddenBuilds.isEmpty);XCTAssertEqual(retained.first?.id,savedBuild.id)

        let reopened=try await SourcePatchService(root:root,client:client,projectID:a.id).jobs();XCTAssertEqual(reopened.first?.id,result.id)
    }
    func testRegistryWriteFailureKeepsPreviousSelection() async throws {
        let root=try root(),a=try project(),b=try project(),store=RoundtableStore(root:root)
        var catalog=WorkspaceProjectCatalog();catalog.projects=[a,b];catalog.selectedID=a.id
        let original=try await store.saveProjectCatalog(catalog)
        var db:OpaquePointer?;XCTAssertEqual(sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path,&db),SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db,"CREATE TRIGGER reject_selection BEFORE UPDATE ON workspace_projects BEGIN SELECT RAISE(ABORT,'fixed write rejection'); END",nil,nil,nil),SQLITE_OK);sqlite3_close(db)
        var changed=original;changed.selectedID=b.id
        do {_ = try await store.saveProjectCatalog(changed);XCTFail("Selection survived rejected write")} catch {}
        let after=try await store.projectCatalog();XCTAssertEqual(after,original)
    }
    @MainActor func testNewSessionUsesSelectedProjectAndRestoresNoApproval() async throws {
        let root=try root(),p=try project("Website sample");_ = try await initialized(root,p)
        let library=RoundtableLibrary(root:root,project:p)
        XCTAssertEqual(library.draft.prompt,p.planningQuestion);XCTAssertFalse(library.hasUnsavedChanges)
        await library.save();let id=library.draft.id
        let reopened=RoundtableLibrary(root:root,project:p);await reopened.open(id)
        XCTAssertEqual(reopened.draft.prompt,p.planningQuestion);XCTAssertNil(reopened.pendingLivePlan)
        reopened.newSession();XCTAssertEqual(reopened.draft.prompt,p.planningQuestion)
    }
}
