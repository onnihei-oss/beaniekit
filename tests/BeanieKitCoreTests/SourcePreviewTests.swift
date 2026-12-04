import XCTest
import Foundation
import CSQLite
@testable import BeanieKitCore

private actor SourceCompilerSpy: SourcePreviewCompiling {
    let mode: String
    let hook: (@Sendable (URL) throws -> Void)?
    var calls = 0
    init(_ mode: String = "fail", hook: (@Sendable (URL) throws -> Void)? = nil) { self.mode = mode; self.hook = hook }
    func count() -> Int { calls }
    func compile(root: URL, attempt: SourcePreviewBuild, deadline: ExecutionDeadline) async throws -> String {
        calls += 1
        if mode == "slow" { try await Task.sleep(for: .seconds(30)) }
        if mode == "real" { let hash = try await SourcePreviewCompiler().compile(root:root,attempt:attempt,deadline:deadline);try hook?(root);return hash }
        try hook?(root)
        if mode == "hash" { return String(repeating:"a",count:64) }
        throw SessionStoreError.invalid("Fixed compiler failure. No generated code ran.")
    }
}
final class SourcePreviewTests: XCTestCase {
    private let base = "import SwiftUI\r\nstruct Sample: View {\r\n    var body: some View { Text(\"Good ideas\") }\r\n}\r\n"
    private func fixture() async throws -> (URL,SourcePatchJob) {
        let root = URL(fileURLWithPath:NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Source build café \(UUID())")
        let repo = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for name in Set(Workspace.markers + SourcePreviewContract.sources) {
            let file = root.appendingPathComponent(name);try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try FileManager.default.copyItem(at:repo.appendingPathComponent(name),to:file)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at:root) }
        let model = TeamModel(provider:.codex,model:"gpt-compile-fixture",source:"Seeded fixed reply; no provider")
        var source = SourcePatchJob(brief:"Improve the UI copy",model:model,kind:"swift",base:base)
        let store = RoundtableStore(root:root);source = try await store.saveSourcePatchJob(source)
        source.response = String(decoding:try JSONSerialization.data(withJSONObject:["version":1,"baseSHA256":source.baseHash,"summary":"Clearer headline","edits":[["old":"Good ideas","new":"Bright ideas start here."]]]),as:UTF8.self)
        source.tokens = 42;source.reportedModel = model.model;source.state = "awaitingReview";source = try await store.saveSourcePatchJob(source)
        source.state = "staging";source = try await store.saveSourcePatchJob(source)
        source.manifestHash = try SourcePatchFiles.stage(root:root,job:source);source.state = "staged";source = try await store.saveSourcePatchJob(source)
        return (root,source)
    }
    private func sql(_ root: URL, _ query: String) throws {
        var db:OpaquePointer?;guard sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path,&db)==SQLITE_OK else {throw SessionStoreError.invalid("Fixture database")};defer{sqlite3_close(db)}
        guard sqlite3_exec(db,query,nil,nil,nil)==SQLITE_OK else {throw SessionStoreError.invalid("Fixture SQL")}
    }
    func testActualNativeCompileSignatureSaveFailureRetryAndReopenNeverLaunches() async throws {
        let(root,source)=try await fixture()
        let spy=SourceCompilerSpy("real",hook:{ root in
            var db:OpaquePointer?;guard sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path,&db)==SQLITE_OK else {throw SessionStoreError.invalid("Fixture database")};defer{sqlite3_close(db)}
            guard sqlite3_exec(db,"CREATE TRIGGER fail_built BEFORE UPDATE ON source_preview_builds WHEN json_extract(NEW.payload,'$.state')='built' BEGIN SELECT RAISE(ABORT,'fixture'); END",nil,nil,nil)==SQLITE_OK else {throw SessionStoreError.invalid("Fixture trigger")}
        })
        let service=SourcePreviewService(root:root,compiler:spy),review=try await service.prepare(source.id,viewType:"Sample")
        XCTAssertTrue(review.candidate.contains("Bright ideas start here."));XCTAssertTrue(review.harness.contains("rootView: Sample()"));XCTAssertTrue(review.patch.contains("-    var body"))
        do {
            let value = try await service.compile(review)
            let log = (try? SourcePreviewFiles.read(root:root,id:value.id,path:"build.log",cap:8192)).map { String(decoding:$0,as:UTF8.self) } ?? "No compiler log"
            let extra = ["compile-result.json","sign.log"].map { name in name + ": " + ((try? SourcePreviewFiles.read(root:root,id:value.id,path:name,cap:8192)).map { String(decoding:$0,as:UTF8.self) } ?? "missing") }.joined(separator:" | ")
            XCTFail("Expected unsaved built result, got \(value.state): \(value.message) · \(log) · \(extra)")
        } catch {}
        let unsaved=await service.hasUnsavedResult();XCTAssertTrue(unsaved)
        let memory=try await service.attempts();let attempt=try XCTUnwrap(memory.first);XCTAssertEqual(attempt.state,"built");try SourcePreviewFiles.verify(root:root,attempt:attempt)
        let folder=root.appendingPathComponent(attempt.folder),receipt=try Data(contentsOf:folder.appendingPathComponent("build-receipt.json"))
        let entitlements=try PropertyListSerialization.propertyList(from:Data(contentsOf:folder.appendingPathComponent("signature-entitlements.plist")),format:nil) as? [String:Bool]
        XCTAssertEqual(entitlements,["com.apple.security.app-sandbox":true])
        XCTAssertEqual(try Data(contentsOf:folder.appendingPathComponent("Candidate.swift")),Data(review.candidate.utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath:folder.appendingPathComponent("run-request.json").path))
        do {_ = try await service.compile(review);XCTFail("Compilation replayed")}catch{}
        try sql(root,"DROP TRIGGER fail_built");try await service.retryPersistence();try await service.verify(attempt.id)
        let count=await spy.count();XCTAssertEqual(count,1);XCTAssertEqual(try Data(contentsOf:folder.appendingPathComponent("build-receipt.json")),receipt)
        let reopened=SourcePreviewService(root:root,compiler:spy),history=try await reopened.attempts();XCTAssertEqual(history.first?.state,"built");try await reopened.verify(attempt.id)
        do {_ = try await reopened.compile(review);XCTFail("Reopened approval used")}catch{}
        // A future valid template changes the next approval, not a saved build.
        let pending=try await reopened.prepare(source.id,viewType:"Sample")
        let template=root.appendingPathComponent("creative/SourcePreviewMain.swift")
        var changedTemplate=try Data(contentsOf:template);changedTemplate.append(Data("\n// Future trusted viewport fixture\n".utf8));try changedTemplate.write(to:template)
        do {_ = try await reopened.compile(pending);XCTFail("Changed valid harness used stale approval")}catch{}
        let fresh=try await reopened.prepare(source.id,viewType:"Sample")
        XCTAssertNotEqual(fresh.attempt.harnessHash,pending.attempt.harnessHash)
        XCTAssertNotEqual(fresh.attempt.sources["creative/SourcePreviewMain.swift"],pending.attempt.sources["creative/SourcePreviewMain.swift"])
        await reopened.revoke(fresh.id)
        try await reopened.verify(attempt.id)
        XCTAssertEqual(try Data(contentsOf:folder.appendingPathComponent("build-receipt.json")),receipt)
        XCTAssertEqual(try Data(contentsOf:folder.appendingPathComponent("PreviewMain.swift")),Data(review.harness.utf8))
        let afterTemplateChange=await spy.count();XCTAssertEqual(afterTemplateChange,1)
        let retainedSource=try await RoundtableStore(root:root).sourcePatchJobs();XCTAssertEqual(retainedSource,[source])
        let binary=folder.appendingPathComponent("SourcePreview.app/Contents/MacOS/SourcePreview"),original=try Data(contentsOf:binary)
        try Data("tamper".utf8).write(to:binary);XCTAssertThrowsError(try SourcePreviewFiles.verify(root:root,attempt:history[0]));try original.write(to:binary)
        let link=folder.appendingPathComponent("hard");try FileManager.default.linkItem(at:binary,to:link);XCTAssertThrowsError(try SourcePreviewFiles.verify(root:root,attempt:history[0]))
    }
    func testDeclineReplacedReviewAndOneUseFailureNeverLaunchOrRetry() async throws {
        let(root,source)=try await fixture(),spy=SourceCompilerSpy(),service=SourcePreviewService(root:root,compiler:spy)
        let first=try await service.prepare(source.id,viewType:"Sample");await service.revoke(first.id)
        do {_ = try await service.compile(first);XCTFail("Declined approval used")}catch{}
        let old=try await service.prepare(source.id,viewType:"Sample"),fresh=try await service.prepare(source.id,viewType:"Sample")
        do {_ = try await service.compile(old);XCTFail("Replaced approval used")}catch{}
        let failed=try await service.compile(fresh);XCTAssertEqual(failed.state,"failed")
        do {_ = try await service.compile(fresh);XCTFail("Consumed approval replayed")}catch{}
        let count=await spy.count();XCTAssertEqual(count,1)
        XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent(failed.folder).path))
    }
    func testChangedSourceOrHarnessConsumesApprovalBeforeCompiler() async throws {
        for name in ["manifest.json","harness"] {
            let(root,source)=try await fixture(),spy=SourceCompilerSpy(),service=SourcePreviewService(root:root,compiler:spy),review=try await service.prepare(source.id,viewType:"Sample")
            let file=name=="harness" ? root.appendingPathComponent("creative/SourcePreviewMain.swift") : root.appendingPathComponent(source.folder+"/manifest.json")
            try Data("Changed".utf8).write(to:file)
            do {_ = try await service.compile(review);XCTFail("Stale inputs compiled")}catch{}
            do {_ = try await service.compile(review);XCTFail("Stale approval replayed")}catch{}
            let count=await spy.count();XCTAssertEqual(count,0);let attempts=try await service.attempts();XCTAssertTrue(attempts.isEmpty)
        }
    }
    func testMissingOrTamperedReceiptNeverCountsAsBuilt() async throws {
        let(root,source)=try await fixture(),spy=SourceCompilerSpy("hash"),service=SourcePreviewService(root:root,compiler:spy)
        let review=try await service.prepare(source.id,viewType:"Sample"),result=try await service.compile(review)
        XCTAssertEqual(result.state,"failed");XCTAssertNil(result.buildHash)
        do {try await service.verify(result.id);XCTFail("Missing artifact verified")}catch{}
        let count=await spy.count();XCTAssertEqual(count,1)
    }
    func testCancelAndRapidRepeatedApprovalSaveTerminalEvidence() async throws {
        let(root,source)=try await fixture(),spy=SourceCompilerSpy("slow"),service=SourcePreviewService(root:root,compiler:spy)
        let review=try await service.prepare(source.id,viewType:"Sample"),task=Task {try await service.compile(review)}
        for _ in 0..<100 {if await spy.count()==1 {break};try await Task.sleep(for:.milliseconds(10))}
        do {_ = try await service.compile(review);XCTFail("Duplicate compile")}catch{}
        do {_ = try await service.prepare(source.id,viewType:"Sample");XCTFail("New preparation while active")}catch{}
        task.cancel();let result=try await task.value;XCTAssertEqual(result.state,"cancelled")
        let history=try await SourcePreviewService(root:root,compiler:spy).attempts();XCTAssertEqual(history,[result]);let count=await spy.count();XCTAssertEqual(count,1)
    }
    func testConcurrentRecoveryHasNoFalseUnsavedCheckpoint() async throws {
        let(root,source)=try await fixture(),spy=SourceCompilerSpy(),service=SourcePreviewService(root:root,compiler:spy),review=try await service.prepare(source.id,viewType:"Sample")
        _ = try await RoundtableStore(root:root).saveSourcePreviewBuild(review.attempt)
        let reopened=SourcePreviewService(root:root,compiler:spy);async let a=reopened.attempts();async let b=reopened.attempts();_ = try await(a,b)
        let history=try await reopened.attempts();XCTAssertEqual(history.first?.state,"interrupted");let unsaved=await reopened.hasUnsavedResult();XCTAssertFalse(unsaved)
        let count=await spy.count();XCTAssertEqual(count,0)
    }
    func testHistoryLimitFutureFormatMetadataAndRevisionPreserveRows() async throws {
        let(root,source)=try await fixture(),service=SourcePreviewService(root:root,compiler:SourceCompilerSpy()),store=RoundtableStore(root:root)
        for _ in 0..<4 {let review=try await service.prepare(source.id,viewType:"Sample");_ = try await service.compile(review)}
        let review=try await service.prepare(source.id,viewType:"Sample")
        do {_ = try await service.compile(review);XCTFail("Fifth source build saved")}catch{}
        let history=try await store.sourcePreviewBuilds();XCTAssertEqual(history.count,4)
        var old=history[0];old.revision-=1
        do {_ = try await store.saveSourcePreviewBuild(old);XCTFail("Stale history overwritten")}catch{}
        try sql(root,"UPDATE source_preview_format SET version=2")
        do {_ = try await store.sourcePreviewBuilds();XCTFail("Future format read")}catch{}
        do {_ = try await store.saveSourcePreviewBuild(old);XCTFail("Future format written")}catch{}
        try sql(root,"UPDATE source_preview_format SET version=1")
        let restored=try await store.sourcePreviewBuilds();XCTAssertEqual(restored,history)
    }
    func testViewTypeInjectionAndUnstagedSourcesRefuseBeforeCompile() async throws {
        let(root,source)=try await fixture(),spy=SourceCompilerSpy(),service=SourcePreviewService(root:root,compiler:spy)
        for type in ["","../Sample","Sample()","Sample;import Foundation","A B","Sample\n","Sample\r\n","Café","Sample\0",String(repeating:"A",count:65)] {
            do {_ = try await service.prepare(source.id,viewType:type);XCTFail("Invalid type approved")}catch{}
        }
        var unbuilt=source;unbuilt.state="awaitingReview";unbuilt.manifestHash=nil
        XCTAssertThrowsError(try SourcePreviewBuild(source:unbuilt,viewType:"Sample",sources:SourcePreviewContract.hashes(root:root),harnessHash:String(repeating:"a",count:64)))
        let count=await spy.count();XCTAssertEqual(count,0)
    }
}
