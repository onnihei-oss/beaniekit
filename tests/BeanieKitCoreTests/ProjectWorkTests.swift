import XCTest
import CSQLite
@testable import BeanieKitCore

final class ProjectWorkTests: XCTestCase {
    private func root() throws -> URL {
        let root=URL(fileURLWithPath:NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Work café \(UUID())")
        for marker in Workspace.markers {
            let p=root.appendingPathComponent(marker);try FileManager.default.createDirectory(at:p.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data("Offline marker; never executed".utf8).write(to:p)
        }
        return root
    }
    private func work(_ profile:String="beaniekit") -> ProjectWork {
        var value=ProjectWork(profileID:profile);value.title="Compact preview readability";value.outcome="Make the approval action reachable";value.acceptance="Check the narrow native window and keyboard dismissal";return value
    }
    private func sql(_ root:URL,_ sql:String)throws {
        var db:OpaquePointer?;XCTAssertEqual(sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path,&db),SQLITE_OK)
        defer {sqlite3_close(db)};XCTAssertEqual(sqlite3_exec(db,sql,nil,nil,nil),SQLITE_OK)
    }
    private func altered(_ work:ProjectWork,_ edit: (inout [String:Any])->Void)throws->ProjectWork {
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(work)) as? [String:Any]);edit(&object)
        return try JSONDecoder().decode(ProjectWork.self,from:JSONSerialization.data(withJSONObject:object))
    }
    // These byte/hash fixtures are deliberately non-executable. They prove evidence
    // verification/storage behavior, not native compilation; that is a separate UI test.
    private func build(_ root:URL, renderer:Int=1) async throws -> UIWorkerJob {
        let sources=renderer==6 ? UIWorkerContract.attachedSources : renderer==5 ? UIWorkerContract.contactSources : renderer==4 ? UIWorkerContract.riggedSources : renderer==3 ? UIWorkerContract.greetingSources : renderer==2 ? UIWorkerContract.legacyAnimatedSources : UIWorkerContract.legacySources
        var job=UIWorkerJob(id:UUID(),brief:"Evidence-only appearance fixture",model:TeamModel(provider:.codex,model:"gpt-work-fixture",source:"offline"),sources:Dictionary(uniqueKeysWithValues:sources.map {($0,String(repeating:"a",count:64))}))
        job.style=UIWorkerStyle(headline:"Readable controls",subtitle:"A local evidence fixture",layout:"split",density:"compact",accent:"teal",butlerSize:64)
        let folder=root.appendingPathComponent(job.folder)
        func files(_ names:Set<String>)throws->[String:String] {
            var hashes:[String:String]=[:]
            for name in names {
                let p=folder.appendingPathComponent(name);try FileManager.default.createDirectory(at:p.deletingLastPathComponent(),withIntermediateDirectories:true)
                let data=Data(("NOT EXECUTABLE; evidence-only fixture: "+name).utf8);try data.write(to:p);hashes[name]=UIWorkerContract.hash(data)
            }
            return hashes
        }
        let inputs=try files(UIWorkerContract.stagedFiles(version:renderer)),outputs=try files(UIWorkerContract.builtFiles(version:renderer))
        let style=try JSONSerialization.jsonObject(with:JSONEncoder().encode(job.style))
        let manifest=try JSONSerialization.data(withJSONObject:["version":renderer,"style":style,"files":inputs])
        let receipt=try JSONSerialization.data(withJSONObject:["version":renderer,"files":outputs])
        try manifest.write(to:folder.appendingPathComponent("manifest.json"));try receipt.write(to:folder.appendingPathComponent("build-receipt.json"))
        job.manifestHash=UIWorkerContract.hash(manifest);job.buildHash=UIWorkerContract.hash(receipt);job.state="built"
        return try await RoundtableStore(root:root).saveUIWorkerJob(job)
    }
    private func linked(_ root:URL)async throws -> (ProjectWork,UIWorkerJob) {
        let job=try await build(root),store=RoundtableStore(root:root)
        var value=work();try value.attach(await ProjectBuildReference.checked(job.id,root:root))
        return (try await store.saveProjectWork(value),job)
    }
    func testLocalWorkRoundTripByProjectAndStaleSavePreservesNewerRecord()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)};let store=RoundtableStore(root:root)
        let empty=try await store.projectWorks("beaniekit");XCTAssertTrue(empty.isEmpty)
        var saved=try await store.saveProjectWork(work());XCTAssertEqual(saved.revision,1);XCTAssertEqual(saved.scopeVersion,1)
        let stale=saved;saved.notes="Local owner commentary";saved=try await store.saveProjectWork(saved)
        do {_ = try await store.saveProjectWork(stale);XCTFail("Stale work overwrote newer revision")}catch {}
        let loaded=try await RoundtableStore(root:root).projectWork(saved.id);XCTAssertEqual(loaded,saved)
        let other=try await store.projectWorks("game-prototype"),sessions=try await store.list();XCTAssertTrue(other.isEmpty);XCTAssertTrue(sessions.isEmpty)
        XCTAssertTrue(saved.summary.contains("Planned locally"))
    }
    func testSourceBriefCopiesOnlyCurrentCriteriaAndSelectedOwnerReviewAfterReopen() async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)};let store=RoundtableStore(root:root)
        var (value,job)=try await linked(root)
        value.notes="PRIVATE_SOURCE_WORK_NOTES";value=try await store.saveProjectWork(value)
        let review=try await ProjectWorkReview.prepare(value,root:root)
        value=try await store.saveProjectWork(review.assessed(verdict:.needsChanges,reason:"Current owner feedback",unresolved:"Unverified motion",nextStep:"Inspect contact"))
        let loaded=try await store.projectWork(value.id),saved=try XCTUnwrap(loaded)
        let brief=try ProjectSourceBrief(work:saved,includesReview:true)
        for text in [saved.title,saved.outcome,saved.acceptance,saved.id.uuidString,"Current owner feedback","Unverified motion","Inspect contact","not verified results","one separately selected file"] {XCTAssertTrue(brief.text.contains(text),text)}
        XCTAssertFalse(brief.text.contains("PRIVATE_"));XCTAssertFalse(brief.text.contains(job.id.uuidString));XCTAssertFalse(brief.text.contains(job.buildHash!))
        let plain=try ProjectSourceBrief(work:saved,includesReview:false);XCTAssertFalse(plain.text.contains("Current owner feedback"))
        try FileManager.default.moveItem(at:root.appendingPathComponent(job.folder),to:root.appendingPathComponent(job.folder+"-unavailable"))
        try await brief.recheck(root:root)
        let unchanged=try await store.projectWork(value.id),sources=try await store.sourcePatchJobs();XCTAssertEqual(unchanged,saved);XCTAssertTrue(sources.isEmpty)
    }
    func testSourceBriefRejectsUnsavedChangedAndHistoricalReview() async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)};let store=RoundtableStore(root:root)
        XCTAssertThrowsError(try ProjectSourceBrief(work:work(),includesReview:false))
        var saved=try await store.saveProjectWork(work());XCTAssertThrowsError(try ProjectSourceBrief(work:saved,includesReview:true))
        let brief=try ProjectSourceBrief(work:saved,includesReview:false)
        saved.notes="Excluded but changed";saved=try await store.saveProjectWork(saved)
        do {try await brief.recheck(root:root);XCTFail("Stale source task accepted")}catch {XCTAssertTrue(error.localizedDescription.contains("saved work changed"))}
        var (assessed,_)=try await linked(root);let review=try await ProjectWorkReview.prepare(assessed,root:root)
        assessed=try await store.saveProjectWork(review.assessed(verdict:.needsChanges,reason:"OLD_SOURCE_REVIEW",unresolved:"",nextStep:""))
        assessed.outcome += " updated";assessed=try await store.saveProjectWork(assessed)
        XCTAssertThrowsError(try ProjectSourceBrief(work:assessed,includesReview:true));XCTAssertFalse(try ProjectSourceBrief(work:assessed,includesReview:false).text.contains("OLD_SOURCE_REVIEW"))
    }
    func testSourceBriefRejectsWorkerControlBytesWithoutChangingThePreview() async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)};let store=RoundtableStore(root:root)
        let saved=try await store.saveProjectWork(work())
        for control in ["\u{001B}","\u{007F}","\u{0001}"] {
            for field in 0..<3 {
                var bad=saved
                if field==0 {bad.title += control}
                if field==1 {bad.outcome += control}
                if field==2 {bad.acceptance += control}
                XCTAssertTrue(try ProjectSourceBrief.previewText(work:bad,includesReview:false).contains(control))
                XCTAssertThrowsError(try ProjectSourceBrief(work:bad,includesReview:false))
            }
        }
        var ordinary=saved;ordinary.acceptance += "\tcheck\r\nnext line"
        XCTAssertTrue(try ProjectSourceBrief(work:ordinary,includesReview:false).text.contains("\tcheck\r\n"))
        var (assessed,_)=try await linked(root)
        for field in 0..<3 {
            let review=try await ProjectWorkReview.prepare(assessed,root:root)
            assessed=try await store.saveProjectWork(review.assessed(verdict:.needsChanges,reason:field==0 ? "reason\u{001B}":"reason",unresolved:field==1 ? "issue\u{001B}":"issue",nextStep:field==2 ? "next\u{001B}":"next"))
            XCTAssertTrue(try ProjectSourceBrief.previewText(work:assessed,includesReview:true).contains("\u{001B}"))
            XCTAssertThrowsError(try ProjectSourceBrief(work:assessed,includesReview:true))
            XCTAssertNoThrow(try ProjectSourceBrief(work:assessed,includesReview:false))
        }
    }
    func testSourceBriefExactUTF8LimitRetainsOversizedPreview() async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)};let store=RoundtableStore(root:root)
        var saved=try await store.saveProjectWork(work());saved.acceptance += "界"
        let length=try ProjectSourceBrief(work:saved,includesReview:false).text.utf8.count
        saved.acceptance += String(repeating:"x",count:2048-length);saved=try await store.saveProjectWork(saved)
        XCTAssertEqual(try ProjectSourceBrief(work:saved,includesReview:false).text.utf8.count,2048)
        saved.acceptance += "界";saved=try await store.saveProjectWork(saved)
        XCTAssertEqual(try ProjectSourceBrief.previewText(work:saved,includesReview:false).utf8.count,2051)
        XCTAssertThrowsError(try ProjectSourceBrief(work:saved,includesReview:false))
        let unchanged=try await store.projectWork(saved.id);XCTAssertEqual(unchanged,saved)
    }
    func testSourceBriefExcludesOriginalDecisionAndCancelsBeforeWorkspaceRead() async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)};let store=RoundtableStore(root:root)
        var session=RoundtableSession();session.prompt="PRIVATE_SOURCE_QUESTION";session.notes="PRIVATE_SESSION_NOTES"
        let decision=try RoundtableDecision(session:session,choice:"PRIVATE_CHOICE",rationale:"PRIVATE_REASON",dissent:"PRIVATE_DISSENT",nextSteps:"PRIVATE_NEXT")
        session.decisions=[decision];session=try await store.save(session)
        var value=work();try value.setDraftSource(ProjectDecisionReference(session:session,decisionID:decision.id))
        let saved=try await store.saveProjectWork(value),brief=try ProjectSourceBrief(work:saved,includesReview:false)
        XCTAssertFalse(brief.text.contains("PRIVATE_"));XCTAssertFalse(brief.text.contains(decision.id.uuidString))
        let absent=root.appendingPathComponent("never-opened")
        let task=Task {withUnsafeCurrentTask {$0?.cancel()};try await brief.recheck(root:absent)}
        do {try await task.value;XCTFail("Cancelled handoff read workspace")}catch {XCTAssertTrue(error is CancellationError)}
        XCTAssertFalse(FileManager.default.fileExists(atPath:absent.path))
    }
    func testAppearanceBriefIncludesOnlySelectedCurrentCriteriaAndOwnerFeedbackAfterReopen() async throws {
        let root=try root(); defer {try? FileManager.default.removeItem(at:root)}
        let store=RoundtableStore(root:root)
        var (value,job)=try await linked(root)
        value.notes="PRIVATE_WORK_COMMENTARY";value=try await store.saveProjectWork(value)
        let review=try await ProjectWorkReview.prepare(value,root:root)
        value=try await store.saveProjectWork(review.assessed(verdict:.needsChanges,reason:"Keep the palm attached",unresolved:"Motion quality remains open",nextStep:"Inspect the narrow preview"))
        let loaded=try await RoundtableStore(root:root).projectWork(value.id),reopened=try XCTUnwrap(loaded)
        let brief=try ProjectAppearanceBrief(work:reopened,includesReview:true)
        for text in [value.title,value.outcome,value.acceptance,value.id.uuidString,"Keep the palm attached","Motion quality remains open","Inspect the narrow preview"] {XCTAssertTrue(brief.text.contains(text))}
        XCTAssertFalse(brief.text.contains("PRIVATE_"));XCTAssertFalse(brief.text.contains(job.id.uuidString))
        XCTAssertFalse(brief.text.contains(job.buildHash!));XCTAssertTrue(brief.text.contains("not rechecked"))
        // Text handoff must not depend on or implicitly read linked artifact bytes.
        try FileManager.default.moveItem(at:root.appendingPathComponent(job.folder),to:root.appendingPathComponent(job.folder+"-unavailable"))
        try await brief.recheck(root:root)
        let withoutReview=try ProjectAppearanceBrief(work:reopened,includesReview:false)
        XCTAssertFalse(withoutReview.text.contains("Keep the palm attached"));XCTAssertTrue(withoutReview.text.contains(value.acceptance))
        let after=try await store.projectWork(value.id),jobs=try await store.uiWorkerJobs()
        XCTAssertEqual(after,value);XCTAssertEqual(jobs,[job])
    }
    func testAppearanceBriefRejectsUnsavedHistoricalReviewAndChangedSourceWithoutCopying() async throws {
        let root=try root(); defer {try? FileManager.default.removeItem(at:root)}
        XCTAssertThrowsError(try ProjectAppearanceBrief(work:work(),includesReview:false))
        let store=RoundtableStore(root:root)
        var saved=try await store.saveProjectWork(work())
        XCTAssertThrowsError(try ProjectAppearanceBrief(work:saved,includesReview:true))
        let brief=try ProjectAppearanceBrief(work:saved,includesReview:false)
        saved.notes="Private change after review";saved=try await store.saveProjectWork(saved)
        do {try await brief.recheck(root:root);XCTFail("A changed source was copied")} catch {XCTAssertTrue(error.localizedDescription.contains("saved work changed"))}
        XCTAssertEqual(brief.work.revision,1);XCTAssertFalse(brief.text.contains("Private change"))
        var (assessed,_)=try await linked(root)
        let review=try await ProjectWorkReview.prepare(assessed,root:root)
        assessed=try await store.saveProjectWork(review.assessed(verdict:.needsChanges,reason:"OLD_REVIEW_SENTINEL",unresolved:"",nextStep:""))
        assessed.acceptance += "; changed criteria";assessed=try await store.saveProjectWork(assessed)
        XCTAssertNil(assessed.currentAssessment)
        XCTAssertThrowsError(try ProjectAppearanceBrief(work:assessed,includesReview:true))
        XCTAssertFalse(try ProjectAppearanceBrief(work:assessed,includesReview:false).text.contains("OLD_REVIEW_SENTINEL"))
    }
    func testAppearanceBriefHonoursExactUTF8BoundWithoutTruncatingOrSaving() async throws {
        let root=try root(); defer {try? FileManager.default.removeItem(at:root)}
        let store=RoundtableStore(root:root);var saved=try await store.saveProjectWork(work())
        let size=try ProjectAppearanceBrief(work:saved,includesReview:false).text.utf8.count
        saved.acceptance += String(repeating:"x",count:2048-size)
        saved=try await store.saveProjectWork(saved)
        XCTAssertEqual(try ProjectAppearanceBrief(work:saved,includesReview:false).text.utf8.count,2048)
        var oversized=saved;oversized.acceptance += "界"
        XCTAssertThrowsError(try ProjectAppearanceBrief(work:oversized,includesReview:false))
        let after=try await store.projectWork(saved.id);XCTAssertEqual(after,saved)
    }
    func testAppearanceBriefKeepsOriginalDecisionQuestionAndDissentLocal() async throws {
        let root=try root(); defer {try? FileManager.default.removeItem(at:root)}
        let store=RoundtableStore(root:root)
        var session=RoundtableSession();session.prompt="PRIVATE_ORIGINAL_QUESTION";session.notes="PRIVATE_SESSION_NOTES"
        let decision=try RoundtableDecision(session:session,choice:"PRIVATE_DECISION_CHOICE",rationale:"PRIVATE_DECISION_REASON",dissent:"PRIVATE_DECISION_DISSENT",nextSteps:"PRIVATE_DECISION_NEXT")
        session.decisions=[decision];session=try await store.save(session)
        var draft=work();try draft.setDraftSource(ProjectDecisionReference(session:session,decisionID:decision.id))
        let saved=try await store.saveProjectWork(draft),brief=try ProjectAppearanceBrief(work:saved,includesReview:false)
        XCTAssertFalse(brief.text.contains("PRIVATE_"));XCTAssertFalse(brief.text.contains(decision.id.uuidString))
        XCTAssertEqual(brief.work.source,saved.source);XCTAssertTrue(brief.text.contains(saved.acceptance))
        try await brief.recheck(root:root)
    }
    func testCancelledAppearanceHandoffChecksNoWorkspaceAndCreatesNoState() async throws {
        let root=try root(); defer {try? FileManager.default.removeItem(at:root)}
        let saved=try await RoundtableStore(root:root).saveProjectWork(work())
        let brief=try ProjectAppearanceBrief(work:saved,includesReview:false)
        let absent=root.appendingPathComponent("never-opened")
        let task=Task {withUnsafeCurrentTask {$0?.cancel()};try await brief.recheck(root:absent)}
        do {try await task.value;XCTFail("Cancelled copy continued")}catch {XCTAssertTrue(error is CancellationError)}
        XCTAssertFalse(FileManager.default.fileExists(atPath:absent.path))
    }
    func testAllSixRendererBuildReferencesLinkReviewAndReopenWithoutVersionSubstitution()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)};let store=RoundtableStore(root:root)
        for version in [1,2,3,4,5,6] {
            let job=try await build(root,renderer:version),reference=try await ProjectBuildReference.checked(job.id,root:root)
            XCTAssertEqual(reference.rendererVersion,version);XCTAssertTrue(reference.matches(job))
            var draft=work();try draft.attach(reference)
            let saved=try await store.saveProjectWork(draft),review=try await ProjectWorkReview.prepare(saved,root:root)
            let assessed=try review.assessed(verdict:.needsChanges,reason:"Evidence fixture only; animation quality remains unverified",unresolved:"Owner visual review",nextStep:"Inspect the real native preview")
            let confirmed=try await store.saveProjectWork(assessed)
            let loaded=try await RoundtableStore(root:root).projectWork(confirmed.id)
            let reopened=try XCTUnwrap(loaded)
            XCTAssertEqual(reopened,confirmed);XCTAssertEqual(reopened.builds.first?.rendererVersion,version)
            XCTAssertEqual(reopened.currentAssessment?.builds.first,reference)
            let invalid=ProjectBuildReference(id:reference.id,jobRevision:reference.jobRevision,rendererVersion:7,manifestHash:reference.manifestHash,buildHash:reference.buildHash,checkedAt:reference.checkedAt)
            XCTAssertThrowsError(try invalid.validate());XCTAssertFalse(invalid.matches(job))
        }
    }
    func testSavedDecisionProvenanceIsExactPrivateFieldsExcludedAndSourceChangesBlockCreation()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)};let store=RoundtableStore(root:root)
        var session=RoundtableSession();session.prompt="Should controls remain reachable?";session.notes="PRIVATE NOTES";session.localPlanningBrief="PRIVATE BRIEF"
        let decision=try RoundtableDecision(session:session,choice:"Keep controls reachable",rationale:"Native usability",dissent:"Unmeasured animation cost",nextSteps:"Test compact layout")
        session.decisions=[decision];session=try await store.save(session)
        let source=try ProjectDecisionReference(session:session,decisionID:decision.id)
        var draft=work();try draft.setDraftSource(source);let saved=try await store.saveProjectWork(draft)
        XCTAssertEqual(saved.source,source)
        let encoded=String(decoding:try JSONEncoder().encode(saved),as:UTF8.self);XCTAssertFalse(encoded.contains("PRIVATE"));XCTAssertTrue(encoded.contains("Unmeasured animation"))
        var second=work();try second.setDraftSource(source);session.title="Changed since choosing the source";_ = try await store.save(session)
        do {_ = try await store.saveProjectWork(second);XCTFail("Stale source created new work")}catch {}
        var update=saved;update.notes="The original source is retained historically";_ = try await store.saveProjectWork(update)
        XCTAssertThrowsError(try update.setDraftSource(nil))
    }
    func testCheckedBuildReviewAndOwnerAssessmentPersistWithoutExecution()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)};let store=RoundtableStore(root:root)
        let (saved,job)=try await linked(root),review=try await ProjectWorkReview.prepare(saved,root:root)
        let proposed=try review.assessed(verdict:.needsChanges,reason:"Footer clear; typography needs refinement",unresolved:"Energy use unmeasured",nextStep:"Inspect the actual compact preview")
        let result=try await store.saveProjectWork(proposed)
        XCTAssertEqual(result.assessments.count,1);XCTAssertEqual(result.currentAssessment?.verdict,.needsChanges)
        XCTAssertEqual(result.currentAssessment?.builds.first?.buildHash,job.buildHash)
        let reopened=try await RoundtableStore(root:root).projectWork(result.id);XCTAssertEqual(reopened,result)
        let jobs=try await store.uiWorkerJobs();XCTAssertEqual(jobs,[job]);XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent(job.folder+"/build-request.json").path))
    }
    func testTitleCriteriaAndLinkEditsMakeReviewsHistoricalEvenWhenRestored()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)};let store=RoundtableStore(root:root)
        let (saved,_)=try await linked(root),review=try await ProjectWorkReview.prepare(saved,root:root)
        var accepted=try await store.saveProjectWork(review.assessed(verdict:.accepted,reason:"Owner checked the intended scope",unresolved:"",nextStep:""))
        let original=accepted;accepted.notes="Later commentary";accepted=try await store.saveProjectWork(accepted)
        XCTAssertNotNil(accepted.currentAssessment);XCTAssertEqual(accepted.currentAssessment?.notes,original.notes)
        accepted.title="Broader title";accepted=try await store.saveProjectWork(accepted);XCTAssertNil(accepted.currentAssessment);XCTAssertEqual(accepted.scopeVersion,2)
        accepted.title=original.title;accepted=try await store.saveProjectWork(accepted);XCTAssertNil(accepted.currentAssessment);XCTAssertEqual(accepted.scopeVersion,3)
        accepted.acceptance="New explicit check";accepted=try await store.saveProjectWork(accepted);XCTAssertEqual(accepted.scopeVersion,4)
        accepted.removeBuild(accepted.builds[0].id);accepted=try await store.saveProjectWork(accepted);XCTAssertEqual(accepted.scopeVersion,5);XCTAssertEqual(accepted.assessments,original.assessments)
    }
    func testChangedArtifactBetweenPreparationAndConfirmationRejectsAssessmentAndReopenDoesNotReadFiles()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)};let store=RoundtableStore(root:root)
        let (saved,job)=try await linked(root),review=try await ProjectWorkReview.prepare(saved,root:root)
        try Data("Changed after review".utf8).write(to:root.appendingPathComponent(job.folder+"/UIWorkerPreview.app/Contents/MacOS/UIWorkerPreview"))
        let loaded=try await store.projectWorks("beaniekit");XCTAssertEqual(loaded,[saved])
        do {_ = try await store.saveProjectWork(review.assessed(verdict:.accepted,reason:"Attempted stale acceptance",unresolved:"",nextStep:""));XCTFail("Changed bytes accepted")}catch {}
        do {_ = try await ProjectWorkReview.prepare(saved,root:root);XCTFail("Corrupt build prepared review")}catch {}
        let kept=try await store.projectWork(saved.id);XCTAssertEqual(kept,saved)
    }
    func testChangedJobAndWorkConflictCannotAppendReviewOrDoubleConfirm()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)};let store=RoundtableStore(root:root)
        let (saved,job)=try await linked(root),review=try await ProjectWorkReview.prepare(saved,root:root)
        var changed=job;changed.message="New metadata revision";_ = try await store.saveUIWorkerJob(changed)
        do {_ = try await store.saveProjectWork(review.assessed(verdict:.accepted,reason:"Old job revision",unresolved:"",nextStep:""));XCTFail("Newer job replaced reviewed evidence")}catch {}
        let (other,_)=try await linked(root),fresh=try await ProjectWorkReview.prepare(other,root:root)
        let candidate=try fresh.assessed(verdict:.needsChanges,reason:"Keep this judgment once",unresolved:"",nextStep:"")
        let confirmed=try await store.saveProjectWork(candidate)
        do {_ = try await store.saveProjectWork(candidate);XCTFail("Double confirmation appended review")}catch {}
        let kept=try await store.projectWork(other.id);XCTAssertEqual(kept,confirmed)
        let another=try await ProjectWorkReview.prepare(confirmed,root:root);var notes=confirmed;notes.notes="Other window";let newer=try await store.saveProjectWork(notes)
        do {_ = try await store.saveProjectWork(another.assessed(verdict:.accepted,reason:"Stale whole record",unresolved:"",nextStep:""));XCTFail("Stale review saved")}catch {}
        let final=try await store.projectWork(other.id);XCTAssertEqual(final,newer)
    }
    func testAppendOnlyHistoryCannotBeRewrittenOrDroppedAndMissingFilesRetainHistory()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)};let store=RoundtableStore(root:root)
        let (saved,job)=try await linked(root),review=try await ProjectWorkReview.prepare(saved,root:root)
        let accepted=try await store.saveProjectWork(review.assessed(verdict:.accepted,reason:"Historical owner review",unresolved:"Original concern",nextStep:"Next action"))
        let rewritten=try altered(accepted) {$0["assessments"]=[]}
        do {_ = try await store.saveProjectWork(rewritten);XCTFail("Historical review removed")}catch {}
        try FileManager.default.removeItem(at:root.appendingPathComponent(job.folder))
        let loaded=try await store.projectWork(accepted.id);XCTAssertEqual(loaded,accepted)
        var notes=accepted;notes.notes="Record retained after build files went missing";let savedNotes=try await store.saveProjectWork(notes);XCTAssertEqual(savedNotes.assessments,accepted.assessments)
        do {try await accepted.builds[0].recheck(root:root);XCTFail("Missing artifact reported current")}catch {}
    }
    func testBoundsFutureCorruptionMetadataAndLinkedStorageFailClosed()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)};let store=RoundtableStore(root:root)
        let saved=try await store.saveProjectWork(work())
        for key in ["title","outcome","acceptance","notes"] {
            let over=try altered(saved) {$0[key]=String(repeating:"🧶",count:4097)};XCTAssertThrowsError(try over.validate(allowCriteriaEdits:true))
        }
        let future=try altered(saved) {$0["version"]=99};let data=try JSONEncoder().encode(future),hex=data.map {String(format:"%02x",$0)}.joined()
        try sql(root,"UPDATE project_work SET payload=x'\(hex)' WHERE id='\(saved.id.uuidString)'")
        do {_ = try await store.projectWork(saved.id);XCTFail("Future record adopted")}catch {}
        do {_ = try await store.saveProjectWork(saved);XCTFail("Future record overwritten")}catch {}
        let db=root.appendingPathComponent("local-data/roundtable/sessions.sqlite"),alias=root.appendingPathComponent("linked.sqlite")
        try FileManager.default.moveItem(at:db,to:alias);try FileManager.default.createSymbolicLink(at:db,withDestinationURL:alias)
        do {_ = try await store.projectWorks("beaniekit");XCTFail("Linked work database followed")}catch {}
    }
    func testRecordAndLinkBoundsDoNotBlockUpdatesOrRemoveExistingWork()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)};let store=RoundtableStore(root:root)
        for profile in ["beaniekit","game-prototype","web-studio","publish-mode"] {
            for _ in 0..<32 {_ = try await store.saveProjectWork(work(profile))}
        }
        do {_ = try await store.saveProjectWork(work("beaniekit"));XCTFail("Project limit bypassed")}catch {}
        do {_ = try await store.saveProjectWork(work("another-project"));XCTFail("Workspace limit bypassed")}catch {}
        let list=try await store.projectWorks("beaniekit");var existing=try XCTUnwrap(list.first);existing.notes="Update remains possible at capacity"
        let updated=try await store.saveProjectWork(existing);XCTAssertEqual(updated.revision,2)
    }
    func testCancelledReviewDoesNotReadEvidenceOrPersistAssessment()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)}
        let (saved,job)=try await linked(root);try FileManager.default.removeItem(at:root.appendingPathComponent(job.folder))
        let task=Task {withUnsafeCurrentTask {$0?.cancel()};return try await ProjectWorkReview.prepare(saved,root:root)}
        do {_ = try await task.value;XCTFail("Cancelled preparation succeeded")}catch {XCTAssertTrue(error is CancellationError)}
        let reopened=try await RoundtableStore(root:root).projectWork(saved.id);XCTAssertEqual(reopened,saved)
    }
    func testFourBuildAndSixteenAssessmentBoundsAndWholeRecordReviewBinding()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)};let store=RoundtableStore(root:root)
        var draft=work()
        for _ in 0..<4 {let job=try await build(root);try draft.attach(await ProjectBuildReference.checked(job.id,root:root))}
        XCTAssertThrowsError(try draft.attach(draft.builds[0]))
        let fifth=try await build(root),reference=try await ProjectBuildReference.checked(fifth.id,root:root)
        XCTAssertThrowsError(try draft.attach(reference))
        var saved=try await store.saveProjectWork(draft)
        for index in 0..<16 {
            let review=try await ProjectWorkReview.prepare(saved,root:root)
            saved=try await store.saveProjectWork(review.assessed(verdict:.needsChanges,reason:"Owner review \(index)",unresolved:"Still a candidate",nextStep:"Inspect next"))
        }
        let full=try await ProjectWorkReview.prepare(saved,root:root)
        XCTAssertThrowsError(try full.assessed(verdict:.accepted,reason:"One too many",unresolved:"",nextStep:""))
        XCTAssertEqual(saved.assessments.count,16)
        let (another,_)=try await linked(root),review=try await ProjectWorkReview.prepare(another,root:root)
        var candidate=try review.assessed(verdict:.accepted,reason:"Exact saved commentary",unresolved:"",nextStep:"")
        candidate.notes="Changed commentary outside prepared review"
        do {_ = try await store.saveProjectWork(candidate);XCTFail("Assessment and unreviewed note changes saved together")}catch {}
    }
    func testOversizedCompleteDecisionIsRejectedWithoutTruncationAndMetadataMismatchFailsClosed()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)};let store=RoundtableStore(root:root)
        var session=RoundtableSession();session.prompt=String(repeating:"Original question. ",count:9000)
        let decision=try RoundtableDecision(session:session,choice:"Retain complete source",rationale:"",dissent:"Full dissent",nextSteps:"");session.decisions=[decision];session=try await store.save(session)
        var draft=work();try draft.setDraftSource(ProjectDecisionReference(session:session,decisionID:decision.id))
        do {_ = try await store.saveProjectWork(draft);XCTFail("Oversized complete provenance silently shortened")}catch {}
        XCTAssertEqual(draft.source?.decision.question,session.prompt)
        let absent=try await store.projectWork(draft.id);XCTAssertNil(absent)
        let valid=try await store.saveProjectWork(work())
        try sql(root,"UPDATE project_work SET profile_id='other-project' WHERE id='\(valid.id.uuidString)'")
        do {_ = try await store.projectWork(valid.id);XCTFail("Column/payload profile mismatch accepted")}catch {}
        do {_ = try await store.projectWorks("other-project");XCTFail("Mismatched record leaked to other profile")}catch {}
    }
    func testConcurrentWriterChangesJobBeforeAssessmentTransactionAndNothingIsAppended()async throws {
        let root=try root();defer {try? FileManager.default.removeItem(at:root)};let store=RoundtableStore(root:root)
        let (saved,job)=try await linked(root),review=try await ProjectWorkReview.prepare(saved,root:root)
        var changed=job;changed.revision+=1;changed.message="Committed during assessment confirmation"
        let hex=try JSONEncoder().encode(changed).map {String(format:"%02x",$0)}.joined(),changedRevision=changed.revision,changedID=changed.id.uuidString
        let ready=DispatchSemaphore(value:0),done=DispatchSemaphore(value:0),path=root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path
        DispatchQueue.global().async {
            var db:OpaquePointer?;XCTAssertEqual(sqlite3_open(path,&db),SQLITE_OK)
            XCTAssertEqual(sqlite3_busy_timeout(db,2000),SQLITE_OK)
            defer {sqlite3_close(db);done.signal()}
            XCTAssertEqual(sqlite3_exec(db,"BEGIN IMMEDIATE",nil,nil,nil),SQLITE_OK)
            XCTAssertEqual(sqlite3_exec(db,"UPDATE ui_worker_jobs SET revision=\(changedRevision),payload=x'\(hex)' WHERE id='\(changedID)'",nil,nil,nil),SQLITE_OK)
            ready.signal();Thread.sleep(forTimeInterval:0.4)
            XCTAssertEqual(sqlite3_exec(db,"COMMIT",nil,nil,nil),SQLITE_OK)
        }
        XCTAssertEqual(ready.wait(timeout:.now()+2),.success)
        do {_ = try await store.saveProjectWork(review.assessed(verdict:.accepted,reason:"Old metadata cannot win",unresolved:"",nextStep:""));XCTFail("Concurrent job revision accepted")}catch {}
        XCTAssertEqual(done.wait(timeout:.now()+2),.success)
        let kept=try await store.projectWork(saved.id);XCTAssertEqual(kept,saved)
        let jobs=try await store.uiWorkerJobs();XCTAssertEqual(jobs,[changed])
    }
}
