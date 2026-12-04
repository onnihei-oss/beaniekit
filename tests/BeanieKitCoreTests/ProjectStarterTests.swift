import XCTest
@testable import BeanieKitCore

final class ProjectStarterTests:XCTestCase {
    private func catalogue()->Data {Data(#"{"schema_version":1,"profiles":{"beaniekit":{"description":"Native app","review_gate":"Native build and owner review","skills":["macos-swiftui-app"],"mcp":["Xcode"],"cli":["swift"]}}}"#.utf8)}
    private func root()throws->URL {
        let root=URL(fileURLWithPath:NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Project starter \(UUID())")
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        for marker in Workspace.markers {
            let file=root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data("fixture".utf8).write(to:file)
        }
        return root
    }
    func testProfileCatalogueIsBoundedAndDoesNotFollowRedirectedFile()throws {
        let profile=try XCTUnwrap(ProjectProfiles.decode(catalogue()).first)
        XCTAssertEqual(profile.title,"BeanieKit");XCTAssertEqual(profile.skills,["macos-swiftui-app"])
        XCTAssertThrowsError(try ProjectProfiles.decode(Data(repeating:32,count:65_537)))
        XCTAssertThrowsError(try ProjectProfiles.decode(Data(String(decoding:catalogue(),as:UTF8.self).replacingOccurrences(of:"schema_version\":1",with:"schema_version\":2").utf8)))
        let folder=try root();defer {try? FileManager.default.removeItem(at:folder)}
        let config=folder.appendingPathComponent("configs");try FileManager.default.createDirectory(at:config,withIntermediateDirectories:true)
        let actual=folder.appendingPathComponent("private.json");try catalogue().write(to:actual)
        try FileManager.default.createSymbolicLink(at:config.appendingPathComponent("project_profiles.json"),withDestinationURL:actual)
        XCTAssertThrowsError(try ProjectProfiles.load(root:folder))
    }
    func testExactStarterIncludesTaskAndAcceptanceButNeverDeclaredToolActivation()throws {
        let profile=try XCTUnwrap(ProjectProfiles.decode(catalogue()).first)
        let starter=try ProjectStarter(profile:profile,task:"  Improve the menu\nwith keyboard access  ")
        XCTAssertEqual(starter.task,"Improve the menu\nwith keyboard access")
        XCTAssertTrue(starter.question.contains(profile.reviewGate));XCTAssertTrue(starter.question.contains("not proof of installed tools"))
        XCTAssertFalse(starter.question.contains("Connections: Xcode"))
        XCTAssertThrowsError(try ProjectStarter(profile:profile,task:" \n "))
        XCTAssertThrowsError(try ProjectStarter(profile:profile,task:String(repeating:"🧶",count:301)))
        XCTAssertNoThrow(try ProjectStarter(profile:profile,task:String(repeating:"x",count:1200)))
        let families=String(repeating:"👨‍👩‍👧‍👦",count:48)
        let unicode=try ProjectStarter(profile:profile,task:families)
        XCTAssertLessThanOrEqual(unicode.sessionTitle.utf8.count,512)
        XCTAssertTrue(unicode.question.contains(families))
        XCTAssertFalse(unicode.sessionTitle.hasSuffix("\u{200d}"))
    }
    @MainActor func testSeparateSavedSessionPreservesOldRecordAndTeamWithoutPrivateContextOrPermission()async throws {
        let folder=try root();defer {try? FileManager.default.removeItem(at:folder)}
        let library=RoundtableLibrary(root:folder)
        library.editTitle("Original");library.editNotes("PRIVATE NOTES")
        library.editInputs(prompt:"Original question",mode:"deep",objective:"review")
        let team=try TeamConfiguration.auto(providers:[.codex,.claude],catalog:[TeamModel(provider:.codex,model:"gpt-fixture-a",source:"fixture"),TeamModel(provider:.claude,model:"claude-sonnet-fixture",source:"fixture")],size:2,peerDiscussion:true)
        let savedTeam=await library.saveTeam(team,for:library.draft);XCTAssertNotNil(savedTeam,library.error)
        let savedOriginal=await library.saveLocalBrief("PRIVATE BRIEF",for:library.draft)
        let original=try XCTUnwrap(savedOriginal,library.error)
        library.editNotes("UNSAVED PRIVATE EDIT")
        let reviewed=library.draft
        let starter=try ProjectStarter(profile:XCTUnwrap(ProjectProfiles.decode(catalogue()).first),task:"Make the menu useful")
        let created=await library.createProjectSession(starter,replacing:reviewed);XCTAssertTrue(created)
        XCTAssertNotEqual(library.draft.id,original.id);XCTAssertEqual(library.draft.prompt,starter.question)
        XCTAssertEqual(library.draft.teamConfiguration,team);XCTAssertEqual(library.draft.mode,"deep");XCTAssertEqual(library.draft.objective,"plan")
        XCTAssertEqual(library.draft.notes,"");XCTAssertNil(library.draft.localPlanningBrief);XCTAssertNil(library.draft.liveRuns);XCTAssertNil(library.pendingLivePlan)
        XCTAssertFalse(library.hasUnsavedChanges);XCTAssertFalse(library.liveWorkPending)
        let prior=try await RoundtableStore(root:folder).load(original.id);XCTAssertEqual(prior,original)
        let reopened=RoundtableLibrary(root:folder);await reopened.open(library.draft.id)
        XCTAssertEqual(reopened.draft,library.draft);XCTAssertNil(reopened.pendingLivePlan);XCTAssertFalse(reopened.liveRunning)
    }
    @MainActor func testStaleReviewAndFailedSaveLeaveCurrentDraftIntact()async throws {
        let folder=try root();defer {try? FileManager.default.removeItem(at:folder)}
        let library=RoundtableLibrary(root:folder),reviewed=library.draft
        let starter=try ProjectStarter(profile:XCTUnwrap(ProjectProfiles.decode(catalogue()).first),task:"A useful task")
        library.editNotes("Preserve this unsaved note")
        let stale=await library.createProjectSession(starter,replacing:reviewed);XCTAssertFalse(stale)
        let current=library.draft
        try Data("file blocks local-data creation".utf8).write(to:folder.appendingPathComponent("local-data"))
        let failed=await library.createProjectSession(starter,replacing:current);XCTAssertFalse(failed)
        XCTAssertEqual(library.draft,current);XCTAssertFalse(library.error.isEmpty);XCTAssertNil(library.pendingLivePlan);XCTAssertFalse(library.liveWorkPending)
    }
}
