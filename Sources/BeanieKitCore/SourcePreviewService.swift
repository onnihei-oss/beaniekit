import Foundation

public protocol SourcePreviewCompiling: Sendable {
    func compile(root: URL, attempt: SourcePreviewBuild, deadline: ExecutionDeadline) async throws -> String
}
public struct SourcePreviewCompiler: SourcePreviewCompiling {
    public init() {}
    public func compile(root: URL, attempt: SourcePreviewBuild, deadline: ExecutionDeadline) async throws -> String {
        try attempt.validate(); _ = try deadline.remaining()
        var request: [String:Any] = ["version":1,"id":attempt.id.uuidString,"sourceID":attempt.source.id.uuidString,"sourceRevision":attempt.source.revision,
            "sourceManifestHash":attempt.source.manifestHash!,"baseHash":attempt.source.baseHash,"candidateHash":try attempt.candidateHash,"patchHash":try attempt.patchHash,
            "candidate":try attempt.candidate,"viewType":attempt.viewType,"sources":attempt.sources]
        request.merge(try deadline.requestFields) { _,new in new }
        let data = try JSONSerialization.data(withJSONObject:request,options:[.sortedKeys]), file = try SourcePreviewFiles.request(root:root,id:attempt.id,data:data)
        let script = try Workspace.script("creative/source_preview.py",inside:root)
        let result = await ScriptRunner.run(ProcessRequest(executable:PythonRuntime.executable,arguments:PythonRuntime.standard+[script.path,"--request",file.path,"--approved-sha256",UIWorkerContract.hash(data)],directory:root,
            environment:["PATH":"/usr/bin:/bin:/usr/sbin:/sbin","PYTHONDONTWRITEBYTECODE":"1","PYTHONNOUSERSITE":"1"],timeout:try deadline.remaining(),outputLimit:8192,isolatedProcessGroup:true))
        try Task.checkCancellation(); _ = try deadline.remaining()
        guard result.status == .succeeded else { throw SessionStoreError.invalid("Source compilation stopped (\(result.status.rawValue)). Inspect the retained local attempt; no retry or launch.") }
        return UIWorkerContract.hash(try SourcePreviewFiles.read(root:root,id:attempt.id,path:"build-receipt.json",cap:16_384))
    }
}
public actor SourcePreviewService {
    private let root: URL
    private let store: RoundtableStore
    private let compiler: any SourcePreviewCompiling
    private var pending: SourcePreviewReview?
    private var active = false
    private var unsaved: SourcePreviewBuild?
    public init(root: URL, compiler: any SourcePreviewCompiling = SourcePreviewCompiler(), projectID: UUID? = nil) { self.root = root; store = RoundtableStore(root:root, projectID:projectID); self.compiler = compiler }
    public func revoke(_ id: UUID) { if pending?.id == id { pending = nil } }
    public func hasUnsavedResult() -> Bool { unsaved != nil }
    private func persist(_ value: SourcePreviewBuild) async throws -> SourcePreviewBuild {
        do { let saved = try await store.saveSourcePreviewBuild(value); unsaved = nil; return saved }
        catch { unsaved = value; throw SessionStoreError.invalid("Source build result remains unsaved in memory. Save the build result before quitting; only evidence will be saved, no compiler rerun.") }
    }
    public func retryPersistence() async throws {
        guard !active, let unsaved else { return }; active = true; defer { active = false }; _ = try await persist(unsaved)
    }
    public func attempts() async throws -> [SourcePreviewBuild] {
        if let unsaved { return [unsaved] }
        if active { return try await store.sourcePreviewBuilds() }
        active = true; defer { active = false }
        var result: [SourcePreviewBuild] = []
        for var attempt in try await store.sourcePreviewBuilds() {
            if attempt.state == "building" { attempt.state = "interrupted"; attempt.message = "Interrupted compilation never resumes automatically. Partial files are retained."; attempt = try await persist(attempt) }
            result.append(attempt)
        }
        return result
    }
    public func prepare(_ sourceID: UUID, viewType: String) async throws -> SourcePreviewReview {
        pending = nil; guard !active, unsaved == nil else { throw SessionStoreError.invalid("Finish or save the current source build first.") }
        active = true; defer { active = false }
        guard let source = try await store.sourcePatchJobs().first(where: { $0.id == sourceID }) else { throw SessionStoreError.invalid("Save a reviewed isolated Swift source patch first.") }
        let harness = try SourcePreviewContract.harness(root:root,viewType:viewType)
        let attempt = try SourcePreviewBuild(source:source,viewType:viewType,sources:SourcePreviewContract.hashes(root:root),harnessHash:UIWorkerContract.hash(Data(harness.utf8)))
        try SourcePatchFiles.verify(root:root,job:source); try Task.checkCancellation()
        let review = SourcePreviewReview(attempt:attempt,candidate:try attempt.candidate,harness:harness,patch:try SourcePatchProposal.decode(source.response).patch(base:source.base,kind:source.kind))
        pending = review; return review
    }
    public func compile(_ review: SourcePreviewReview) async throws -> SourcePreviewBuild {
        guard !active, unsaved == nil, let exact = pending, exact.id == review.id else { throw SessionStoreError.invalid("Compile approval is unavailable or already used. Review again.") }
        pending = nil; active = true; defer { active = false }
        let deadline = try ExecutionDeadline(seconds:120)
        guard let source = try await store.sourcePatchJobs().first(where: { $0.id == exact.attempt.source.id }), source == exact.attempt.source,
              try SourcePreviewContract.hashes(root:root) == exact.attempt.sources,
              try SourcePreviewContract.harness(root:root,viewType:exact.attempt.viewType) == exact.harness else { throw SessionStoreError.invalid("Source or compiler inputs changed. No compiler started.") }
        try SourcePatchFiles.verify(root:root,job:source); try Task.checkCancellation()
        var attempt = try await store.saveSourcePreviewBuild(exact.attempt)
        do {
            let hash = try await compiler.compile(root:root,attempt:attempt,deadline:deadline)
            try Task.checkCancellation(); _ = try deadline.remaining()
            guard try SourcePreviewContract.hashes(root:root) == attempt.sources else { throw SessionStoreError.invalid("Compiler inputs changed. No build success is admitted.") }
            try SourcePatchFiles.verify(root:root,job:source)
            attempt.buildHash = hash; attempt.state = "built"
            try SourcePreviewFiles.verify(root:root,attempt:attempt)
            attempt.message = "Standalone SwiftUI source compiled and locally signed. Not launched or applied. Runtime preview still needs a verified execution boundary."
        } catch { attempt.state = Task.isCancelled ? "cancelled" : "failed"; attempt.buildHash = nil; attempt.message = String(error.localizedDescription.prefix(768)) }
        return try await persist(attempt)
    }
    public func verify(_ id: UUID) async throws {
        guard !active, unsaved == nil else { throw SessionStoreError.invalid("Finish current build storage first.") }
        active = true; defer { active = false }
        guard let attempt = try await store.sourcePreviewBuilds().first(where: { $0.id == id }) else { throw SessionStoreError.invalid("Saved source build unavailable.") }
        try SourcePreviewFiles.verify(root:root,attempt:attempt)
    }
}
