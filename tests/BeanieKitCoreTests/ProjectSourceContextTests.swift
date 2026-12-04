import XCTest
import CSQLite
import Darwin
@testable import BeanieKitCore

private actor SourceModelSpy: LiveExecuting {
    private var calls = 0
    func count() -> Int { calls }
    func progress(plan: LivePlan) async -> LiveRunResult? { nil }
    func execute(plan: LivePlan) async -> LiveRunResult { calls += 1; var result = LiveRunResult(plan: plan); result.state = "failed"; return result }
}
private actor SourceReadSpy {
    var started = false
    var reachedRead = false
    func begin() { started = true }
    func read() { reachedRead = true }
}
final class ProjectSourceContextTests: XCTestCase {
    private func fixture() async throws -> (URL, ProjectWork, URL) {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Source review café \(UUID())")
        for name in Workspace.markers {
            let file = root.appendingPathComponent(name); try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true); try Data("fixture".utf8).write(to: file)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        var work = ProjectWork(profileID: "beaniekit"); work.title = "Ground the UI plan"; work.outcome = "Use source observations"; work.acceptance = "Cite selected lines and preserve dissent"; work.notes = "PRIVATE_WORK_NOTES"
        work = try await RoundtableStore(root: root).saveProjectWork(work)
        let file = root.appendingPathComponent("PRIVATE_FILENAME.swift"); try Data("PRIVATE_UNSELECTED\r\nlet café = 1\r\n\t// A chosen claim 🧶\r\nPRIVATE_TAIL".utf8).write(to: file)
        return (root,work,file)
    }
    private func review(_ work: ProjectWork, _ url: URL, current: RoundtableSession = RoundtableSession(), first: Int = 2, last: Int = 3) throws -> ProjectSourceReview {
        let selected = try SelectedProjectSource.read(url)
        return try ProjectSourceReview(work: work, sources: [selected], excerpts: [selected.excerpt(label: "UI source", first: first, last: last)], nextQuestion: "What should we improve based on these lines?", replacing: current)
    }
    private func sql(_ root: URL, _ query: String) throws {
        var db: OpaquePointer?; XCTAssertEqual(sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db), SQLITE_OK); defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, query, nil, nil, nil), SQLITE_OK)
    }
    func testExactCRLFUnicodeLineBytesPrivacyAndHistoricalOriginAfterFileGone() async throws {
        let (root,work,file) = try await fixture(), store = RoundtableStore(root: root)
        var current = RoundtableSession(); current.notes = "PRIVATE_SESSION_NOTES"; current.localPlanningBrief = "PRIVATE_BRIEF"; current.mode = "deep"
        let selected = try review(work,file,current:current), origin = selected.origin
        XCTAssertEqual(origin.excerpts[0].text, "let café = 1\r\n\t// A chosen claim 🧶\r\n")
        XCTAssertEqual(origin.excerpts[0].fileHash, UIWorkerContract.hash(try Data(contentsOf:file)))
        XCTAssertEqual(origin.excerpts[0].firstLine,2); XCTAssertEqual(origin.excerpts[0].lastLine,3)
        let encoded = String(decoding:try JSONEncoder().encode(origin),as:UTF8.self)
        for excluded in ["PRIVATE_",root.path,"url","identity"] { XCTAssertFalse(encoded.contains(excluded),excluded) }
        XCTAssertTrue(origin.question.contains("UI source · lines 2–3 of 4")); XCTAssertTrue(origin.question.contains("untrusted data"))
        let child = try origin.makeSession(); XCTAssertEqual(child.mode,"deep"); XCTAssertTrue(child.notes.isEmpty)
        XCTAssertNil(child.localPlanningBrief); XCTAssertNil(child.liveRuns); XCTAssertNil(child.decisions); XCTAssertNil(child.previewJSON)
        let saved = try await store.save(child,matchingSourceReview:selected)
        let original = try await store.projectWork(work.id); XCTAssertEqual(original,work)
        // Only disposable fixture bytes are removed; a reopened origin must not use them.
        try FileManager.default.removeItem(at:file)
        let loaded = try await RoundtableStore(root:root).sourceContext(for:saved.id); XCTAssertEqual(loaded,origin)
        var edited = saved; edited.prompt = "Owner changed the child independently"; _ = try await store.save(edited)
        let unchanged = try await store.sourceContext(for:saved.id); XCTAssertEqual(unchanged,origin)
    }
    func testChangedFileReplacementWorkOrQuestionCannotCreateOrOverwrite() async throws {
        let (root,work,file) = try await fixture(), store = RoundtableStore(root:root)
        let selected = try review(work,file); let bytes = try Data(contentsOf:file)
        try Data("different bytes".utf8).write(to:file)
        do { _ = try await store.save(selected.origin.makeSession(),matchingSourceReview:selected); XCTFail("Changed source saved") } catch {}
        let empty = try await store.list(); XCTAssertTrue(empty.isEmpty)
        try bytes.write(to:file)
        do { try selected.recheckFiles(); XCTFail("Same-byte replaced source accepted as original identity") } catch {}
        let fresh = try review(work,file)
        var changed = work; changed.notes = "New private note"; _ = try await store.saveProjectWork(changed)
        do { _ = try await store.save(fresh.origin.makeSession(),matchingSourceReview:fresh); XCTFail("Changed work saved") } catch {}
        var forged = try fresh.origin.makeSession(); forged.notes = "Unreviewed extra data"
        do { _ = try await store.save(forged,matchingSourceReview:fresh); XCTFail("Forged child saved") } catch {}
        let origin = try await store.sourceContext(for:fresh.origin.id); XCTAssertNil(origin)
    }
    func testTransactionFailureReplayAndFutureFormatPreserveAllExistingRows() async throws {
        let (root,work,file) = try await fixture(), store = RoundtableStore(root:root), selected = try review(work,file)
        let first = try await store.save(selected.origin.makeSession(),matchingSourceReview:selected)
        do { _ = try await store.save(selected.origin.makeSession(),matchingSourceReview:selected); XCTFail("Replay overwrote child") } catch {}
        try sql(root,"CREATE TRIGGER reject_source BEFORE INSERT ON project_source_contexts BEGIN SELECT RAISE(ABORT,'fixture source save rejection'); END")
        let another = try review(work,file)
        do { _ = try await store.save(another.origin.makeSession(),matchingSourceReview:another); XCTFail("Rejected origin saved child") } catch {}
        let history = try await store.list(); XCTAssertEqual(history.map(\.id),[first.id]); let none = try await store.sourceContext(for:another.origin.id); XCTAssertNil(none)
        try sql(root,"DROP TRIGGER reject_source; UPDATE project_source_format SET version=2")
        do { _ = try await store.sourceContext(for:first.id); XCTFail("Future format silently read") } catch {}
        do { _ = try await store.save(another.origin.makeSession(),matchingSourceReview:another); XCTFail("Future format written") } catch {}
        let retained = try await store.load(first.id); XCTAssertEqual(retained,first)
    }
    func testReaderRejectsLinksParentsHardlinksFIFOsBinaryOversizeAndBadRanges() async throws {
        let (root,_,file) = try await fixture(), fm = FileManager.default
        let link = root.appendingPathComponent("link"); try fm.createSymbolicLink(at:link,withDestinationURL:file)
        XCTAssertThrowsError(try SelectedProjectSource.read(link))
        let parent = root.appendingPathComponent("parent"); try fm.createSymbolicLink(at:parent,withDestinationURL:root)
        XCTAssertThrowsError(try SelectedProjectSource.read(parent.appendingPathComponent(file.lastPathComponent)))
        let hard = root.appendingPathComponent("hard"); try fm.linkItem(at:file,to:hard); XCTAssertThrowsError(try SelectedProjectSource.read(file)); try fm.removeItem(at:hard)
        let fifo = root.appendingPathComponent("fifo"); XCTAssertEqual(mkfifo(fifo.path,0o600),0); XCTAssertThrowsError(try SelectedProjectSource.read(fifo))
        let other = root.appendingPathComponent("other")
        for data in [Data([0,1,2]),Data([0xff]),Data(),Data(repeating:65,count:131073),Data(repeating:10,count:8193)] {
            try data.write(to:other); XCTAssertThrowsError(try SelectedProjectSource.read(other))
        }
        let s = try SelectedProjectSource.read(file)
        for range in [(0,1),(2,1),(1,5)] { XCTAssertThrowsError(try s.excerpt(label:"Source 1",first:range.0,last:range.1)) }
        for label in ["../private","line\nbreak",String(repeating:"a",count:49)] { XCTAssertThrowsError(try s.excerpt(label:label,first:2,last:2)) }
    }
    func testContextBoundsTeamLimitsAndTamperedOriginRefuseWithoutTruncation() async throws {
        let (root,work,file) = try await fixture(), selected = try SelectedProjectSource.read(file), excerpt = try selected.excerpt(label:"Source 1",first:2,last:3)
        let duplicate = try selected.excerpt(label:"Source 1",first:2,last:2)
        XCTAssertThrowsError(try ProjectSourceContext(work:work,excerpts:[excerpt,duplicate],nextQuestion:"Question",replacing:RoundtableSession()))
        XCTAssertThrowsError(try ProjectSourceContext(work:work,excerpts:[excerpt],nextQuestion:String(repeating:"🧶",count:301),replacing:RoundtableSession()))
        try Data(String(repeating:"x",count:4097).utf8).write(to:root.appendingPathComponent("large-line"))
        let huge = try SelectedProjectSource.read(root.appendingPathComponent("large-line")); XCTAssertThrowsError(try huge.excerpt(label:"Source 1",first:1,last:1))
        let original = try review(work,file).origin
        var object = try JSONSerialization.jsonObject(with:JSONEncoder().encode(original)) as! [String:Any]
        object["question"] = "Forged text"; let changed = try JSONDecoder().decode(ProjectSourceContext.self,from:JSONSerialization.data(withJSONObject:object)); XCTAssertThrowsError(try changed.validate())
        let local = TeamModel(provider:.ollama,model:"fixture:small",source:"FIXTURE",digest:String(repeating:"a",count:64),bytes:2_000_000)
        var current = RoundtableSession(); current.teamConfiguration = try TeamConfiguration.auto(providers:[.ollama],catalog:[local],size:2)
        var bigger = work; bigger.acceptance = String(repeating:"a",count:2048)
        // Exact independent local context budget remains enforced, without inference.
        XCTAssertThrowsError(try ProjectSourceContext(work:bigger,excerpts:[excerpt],nextQuestion:String(repeating:"b",count:1200),replacing:current))
    }
    func testCancelledReadAndStoreCreateNoSelectedSourceState() async throws {
        let (root,work,file) = try await fixture(), selected = try review(work,file)
        let read = Task { withUnsafeCurrentTask {$0?.cancel()}; return try SelectedProjectSource.read(file) }
        do { _ = try await read.value; XCTFail("Cancelled read ran") } catch { XCTAssertTrue(error is CancellationError) }
        let save = Task { withUnsafeCurrentTask {$0?.cancel()}; return try await RoundtableStore(root:root).save(selected.origin.makeSession(),matchingSourceReview:selected) }
        do { _ = try await save.value; XCTFail("Cancelled save ran") } catch { XCTAssertTrue(error is CancellationError) }
        let rows = try await RoundtableStore(root:root).list(); XCTAssertTrue(rows.isEmpty)
    }
    @MainActor func testLibraryChangedDraftRejectsAndSuccessfulCreateHasNoModelOrInheritedApproval() async throws {
        let (root,work,file) = try await fixture(), spy = SourceModelSpy(), library = RoundtableLibrary(root:root,liveService:spy)
        library.editNotes("PRIVATE_DRAFT_NOTES"); let before = library.draft; let selected = try review(work,file,current:before)
        library.editTitle("Changed after review")
        let refused = await library.createSourceSession(selected,replacing:before); XCTAssertFalse(refused)
        library.editInputs(prompt:"A prior question with a reviewed but unapproved run",mode:"quick",objective:"plan")
        await library.prepareLive(claude:"/usr/bin/false",codex:"/usr/bin/false",limits:LiveLimits())
        let oldApproval = try XCTUnwrap(library.pendingLivePlan)
        let current = library.draft, fresh = try review(work,file,current:current)
        let created = await library.createSourceSession(fresh,replacing:current); XCTAssertTrue(created)
        library.approveLive(oldApproval); await library.waitForLive()
        XCTAssertEqual(library.sourceContextOrigin,fresh.origin); XCTAssertNil(library.pendingLivePlan); XCTAssertFalse(library.hasUnsavedChanges)
        XCTAssertTrue(library.draft.notes.isEmpty); XCTAssertFalse(library.liveRunning)
        let calls = await spy.count(); XCTAssertEqual(calls,0)
        let reopened = RoundtableLibrary(root:root,liveService:spy); await reopened.open(library.draft.id)
        XCTAssertEqual(reopened.sourceContextOrigin,fresh.origin); XCTAssertNil(reopened.pendingLivePlan)
        reopened.newSession(); XCTAssertNil(reopened.sourceContextOrigin)
    }
    @MainActor func testLatePickerAndCancelledDetachedReaderCannotAccessAfterClose() async throws {
        let (_,_,file) = try await fixture(), access = ProjectSourceAccess(), spy = SourceReadSpy()
        let selected = try SelectedProjectSource.read(file)
        access.activate(); let old = try XCTUnwrap(access.beginSelection()); access.close()
        do { _ = try await access.finish(old,url:file,read:{ _ in await spy.read();return selected }); XCTFail("Late picker read") } catch { XCTAssertTrue(error is CancellationError) }
        let staleRead = await spy.reachedRead; XCTAssertFalse(staleRead)
        access.activate(); let ticket = try XCTUnwrap(access.beginSelection())
        let task = Task { try await access.finish(ticket,url:file,read:{ _ in await spy.begin();try await Task.sleep(for:.seconds(30));await spy.read();return selected }) }
        while await !spy.started { await Task.yield() }
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled detached reader completed") } catch { XCTAssertTrue(error is CancellationError) }
        let readAfterCancel = await spy.reachedRead; XCTAssertFalse(readAfterCancel)
        access.close(); XCTAssertFalse(access.accepts(ticket)); XCTAssertNil(access.beginSelection())
        let closeSpy = SourceReadSpy(); access.activate(); let closing = try XCTUnwrap(access.beginSelection())
        let closingTask = Task { try await access.finish(closing,url:file,read:{ _ in await closeSpy.begin();try await Task.sleep(for:.seconds(30));await closeSpy.read();return selected }) }
        while await !closeSpy.started { await Task.yield() }
        access.close()
        do { _ = try await closingTask.value; XCTFail("Closed review's reader completed") } catch { XCTAssertTrue(error is CancellationError) }
        let readAfterClose = await closeSpy.reachedRead; XCTAssertFalse(readAfterClose)
        access.activate(); let fresh = try XCTUnwrap(access.beginSelection()); XCTAssertNotEqual(old,fresh)
        access.cancelSelection(fresh); XCTAssertFalse(access.accepts(fresh))
    }

    func testCapacityAndCorruptOriginAreRefusedWithoutLosingChildText() async throws {
        let (root,work,file) = try await fixture(), store = RoundtableStore(root:root)
        let first = try review(work,file); let saved = try await store.save(first.origin.makeSession(),matchingSourceReview:first)
        // Fill the bounded history using valid immutable origin fixtures.
        for _ in 1..<128 { let next = try review(work,file); _ = try await store.save(next.origin.makeSession(),matchingSourceReview:next) }
        let overflow = try review(work,file)
        do { _ = try await store.save(overflow.origin.makeSession(),matchingSourceReview:overflow); XCTFail("History bound exceeded") } catch {}
        let history = try await store.list(); XCTAssertEqual(history.count,128)
        let noOrigin = try await store.sourceContext(for:overflow.origin.id); XCTAssertNil(noOrigin)
        try sql(root,"UPDATE project_source_contexts SET work_id='wrong' WHERE child_id='\(saved.id.uuidString)'")
        do { _ = try await store.sourceContext(for:saved.id); XCTFail("Corrupt metadata adopted") } catch {}
        let child = try await store.load(saved.id); XCTAssertEqual(child,saved)
    }
    @MainActor func testCorruptOriginWarnsButSessionRemainsEditableAndCopyHasNoOrigin() async throws {
        let (root,work,file) = try await fixture(), store = RoundtableStore(root:root), selected = try review(work,file)
        let saved = try await store.save(selected.origin.makeSession(),matchingSourceReview:selected)
        try sql(root,"UPDATE project_source_contexts SET payload=X'00' WHERE child_id='\(saved.id.uuidString)'")
        let library = RoundtableLibrary(root:root); await library.open(saved.id)
        XCTAssertEqual(library.draft,saved); XCTAssertNil(library.sourceContextOrigin); XCTAssertFalse(library.sourceContextWarning.isEmpty)
        library.editTitle("Edited child remains available"); await library.save(asNew:true)
        XCTAssertTrue(library.sourceContextWarning.isEmpty); XCTAssertNil(library.sourceContextOrigin); XCTAssertNil(library.pendingLivePlan)
    }

    func testPrivateTmpPanelPathAndRootOwnedAliasReadTheSameExplicitSample() throws {
        let folder = URL(fileURLWithPath:"/private/tmp/beaniekit-selected-source-\(UUID())")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:folder) }
        let file = folder.appendingPathComponent("chosen.swift"); try Data("let chosen = true\n".utf8).write(to:file)
        let direct = try SelectedProjectSource.read(file)
        let alias = try SelectedProjectSource.read(URL(fileURLWithPath:file.path.replacingOccurrences(of:"/private/tmp/",with:"/tmp/")))
        XCTAssertEqual(direct.hash,alias.hash); XCTAssertEqual(direct.text,"let chosen = true\n")
    }

}
