import XCTest
import Foundation
import CSQLite
import Darwin
@testable import BeanieKitCore

private actor SourcePatchSpy: SourcePatchGenerating {
    var calls = 0
    let mode: String
    let hook: (@Sendable () async throws -> Void)?
    init(_ mode: String = "good", hook: (@Sendable () async throws -> Void)? = nil) { self.mode = mode; self.hook = hook }
    func count() -> Int { calls }
    func generate(_ review: SourcePatchReview, deadline: ExecutionDeadline) async throws -> TeamTurnReply {
        calls += 1; try await hook?()
        if mode == "slow" { try await Task.sleep(for: .seconds(20)) }
        if mode == "fail" { throw SessionStoreError.invalid("Fixed failure") }
        let data = try JSONSerialization.data(withJSONObject: ["version":1, "baseSHA256":review.job.baseHash, "summary":"Clearer UI copy", "edits":[["old":"Good ideas", "new":"Bright ideas"]]])
        return TeamTurnReply(text: mode == "oversize" ? String(repeating:"x",count:4001) : String(decoding:data,as:UTF8.self), reportedModel:"gpt-source-fixture", tokens:mode == "unknown" ? nil : mode == "over" ? 200001 : 42, limited:mode == "capped", deadlineExceeded:mode == "late")
    }
}
final class SourcePatchTests: XCTestCase {
    private let model = TeamModel(provider:.codex,model:"gpt-source-fixture",source:"Fixed test client, no provider")
    private func fixture(_ content: String = "let title = \"Good ideas\"\r\n// café 🧶\r\n") throws -> (URL,URL) {
        let root = URL(fileURLWithPath:NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("source-patch-\(UUID())")
        for name in Workspace.markers { let file = root.appendingPathComponent(name); try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true); try Data("fixture".utf8).write(to:file) }
        let file = root.appendingPathComponent("PRIVATE_FILENAME.swift"); try Data(content.utf8).write(to:file)
        addTeardownBlock { try? FileManager.default.removeItem(at:root) }; return (root,file)
    }
    private func response(_ base: String, _ edits: [[String:String]] = [["old":"Good ideas","new":"Bright ideas"]]) throws -> String {
        String(decoding:try JSONSerialization.data(withJSONObject:["version":1,"baseSHA256":UIWorkerContract.hash(Data(base.utf8)),"summary":"Proposed change","edits":edits]),as:UTF8.self)
    }
    private func sql(_ root: URL, _ query: String) throws {
        var db: OpaquePointer?; XCTAssertEqual(sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path,&db),SQLITE_OK);defer {sqlite3_close(db)}
        guard sqlite3_exec(db,query,nil,nil,nil)==SQLITE_OK else { throw SessionStoreError.invalid("Fixture SQL failed") }
    }
    private func ready(_ root: URL, _ file: URL, spy: SourcePatchSpy = SourcePatchSpy()) async throws -> (SourcePatchService,SourcePatchJob) {
        let service = SourcePatchService(root:root,client:spy), source = try SelectedProjectSource.read(file)
        let review = try await service.prepare(source:source,brief:"Improve copy and retain approvals",model:model,executable:"/usr/bin/false")
        return (service,try await service.perform(review))
    }
    func testExactUnicodeCRLFAndSimultaneousOriginalAnchors() throws {
        let base="Good ideas\r\nlet café = 1\r\n", raw=try response(base,[["old":"Good ideas","new":"let café"],["old":"let café = 1","new":"let café = 2"]])
        let p=try SourcePatchProposal.decode(raw);XCTAssertEqual(try p.candidate(base:base),"let café\r\nlet café = 2\r\n")
        XCTAssertTrue(try p.patch(base:base,kind:"swift").contains("-Good ideas\r\n"))
    }
    func testRejectsAmbiguousMissingOverlappingAndNoopAnchors() throws {
        for (base,edits) in [
            ("aaa",[["old":"aa","new":"b"]]),
            ("Good ideas",[["old":"missing","new":"x"]]),
            ("Good ideas",[["old":"Good","new":"x"],["old":"Good ideas","new":"y"]]),
            ("Good ideas",[["old":"Good","new":"Good"]]),
            ("Good ideas",[["old":"","new":"Good"]]),
            ("Good ideas",[["old":"Good","new":"Bad"],["old":"Good","new":"Worse"]])
        ] { XCTAssertThrowsError(try SourcePatchProposal.decode(response(base,edits)).candidate(base:base)) }
    }
    func testStrictJSONRejectsDuplicateEscapedUnknownMalformedFieldsAndBounds() throws {
        let (root,file)=try fixture(),base=try String(contentsOf:file,encoding:.utf8);_ = root
        let valid=try response(base)
        for raw in [
            valid.replacingOccurrences(of:"\"version\":1",with:"\"version\":1,\"version\":1"),
            valid.replacingOccurrences(of:"\"version\":1",with:"\"version\":1,\"\\u0076ersion\":1"),
            valid.replacingOccurrences(of:"\"new\":",with:"\"old\":\"Other\",\"new\":"),
            valid.replacingOccurrences(of:"\"version\":1",with:"\"version\":true"),
            valid.replacingOccurrences(of:"\"version\":1",with:"\"version\":2"),
            valid.replacingOccurrences(of:"\"summary\":",with:"\"path\":\"/tmp/x\",\"summary\":"),
            "```json\n"+valid+"\n```",valid+"{}",String(repeating:"[",count:20)+"0"+String(repeating:"]",count:20),String(repeating:"x",count:4001)
        ] { XCTAssertThrowsError(try SourcePatchProposal.decode(raw).candidate(base:base),raw) }
        XCTAssertThrowsError(try SourcePatchProposal.decode(response(base,[])).candidate(base:base))
        XCTAssertThrowsError(try SourcePatchProposal.decode(response(base,Array(repeating:["old":"Good","new":"bad"],count:4))).candidate(base:base))
        XCTAssertThrowsError(try SourcePatchProposal.decode(valid).candidate(base:base+"changed"))
        XCTAssertThrowsError(try SourcePatchProposal.decode(valid).patch(base:base,kind:"../escape"))
    }
    func testRealDiffAppliesExactlyForCRLFUnicodeNoFinalNewlineAndEmptyCandidate() throws {
        for (base,edits,expected) in [
            ("Good ideas\r\n// café 🧶\r\n",[["old":"Good ideas","new":"Bright ideas"]],"Bright ideas\r\n// café 🧶\r\n"),
            ("Good ideas",[["old":"Good ideas","new":"Better\nideas"]],"Better\nideas"),
            ("Good ideas\n",[["old":"Good ideas\n","new":""]],"")
        ] {
            let (root,file)=try fixture(base), p=try SourcePatchProposal.decode(response(base,edits));let target=root.appendingPathComponent("Source.swift")
            try Data(base.utf8).write(to:target);let patch=root.appendingPathComponent("change.patch");try Data(p.patch(base:base,kind:"swift").utf8).write(to:patch)
            let process=Process();process.executableURL=URL(fileURLWithPath:"/usr/bin/git");process.arguments=["apply","--no-index","--whitespace=nowarn",patch.path];process.currentDirectoryURL=root
            process.environment=["PATH":"/usr/bin:/bin","GIT_CONFIG_GLOBAL":"/dev/null","GIT_CONFIG_NOSYSTEM":"1","GIT_CEILING_DIRECTORIES":root.deletingLastPathComponent().path]
            try process.run();process.waitUntilExit();XCTAssertEqual(process.terminationStatus,0);XCTAssertEqual(try Data(contentsOf:target),Data(expected.utf8));XCTAssertEqual(try Data(contentsOf:file),Data(base.utf8))
        }
    }
    func testExactRequestDoesNotReadUnselectedFilesOrAutomaticallyIncludePathMetadata() async throws {
        let (root,file)=try fixture();try Data("PRIVATE_UNSELECTED".utf8).write(to:root.appendingPathComponent("private.txt"))
        let spy=SourcePatchSpy(),service=SourcePatchService(root:root,client:spy)
        let review=try await service.prepare(source:SelectedProjectSource.read(file),brief:"Make copy useful",model:model,executable:"/usr/bin/false")
        XCTAssertEqual(review.prompt,SourcePatchContract.prompt(review.job));XCTAssertTrue(review.prompt.contains(review.job.base));XCTAssertTrue(review.prompt.contains("FULL SOURCE"))
        for privateText in [root.path,"PRIVATE_FILENAME","PRIVATE_UNSELECTED"] {XCTAssertFalse(review.prompt.contains(privateText))}
        let encoded=String(decoding:try JSONEncoder().encode(review.job),as:UTF8.self);XCTAssertFalse(encoded.contains(file.path));XCTAssertFalse(encoded.contains("identity"))
        await service.revoke(review.id)
        do {_ = try await service.perform(review);XCTFail("Revoked approval used")}catch{}
        let callCount = await spy.count();XCTAssertEqual(callCount,0)
        let history=try await service.jobs();XCTAssertTrue(history.isEmpty)
    }
    private func awaitCount(_ spy: SourcePatchSpy) async -> Int { await spy.count() }
    func testOneUseGenerateSeparateStageReviewAndDurableReopenNoPermission() async throws {
        let (root,file)=try fixture(),original=try Data(contentsOf:file),spy=SourcePatchSpy(),service=SourcePatchService(root:root,client:spy)
        let review=try await service.prepare(source:SelectedProjectSource.read(file),brief:"Improve UI",model:model,executable:"/usr/bin/false")
        let job=try await service.perform(review);XCTAssertEqual(job.state,"awaitingReview");XCTAssertEqual(job.tokens,42)
        XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent(job.folder).path))
        do {_ = try await service.perform(review);XCTFail("Generation replay")}catch{}
        let stage=try await service.prepareStage(job.id,source:SelectedProjectSource.read(file));XCTAssertTrue(stage.patch.contains("+let title = \"Bright ideas\""));await service.revoke(stage.id)
        do {_ = try await service.perform(stage);XCTFail("Stage decline ignored")}catch{}
        let fresh=try await service.prepareStage(job.id,source:SelectedProjectSource.read(file));let saved=try await service.perform(fresh);XCTAssertEqual(saved.state,"staged")
        try await service.verify(saved.id);XCTAssertEqual(try Data(contentsOf:file),original)
        let folder=root.appendingPathComponent(saved.folder);XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath:folder.path)),["base.swift","candidate.swift","change.patch","manifest.json"])
        let reopened=SourcePatchService(root:root,client:spy),history=try await reopened.jobs();XCTAssertEqual(history,[saved]);try await reopened.verify(saved.id)
        do {_ = try await reopened.perform(fresh);XCTFail("Restored stage approval")}catch{}
        let callCount = await spy.count();XCTAssertEqual(callCount,1)
    }
    func testStaleChangedOrReplacedSourceConsumesApprovalWithoutCall() async throws {
        let (root,file)=try fixture(),spy=SourcePatchSpy(),service=SourcePatchService(root:root,client:spy),bytes=try Data(contentsOf:file)
        let review=try await service.prepare(source:SelectedProjectSource.read(file),brief:"Improve UI",model:model,executable:"/usr/bin/false")
        try bytes.write(to:file,options:.atomic)
        do {_ = try await service.perform(review);XCTFail("Replaced source used")}catch{}
        do {_ = try await service.perform(review);XCTFail("Stale review replayed")}catch{}
        let callCount = await spy.count();XCTAssertEqual(callCount,0)
        let (_,job)=try await ready(root,file,spy:spy);let fresh=try await service.prepareStage(job.id,source:SelectedProjectSource.read(file))
        try Data("changed".utf8).write(to:file)
        do {_ = try await service.perform(fresh);XCTFail("Changed original staged")}catch{}
        XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent(job.folder).path))
    }
    func testSourceChangesDuringReplyStopsWithoutArtifact() async throws {
        let (root,file)=try fixture(),spy=SourcePatchSpy(hook:{try Data("changed during call".utf8).write(to:file)})
        let (_,job)=try await ready(root,file,spy:spy);XCTAssertEqual(job.state,"failed");XCTAssertFalse(job.response.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent(job.folder).path));let callCount = await spy.count();XCTAssertEqual(callCount,1)
    }
    func testUnknownOverCappedLateOversizeAndFailureNeverStageOrRetry() async throws {
        for mode in ["unknown","over","capped","late","oversize","fail"] {
            let (root,file)=try fixture(),spy=SourcePatchSpy(mode);let(service,job)=try await ready(root,file,spy:spy)
            XCTAssertEqual(job.state,"failed",mode);XCTAssertNil(job.manifestHash);XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent(job.folder).path))
            do {_ = try await service.prepareStage(job.id,source:SelectedProjectSource.read(file));XCTFail("Failed reply admitted")}catch{}
            try await service.retryPersistence();let callCount = await spy.count();XCTAssertEqual(callCount,1)
        }
    }
    func testCancellationSavesTerminalEvidenceNoAutomaticResume() async throws {
        let (root,file)=try fixture(),spy=SourcePatchSpy("slow"),service=SourcePatchService(root:root,client:spy)
        let review=try await service.prepare(source:SelectedProjectSource.read(file),brief:"Improve UI",model:model,executable:"/usr/bin/false")
        let task=Task {try await service.perform(review)}
        for _ in 0..<100 {if await spy.count()==1 {break};try await Task.sleep(for:.milliseconds(10))}
        task.cancel();let job=try await task.value;XCTAssertEqual(job.state,"cancelled")
        let history=try await SourcePatchService(root:root,client:spy).jobs();XCTAssertEqual(history,[job]);let callCount = await spy.count();XCTAssertEqual(callCount,1)
        do {_ = try await service.perform(review);XCTFail("Cancelled approval replayed")}catch{}
    }
    func testPersistenceOnlyRetryNoProviderOrPatchRepeat() async throws {
        let (root,file)=try fixture();let spy=SourcePatchSpy(hook:{
            var db:OpaquePointer?;guard sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path,&db)==SQLITE_OK else {throw SessionStoreError.invalid("Fixture database")};defer{sqlite3_close(db)}
            guard sqlite3_exec(db,"CREATE TRIGGER fail_source BEFORE UPDATE ON source_patch_jobs BEGIN SELECT RAISE(ABORT,'fixture'); END",nil,nil,nil)==SQLITE_OK else {throw SessionStoreError.invalid("Fixture trigger")}
        })
        let service=SourcePatchService(root:root,client:spy),review=try await service.prepare(source:SelectedProjectSource.read(file),brief:"Improve UI",model:model,executable:"/usr/bin/false")
        do {_ = try await service.perform(review);XCTFail("Rejecting storage saved")}catch{}
        let unsaved=await service.hasUnsavedResult();XCTAssertTrue(unsaved)
        do {_ = try await service.prepare(source:SelectedProjectSource.read(file),brief:"New",model:model,executable:"/usr/bin/false");XCTFail("Unsaved result bypassed")}catch{}
        try sql(root,"DROP TRIGGER fail_source");try await service.retryPersistence();let history=try await service.jobs();XCTAssertEqual(history.first?.state,"awaitingReview");let callCount = await spy.count();XCTAssertEqual(callCount,1)
        let saved=await service.hasUnsavedResult();XCTAssertFalse(saved)
    }
    func testConcurrentRecoveryNeverCreatesStaleUnsavedLock() async throws {
        let (root,file)=try fixture(),spy=SourcePatchSpy(),store=RoundtableStore(root:root)
        let job=SourcePatchJob(brief:"Improve",model:model,kind:"swift",base:try String(contentsOf:file,encoding:.utf8));_ = try await store.saveSourcePatchJob(job)
        let service=SourcePatchService(root:root,client:spy)
        async let a=service.jobs();async let b=service.jobs();_ = try await(a,b)
        let latest=try await service.jobs();XCTAssertEqual(latest.first?.state,"interrupted");let unsaved=await service.hasUnsavedResult();XCTAssertFalse(unsaved)
        let callCount = await spy.count();XCTAssertEqual(callCount,0)
    }
    func testArtifactsRefuseCollisionTamperLinksAndHardlinks() async throws {
        let (root,file)=try fixture();let(service,job)=try await ready(root,file),review=try await service.prepareStage(job.id,source:SelectedProjectSource.read(file))
        let saved=try await service.perform(review),folder=root.appendingPathComponent(saved.folder),candidate=folder.appendingPathComponent("candidate.swift"),bytes=try Data(contentsOf:candidate)
        try Data("tamper".utf8).write(to:candidate);XCTAssertThrowsError(try SourcePatchFiles.verify(root:root,job:saved));try bytes.write(to:candidate)
        let hard=folder.appendingPathComponent("hard");try FileManager.default.linkItem(at:candidate,to:hard);XCTAssertThrowsError(try SourcePatchFiles.verify(root:root,job:saved));try FileManager.default.removeItem(at:hard)
        let original=try Data(contentsOf:file);try FileManager.default.removeItem(at:candidate);try FileManager.default.createSymbolicLink(at:candidate,withDestinationURL:file);XCTAssertThrowsError(try SourcePatchFiles.verify(root:root,job:saved));XCTAssertEqual(try Data(contentsOf:file),original)
        var staging=saved;staging.state="staging";staging.manifestHash=nil;XCTAssertThrowsError(try SourcePatchFiles.stage(root:root,job:staging))
    }
    func testStoreRejectsHistoryRewriteStaleRevisionFutureFormatAndForgedRecords() async throws {
        let (root,file)=try fixture();let(_,job)=try await ready(root,file),store=RoundtableStore(root:root)
        var rewritten=job;rewritten.state="generating";rewritten.response=""
        do {_ = try await store.saveSourcePatchJob(rewritten);XCTFail("History rewritten")}catch{}
        var changed=job;changed.revision-=1;changed.state="staging"
        do {_ = try await store.saveSourcePatchJob(changed);XCTFail("Stale revision accepted")}catch{}
        try sql(root,"UPDATE source_patch_format SET version=2")
        do {_ = try await store.sourcePatchJobs();XCTFail("Future format read")}catch{}
        var stage=job;stage.state="staging"
        do {_ = try await store.saveSourcePatchJob(stage);XCTFail("Future format written")}catch{}
        try sql(root,"UPDATE source_patch_format SET version=1")
        let restored=try await store.sourcePatchJobs();XCTAssertEqual(restored,[job])
    }
    func testStageResultSaveFailureRetriesOnlyDatabaseAndKeepsExactArtifacts() async throws {
        let (root,file)=try fixture(),spy=SourcePatchSpy();let(service,job)=try await ready(root,file,spy:spy)
        let review=try await service.prepareStage(job.id,source:SelectedProjectSource.read(file))
        try sql(root,"CREATE TRIGGER fail_staged BEFORE UPDATE ON source_patch_jobs WHEN json_extract(NEW.payload,'$.state')='staged' BEGIN SELECT RAISE(ABORT,'fixture'); END")
        do {_ = try await service.perform(review);XCTFail("Staged evidence saved through rejecting trigger")}catch{}
        let unsaved=await service.hasUnsavedResult();XCTAssertTrue(unsaved)
        let memory=try await service.jobs();let staged=try XCTUnwrap(memory.first);XCTAssertEqual(staged.state,"staged");try SourcePatchFiles.verify(root:root,job:staged)
        let folder=root.appendingPathComponent(staged.folder),manifest=try Data(contentsOf:folder.appendingPathComponent("manifest.json")),candidate=try Data(contentsOf:folder.appendingPathComponent("candidate.swift"))
        try sql(root,"DROP TRIGGER fail_staged");try await service.retryPersistence();try await service.verify(job.id)
        XCTAssertEqual(try Data(contentsOf:folder.appendingPathComponent("manifest.json")),manifest);XCTAssertEqual(try Data(contentsOf:folder.appendingPathComponent("candidate.swift")),candidate)
        let count=await spy.count();XCTAssertEqual(count,1)
        let saved=await service.hasUnsavedResult();XCTAssertFalse(saved)
    }
    func testRapidDoubleApprovalRunsOnceAndRejectsNewPreparationWhileBusy() async throws {
        let(root,file)=try fixture(),spy=SourcePatchSpy("slow"),service=SourcePatchService(root:root,client:spy)
        let review=try await service.prepare(source:SelectedProjectSource.read(file),brief:"Improve",model:model,executable:"/usr/bin/false")
        let first=Task {try await service.perform(review)}
        for _ in 0..<100 {if await spy.count()==1 {break};try await Task.sleep(for:.milliseconds(10))}
        do {_ = try await service.perform(review);XCTFail("Duplicate approved run")}catch{}
        do {_ = try await service.prepare(source:SelectedProjectSource.read(file),brief:"New",model:model,executable:"/usr/bin/false");XCTFail("Concurrent review prepared")}catch{}
        first.cancel();let saved=try await first.value;XCTAssertEqual(saved.state,"cancelled");let count=await spy.count();XCTAssertEqual(count,1)
    }
    func testRedirectedArtifactParentAndExistingFolderRefuseWithoutOverwriting() async throws {
        let(root,file)=try fixture();let(service,job)=try await ready(root,file),fm=FileManager.default
        let parent=root.appendingPathComponent("local-data/source-worker"),outside=root.appendingPathComponent("outside")
        try fm.createDirectory(at:outside,withIntermediateDirectories:false);try fm.createSymbolicLink(at:parent,withDestinationURL:outside)
        var staging=job;staging.state="staging";XCTAssertThrowsError(try SourcePatchFiles.stage(root:root,job:staging));XCTAssertTrue(try fm.contentsOfDirectory(atPath:outside.path).isEmpty)
        try fm.removeItem(at:parent);try fm.createDirectory(at:parent,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        let folder=root.appendingPathComponent(job.folder);try fm.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        let keep=folder.appendingPathComponent("keep");try Data("preserve".utf8).write(to:keep)
        let review=try await service.prepareStage(job.id,source:SelectedProjectSource.read(file)),result=try await service.perform(review)
        XCTAssertEqual(result.state,"failed");XCTAssertEqual(try Data(contentsOf:keep),Data("preserve".utf8));XCTAssertEqual(try fm.contentsOfDirectory(atPath:folder.path),["keep"])
    }
    func testSourceKindSizeAndModelLimitsBeforeApproval() async throws {
        let (root,file)=try fixture(),service=SourcePatchService(root:root,client:SourcePatchSpy())
        let other=root.appendingPathComponent("source.bin");try Data("text".utf8).write(to:other)
        XCTAssertThrowsError(try SourcePatchContract.kind(SelectedProjectSource.read(other)))
        try Data(repeating:65,count:16385).write(to:file);XCTAssertThrowsError(try SourcePatchContract.kind(SelectedProjectSource.read(file)))
        try Data("Good ideas".utf8).write(to:file)
        for brief in ["",String(repeating:"x",count:2049)] {
            do {_ = try await service.prepare(source:SelectedProjectSource.read(file),brief:brief,model:model,executable:"/usr/bin/false");XCTFail("Invalid brief approved")}catch{}
        }
        let local=TeamModel(provider:.ollama,model:"fixture:small",source:"fixture",digest:String(repeating:"a",count:64),bytes:2000000)
        do {_ = try await service.prepare(source:SelectedProjectSource.read(file),brief:"Improve",model:local,executable:"/usr/bin/false");XCTFail("Unsupported route approved")}catch{}
    }
}
