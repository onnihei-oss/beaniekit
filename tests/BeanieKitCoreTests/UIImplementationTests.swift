import XCTest
import CSQLite
@testable import BeanieKitCore

actor WorkerFixtureClient: UIWorkerGenerating {
    var calls = 0
    var reply: TeamTurnReply
    var pause = false
    init(text: String = "{\"version\":1,\"headline\":\"Make room for good ideas.\",\"subtitle\":\"A calm BeanieKit workshop, with Butler close at hand.\",\"layout\":\"split\",\"density\":\"compact\",\"accent\":\"teal\",\"butlerSize\":72}", tokens: Int? = 42, limited: Bool = false, deadlineExceeded: Bool = false) { reply = TeamTurnReply(text: text, reportedModel: "gpt-worker-fixture", tokens: tokens, limited: limited, deadlineExceeded: deadlineExceeded) }
    func setupPause() { pause = true }
    func count() -> Int { calls }
    func generate(_ review: UIWorkerReview) async throws -> TeamTurnReply {
        try Task.checkCancellation(); calls += 1
        if pause { try await Task.sleep(for: .seconds(30)) }
        return reply
    }
}
actor WorkerFixtureBackend: UIWorkerBuilding {
    var builds = 0
    var corruptAfterStage: Bool
    init(corruptAfterStage: Bool = false) { self.corruptAfterStage = corruptAfterStage }
    func perform(root: URL, job: UIWorkerJob, action: String) async throws -> String {
        if action == "build" { builds += 1; return String(repeating: "b", count: 64) }
        let result = try await UIWorkerBackend().perform(root: root, job: job, action: action)
        if corruptAfterStage { try workerSchema(root, 8) }
        return result
    }
    func count() -> Int { builds }
}
private actor WorkerDeadlineClockClient: UIWorkerGenerating {
    let clock: DeadlineTestClock
    let delayedStart: Bool
    init(_ clock: DeadlineTestClock, delayedStart: Bool) { self.clock = clock; self.delayedStart = delayedStart }
    func generate(_ review: UIWorkerReview) async throws -> TeamTurnReply { XCTFail("Service bypassed frozen deadline overload"); throw CancellationError() }
    func generate(_ review: UIWorkerReview, deadline: ExecutionDeadline) async throws -> TeamTurnReply {
        clock.set(301)
        if delayedStart { return try await UIWorkerModelClient(root: URL(fileURLWithPath: "/invalid-workspace")).generate(review, deadline: deadline) }
        return TeamTurnReply(text:"Valid bounded late worker evidence",reportedModel:review.job.model.model,tokens:19)
    }
}
private func workerSchema(_ root: URL, _ version: Int) throws {
    var handle: OpaquePointer?
    XCTAssertEqual(sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &handle), SQLITE_OK)
    defer { sqlite3_close(handle) }
    XCTAssertEqual(sqlite3_exec(handle, "PRAGMA user_version = \(version)", nil, nil, nil), SQLITE_OK)
}
final class UIImplementationTests: XCTestCase {
    private var model: TeamModel { TeamModel(provider: .codex, model: "gpt-worker-fixture", source: "IN-MEMORY TEST") }
    private func fixture() throws -> URL {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("UI worker fixture \(UUID())")
        for name in Set(Workspace.markers + UIWorkerContract.sources) {
            let target = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: repo.appendingPathComponent(name), to: target)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }; return root
    }
    private func prepare(_ service: UIImplementationService) async throws -> UIWorkerReview {
        try await service.prepare(brief: UIWorkerContract.brief, model: model, executable: "/usr/bin/false")
    }
    func testReviewCancelSupersedeReopenAndChangedBaseCannotCallModel() async throws {
        let root = try fixture(), client = WorkerFixtureClient(), service = UIImplementationService(root: root, client: client)
        let old = try await prepare(service); XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("local-data").path))
        let fresh = try await prepare(service)
        do { _ = try await service.generate(old); XCTFail("Superseded approval") } catch { }
        await service.revoke(fresh.id)
        do { _ = try await service.generate(fresh); XCTFail("Cancelled approval") } catch { }
        let next = try await prepare(service)
        try Data("changed".utf8).write(to: root.appendingPathComponent("macOS/BeanieKit/UIWorkerDesign.swift"))
        do { _ = try await service.generate(next); XCTFail("Changed base") } catch { }
        let reopened = UIImplementationService(root: root, client: client)
        do { _ = try await reopened.generate(next); XCTFail("Restored approval") } catch { }
        let calls = await client.count(); XCTAssertEqual(calls, 0)
    }
    func testOneApprovedGenerationCreatesAnIsolatedPatchAndSeparateBuildReview() async throws {
        let root = try fixture(), client = WorkerFixtureClient(), backend = WorkerFixtureBackend(), service = UIImplementationService(root: root, client: client, backend: backend)
        let before = try UIWorkerContract.sourceHashes(root: root), plan = try await prepare(service), result = try await service.generate(plan)
        XCTAssertEqual(result.state, "awaitingBuild"); XCTAssertEqual(result.tokens, 42)
        XCTAssertEqual(try UIWorkerContract.sourceHashes(root: root), before)
        let patch = try String(contentsOf: root.appendingPathComponent(result.folder + "/change.patch"))
        XCTAssertTrue(patch.contains("--- a/macOS/BeanieKit/UIWorkerDesign.swift")); XCTAssertFalse(patch.contains("Guardian"))
        do { _ = try await service.generate(plan); XCTFail("Replay") } catch { }
        let review = try await service.prepareBuild(result.id); XCTAssertEqual(review.patch, patch)
        await service.revoke(review.id)
        do { _ = try await service.build(review); XCTFail("Cancelled build") } catch { }
        let rebuiltReview = try await service.prepareBuild(result.id), built = try await service.build(rebuiltReview)
        XCTAssertEqual(built.state, "built")
        do { _ = try await service.build(rebuiltReview); XCTFail("Build replay") } catch { }
        do { _ = try await service.preview(built.id); XCTFail("Mock build is not compiled preview evidence") } catch { }
        let reopened = UIImplementationService(root: root, client: client)
        let history = try await reopened.jobs(); XCTAssertEqual(history.map(\.id), [built.id]); XCTAssertEqual(history[0].state, "built")
        do { _ = try await reopened.build(rebuiltReview); XCTFail("Restored build approval") } catch { }
        let calls = await client.count(), builds = await backend.count(); XCTAssertEqual(calls, 1); XCTAssertEqual(builds, 1)
    }
    func testValidLateWorkerReplyRetainsEvidenceButCannotStageBuildOrReplayApproval() async throws {
        let root = try fixture(), client = WorkerFixtureClient(deadlineExceeded: true), service = UIImplementationService(root: root, client: client)
        let plan = try await prepare(service), result = try await service.generate(plan)
        XCTAssertEqual(result.state, "failed"); XCTAssertEqual(result.tokens, 42); XCTAssertFalse(result.response.isEmpty)
        XCTAssertTrue(result.message.contains("deadline")); XCTAssertNil(result.style); XCTAssertNil(result.manifestHash)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(result.folder + "/manifest.json").path))
        do { _ = try await service.prepareBuild(result.id); XCTFail("Late reply created a build review") } catch {}
        do { _ = try await service.generate(plan); XCTFail("Expired one-use request replayed") } catch {}
        let calls = await client.count(); XCTAssertEqual(calls, 1)
    }
    func testWorkerFreezesDeadlineBeforeChildTaskAndRechecksBeforeStaging() async throws {
        for delayed in [true,false] {
            let root = try fixture(), clock = DeadlineTestClock(), client = WorkerDeadlineClockClient(clock, delayedStart: delayed)
            let service = UIImplementationService(root: root, client: client, now: clock.read)
            let review = try await prepare(service), result = try await service.generate(review)
            XCTAssertEqual(result.state,"failed"); XCTAssertTrue(result.message.contains("deadline")); XCTAssertNil(result.style)
            if !delayed { XCTAssertEqual(result.response,"Valid bounded late worker evidence"); XCTAssertEqual(result.tokens,19) }
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("local-data/roundtable/team-turns").path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(result.folder + "/manifest.json").path))
            do { _ = try await service.generate(review); XCTFail("Worker approval replayed after expiry") } catch {}
        }
    }
    func testChangedPatchManifestFIFOAndBaseBlockBuildReview() async throws {
        for mode in ["patch", "manifest", "fifo", "base"] {
            let root = try fixture(), service = UIImplementationService(root: root, client: WorkerFixtureClient())
            let result = try await service.generate(prepare(service)), file = root.appendingPathComponent(result.folder + "/" + (mode == "manifest" ? "manifest.json" : "change.patch"))
            if mode == "fifo" { try FileManager.default.removeItem(at: file); XCTAssertEqual(mkfifo(file.path, 0o600), 0) }
            else if mode == "base" { try Data("changed".utf8).write(to: root.appendingPathComponent("macOS/BeanieKit/UIWorkerDesign.swift")) }
            else { try Data("changed".utf8).write(to: file) }
            do { _ = try await service.prepareBuild(result.id); XCTFail("Changed evidence") } catch { }
        }
    }
    func testUnknownCappedOversizedInvalidAndInjectedRepliesStopWithoutStaging() async throws {
        let valid = "{\"version\":1,\"headline\":\"Hi\",\"subtitle\":\"Preview\",\"layout\":\"split\",\"density\":\"compact\",\"accent\":\"teal\",\"butlerSize\":64}"
        for client in [WorkerFixtureClient(text: valid, tokens: nil), WorkerFixtureClient(text: valid, limited: true), WorkerFixtureClient(text: valid, tokens: 200001), WorkerFixtureClient(text: String(repeating: "x", count: 4001)), WorkerFixtureClient(text: "```json\n" + valid + "\n```"), WorkerFixtureClient(text: valid.dropLast() + ",\"command\":\"touch x\"}")] {
            let root = try fixture(), service = UIImplementationService(root: root, client: client)
            let result = try await service.generate(prepare(service)); XCTAssertEqual(result.state, "failed")
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(result.folder).path))
            let calls = await client.count(); XCTAssertEqual(calls, 1)
        }
    }
    func testCancellationIsSavedAndReopenCannotRestart() async throws {
        let root = try fixture(), client = WorkerFixtureClient(), service = UIImplementationService(root: root, client: client)
        await client.setupPause(); let plan = try await prepare(service)
        let task = Task { try await service.generate(plan) }
        for _ in 0..<100 { if await client.count() == 1 { break }; try await Task.sleep(for: .milliseconds(10)) }
        task.cancel(); let result = try await task.value; XCTAssertEqual(result.state, "cancelled")
        let reopened = UIImplementationService(root: root, client: client), values = try await reopened.jobs()
        XCTAssertEqual(values.first?.state, "cancelled")
        do { _ = try await reopened.generate(plan); XCTFail("Resumed cancelled run") } catch { }
        let calls = await client.count(); XCTAssertEqual(calls, 1)
    }
    func testInterruptedRecordsNormalizeWithoutRunningModelsOrBuilds() async throws {
        let root = try fixture(), client = WorkerFixtureClient(), service = UIImplementationService(root: root, client: client)
        let review = try await prepare(service); _ = try await RoundtableStore(root: root).saveUIWorkerJob(review.job)
        let reopened = UIImplementationService(root: root, client: client), values = try await reopened.jobs()
        XCTAssertEqual(values.first?.state, "interrupted"); let calls = await client.count(); XCTAssertEqual(calls, 0)
        do { _ = try await reopened.prepareBuild(review.job.id); XCTFail("Interrupted build allowed") } catch { }
    }
    func testUnsavedResultRetainedAndExplicitPersistenceRetryDoesNotRepeatModel() async throws {
        let root = try fixture(), client = WorkerFixtureClient(), backend = WorkerFixtureBackend(corruptAfterStage: true), service = UIImplementationService(root: root, client: client, backend: backend)
        do { _ = try await service.generate(prepare(service)); XCTFail("Save should fail on future database version") } catch { }
        let unsaved = await service.hasUnsavedResult(); XCTAssertTrue(unsaved)
        let values = try await service.jobs(); XCTAssertEqual(values.first?.state, "awaitingBuild"); XCTAssertFalse(values[0].response.isEmpty)
        try workerSchema(root, 7); try await service.retryPersistence()
        let pending = await service.hasUnsavedResult(); XCTAssertFalse(pending)
        let history = try await service.jobs(); XCTAssertEqual(history.first?.state, "awaitingBuild")
        let calls = await client.count(); XCTAssertEqual(calls, 1)
    }
    func testRevisionOverflowAndLibraryCapCannotStartAnotherCall() async throws {
        let root = try fixture(), client = WorkerFixtureClient(), service = UIImplementationService(root: root, client: client), store = RoundtableStore(root: root)
        var job = try await prepare(service).job; job.revision = Int.max; XCTAssertThrowsError(try job.validate()); job.revision = 0
        for _ in 0..<20 { job.id = UUID(); _ = try await store.saveUIWorkerJob(job) }
        do { _ = try await service.generate(prepare(service)); XCTFail("Library cap ignored") } catch { }
        let calls = await client.count(); XCTAssertEqual(calls, 0)
    }
    func testStyleStrictFieldsAndByteBounds() throws {
        var value = UIWorkerStyle(headline: "Hello", subtitle: "World", layout: "split", density: "compact", accent: "teal", butlerSize: 64)
        try value.validate(); value.headline = String(repeating: "é", count: 49); XCTAssertThrowsError(try value.validate())
        value.headline = "Hi\nthere"; XCTAssertThrowsError(try value.validate())
        value.headline = "Hello"; value.butlerSize = 2000; XCTAssertThrowsError(try value.validate())
        XCTAssertLessThan(UIWorkerContract.prompt(UIWorkerContract.brief).utf8.count, 4096)
    }
    func testExactLegacyAndAnimatedContractsRejectPartialHybridAndUnknownSources() throws {
        func hashes(_ names:[String])->[String:String] {Dictionary(uniqueKeysWithValues:names.map {($0,String(repeating:"a",count:64))})}
        var job=UIWorkerJob(id:UUID(),brief:"A local fixture",model:model,sources:hashes(UIWorkerContract.legacySources))
        XCTAssertEqual(job.rendererVersion,1);XCTAssertNoThrow(try job.validate())
        XCTAssertFalse(String(decoding:try JSONEncoder().encode(job),as:UTF8.self).contains("rendererVersion"),"No new field is silently dropped by an older writer")
        job.sources=hashes(UIWorkerContract.legacyAnimatedSources);XCTAssertEqual(job.rendererVersion,2);XCTAssertNoThrow(try job.validate())
        XCTAssertEqual(UIWorkerContract.builtFiles(version:2).count,6)
        job.sources=hashes(UIWorkerContract.greetingSources);XCTAssertEqual(job.rendererVersion,3);XCTAssertNoThrow(try job.validate())
        job.sources=hashes(UIWorkerContract.riggedSources);XCTAssertEqual(job.rendererVersion,4);XCTAssertNoThrow(try job.validate())
        job.sources=hashes(UIWorkerContract.contactSources);XCTAssertEqual(job.rendererVersion,5);XCTAssertNoThrow(try job.validate())
        job.sources=hashes(UIWorkerContract.attachedSources);XCTAssertEqual(job.rendererVersion,6);XCTAssertNoThrow(try job.validate())
        XCTAssertEqual(UIWorkerContract.currentRendererVersion,3)
        XCTAssertEqual(UIWorkerContract.sources,UIWorkerContract.greetingSources)
        XCTAssertEqual(UIWorkerContract.rendererVersion(Set(UIWorkerContract.sources)),3)
        XCTAssertEqual(UIWorkerContract.builtFiles(version:4).count,7)
        XCTAssertEqual(UIWorkerContract.builtFiles(version:3).count,7)
        job.sources.removeValue(forKey:"macOS/BeanieKit/Resources/ButlerGreeting-v3.png")
        XCTAssertNil(job.rendererVersion);XCTAssertThrowsError(try job.validate())
        job.sources=hashes(UIWorkerContract.sources);job.sources["../private-file"]=String(repeating:"a",count:64)
        XCTAssertThrowsError(try job.validate())
    }
    func testArtworkChangeRevokesReviewedWorkerBeforeAnyModelCall() async throws {
        let root=try fixture(),client=WorkerFixtureClient(),service=UIImplementationService(root:root,client:client)
        let review=try await prepare(service)
        try Data("changed artwork".utf8).write(to:root.appendingPathComponent("macOS/BeanieKit/Resources/ButlerGreeting-v4.png"))
        do {_ = try await service.generate(review);XCTFail("Changed art reused an old approval")}catch {}
        let calls=await client.count();XCTAssertEqual(calls,0)
        XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent(review.job.folder).path))
    }
    func testLegacyBuiltPreviewRemainsReadableWithoutRewritingRecordOrGrantingApproval() async throws {
        let root=try fixture(),backend=UIWorkerBackend(),store=RoundtableStore(root:root),client=WorkerFixtureClient()
        let selection=Dictionary(uniqueKeysWithValues:UIWorkerContract.legacySources.map {($0,"")})
        var job=UIWorkerJob(id:UUID(),brief:"Legacy original-art preview",model:model,sources:try UIWorkerContract.sourceHashes(root:root,matching:selection))
        job.style=UIWorkerStyle(headline:"Legacy appearance",subtitle:"Frozen original portrait",layout:"split",density:"compact",accent:"teal",butlerSize:64)
        job.manifestHash=try await backend.perform(root:root,job:job,action:"stage")
        let folder=root.appendingPathComponent(job.folder),app=folder.appendingPathComponent("UIWorkerPreview.app")
        try FileManager.default.createDirectory(at:app.appendingPathComponent("Contents/MacOS"),withIntermediateDirectories:true)
        try FileManager.default.createDirectory(at:app.appendingPathComponent("Contents/Resources"),withIntermediateDirectories:true)
        // Evidence-only fixture. The preview verifier must never execute this file.
        try Data("NOT AN EXECUTABLE; legacy preview verification fixture".utf8).write(to:app.appendingPathComponent("Contents/MacOS/UIWorkerPreview"))
        try Data("fixture metadata".utf8).write(to:app.appendingPathComponent("Contents/Info.plist"))
        try Data(contentsOf:folder.appendingPathComponent("Butler.png")).write(to:app.appendingPathComponent("Contents/Resources/Butler.png"))
        let files=try Dictionary(uniqueKeysWithValues:UIWorkerContract.builtFiles(version:1).map {name in (name,UIWorkerContract.hash(try Data(contentsOf:folder.appendingPathComponent(name))))})
        let receipt=try JSONSerialization.data(withJSONObject:["version":1,"id":job.id.uuidString,"files":files])
        try receipt.write(to:folder.appendingPathComponent("build-receipt.json"));job.buildHash=UIWorkerContract.hash(receipt);job.state="built"
        let saved=try await store.saveUIWorkerJob(job)
        let service=UIImplementationService(root:root,client:client)
        let preview=try await service.preview(saved.id);XCTAssertEqual(preview,saved)
        let listed=try await service.jobs();XCTAssertEqual(listed,[saved])
        let reread=try await store.uiWorkerJobs();XCTAssertEqual(reread,[saved])
        let calls=await client.count();XCTAssertEqual(calls,0)
        do {_ = try await service.prepareBuild(saved.id);XCTFail("Built history restored permission")}catch {}
        XCTAssertEqual(try Data(contentsOf:folder.appendingPathComponent("build-receipt.json")),receipt)
    }

}
