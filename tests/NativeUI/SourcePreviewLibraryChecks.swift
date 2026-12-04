import Foundation
import BeanieKitCore

private struct NeverSourceCompiler: SourcePreviewCompiling {
    func compile(root: URL, attempt: SourcePreviewBuild, deadline: ExecutionDeadline) async throws -> String {
        fatalError("Review lifecycle checks must never compile or run source")
    }
}
@main struct SourcePreviewLibraryChecks {
    @MainActor static func main() async throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1]).resolvingSymlinksInPath()
        let model=TeamModel(provider:.codex,model:"gpt-source-fixture",source:"Offline metadata; no provider")
        var source=SourcePatchJob(brief:"Clearer headline",model:model,kind:"swift",base:"import SwiftUI\nstruct Sample: View { var body: some View { Text(\"Good ideas\") } }\n")
        let store=RoundtableStore(root:root);source=try await store.saveSourcePatchJob(source)
        source.response=String(decoding:try JSONSerialization.data(withJSONObject:["version":1,"baseSHA256":source.baseHash,"summary":"Clearer headline","edits":[["old":"Good ideas","new":"Bright ideas"]]]),as:UTF8.self)
        source.tokens=1;source.reportedModel=model.model;source.state="awaitingReview";source=try await store.saveSourcePatchJob(source)
        source.state="staging";source=try await store.saveSourcePatchJob(source)
        source.manifestHash=try SourcePatchFiles.stage(root:root,job:source);source.state="staged";source=try await store.saveSourcePatchJob(source)
        let library=SourcePatchLibrary(root:root,previewService:SourcePreviewService(root:root,compiler:NeverSourceCompiler()))
        library.previewViewType="Sample";library.reviewPreview(source.id)
        precondition(library.busy,"Preparation must reserve UI work synchronously")
        library.previewViewType="Sample" // TextField focus/commit can resend the same value.
        await library.wait()
        guard let first=library.pendingPreview else { fatalError("Equal View-name commit discarded the review: "+library.error) }
        library.dismissReview(UUID());precondition(library.pendingPreview?.id==first.id,"Unrelated dismissal cleared current review")
        library.dismissReview(first.id);precondition(library.pendingPreview==nil,"Dismissal did not revoke its exact review")
        library.reviewPreview(source.id);await library.wait()
        guard let fresh=library.pendingPreview else {fatalError("Fresh review unavailable")}
        precondition(fresh.id != first.id)
        library.dismissReview(first.id);precondition(library.pendingPreview?.id==fresh.id,"Late old dismissal revoked newer approval")
        library.previewViewType="Other";precondition(library.pendingPreview==nil,"Actual input change retained approval")
        library.previewViewType="Sample";library.reviewPreview(source.id);library.cancel();await library.wait()
        precondition(library.pendingPreview==nil && !library.workPending && !library.approvedWork,"Cancelled preparation published a review")
        let builds=try await store.sourcePreviewBuilds();precondition(builds.isEmpty)
        precondition(!FileManager.default.fileExists(atPath:root.appendingPathComponent("local-data/source-previews").path))
        print("PASS: actual native SourcePatchLibrary same-value commit, exact-ID dismissal, stale callback, changed input and cancellation guards; no compiler or provider call")
        library.previewViewType="Sample";library.reviewPreview(source.id);await library.wait()
        guard let previous=library.pendingPreview else {fatalError("Retirement fixture needs one pending review")}
        let oldEpoch=library.contextEpoch
        await library.retireContext()
        precondition(!library.acceptsContext(oldEpoch) && library.pendingPreview==nil)
        library.reviewPreview(source.id);await library.wait();precondition(library.pendingPreview==nil && !library.busy)
        library.approvePreview(previous);await library.wait();precondition(!library.approvedWork && !library.busy)
        let noBuilds=try await store.sourcePreviewBuilds();precondition(noBuilds.isEmpty)
        library.activateContext();precondition(!library.acceptsContext(oldEpoch))
        print("PASS: retired source context refuses new compile reviews and stale approval; old picker epoch stays invalid after reactivation")
        try await SourceWorkHandoffChecks.run(root: root, staged: source.id)
    }
}
