import Foundation

public struct SourcePatchReview: Identifiable, Sendable {
    public let id = UUID()
    public let job: SourcePatchJob
    public let action: String
    public let prompt: String
    public let executable: String
    public let timeout: Int
    public let patch: String
    let source: SelectedProjectSource
}
public protocol SourcePatchGenerating: Sendable {
    func generate(_ review: SourcePatchReview, deadline: ExecutionDeadline) async throws -> TeamTurnReply
}
public struct SourcePatchModelClient: SourcePatchGenerating {
    let root: URL
    public init(root: URL) { self.root = root }
    public func generate(_ review: SourcePatchReview, deadline: ExecutionDeadline) async throws -> TeamTurnReply {
        try await TeamTurnClient(root: root).singleTurn(id: review.job.id, sessionID: review.job.id, model: review.job.model,
            prompt: review.prompt, claude: review.job.model.provider == .claude ? review.executable : "",
            codex: review.job.model.provider == .codex ? review.executable : "", timeout: review.timeout, deadline: deadline)
    }
}

/// One-use ephemeral reviews. Saved history never restores execution authority.
public actor SourcePatchService {
    private let root: URL
    private let store: RoundtableStore
    private let client: any SourcePatchGenerating
    private let now: @Sendable () -> Double
    private var pending: SourcePatchReview?
    private var active = false
    private var unsaved: SourcePatchJob?
    public init(root: URL, client: (any SourcePatchGenerating)? = nil, now: @escaping @Sendable () -> Double = ExecutionClock.seconds, projectID: UUID? = nil) {
        self.root = root; store = RoundtableStore(root: root, projectID: projectID); self.client = client ?? SourcePatchModelClient(root: root); self.now = now
    }
    public func revoke(_ id: UUID) { if pending?.id == id { pending = nil } }
    public func hasUnsavedResult() -> Bool { unsaved != nil }
    private func persist(_ job: SourcePatchJob) async throws -> SourcePatchJob {
        do { let saved = try await store.saveSourcePatchJob(job); unsaved = nil; return saved }
        catch { unsaved = job; throw SessionStoreError.invalid("Source worker result is unsaved in memory. Use Save result before quitting. It will only save evidence; no model or patch write is repeated.") }
    }
    public func retryPersistence() async throws {
        guard !active, let job = unsaved else { return }; active = true; defer { active = false }
        _ = try await persist(job)
    }
    public func jobs() async throws -> [SourcePatchJob] {
        if let unsaved { return [unsaved] }
        if active { return try await store.sourcePatchJobs() }
        active = true; defer { active = false }
        let values = try await store.sourcePatchJobs()
        var output: [SourcePatchJob] = []
        for var job in values {
            if ["generating", "staging"].contains(job.state) {
                job.state = "interrupted"; job.message = "Interrupted work never resumes automatically. Any partial artifact is retained."
                job = try await persist(job)
            }
            output.append(job)
        }
        return output
    }
    public func prepare(source: SelectedProjectSource, brief: String, model: TeamModel, executable: String, timeout: Int = 60) throws -> SourcePatchReview {
        pending = nil
        guard !active, unsaved == nil, (15...60).contains(timeout), executable.hasPrefix("/"), !executable.contains("\0"), FileManager.default.isExecutableFile(atPath: executable) else { throw SessionStoreError.invalid("Finish current work and choose the existing subscription CLI.") }
        try source.recheck()
        let job = SourcePatchJob(brief: brief, model: model, kind: try SourcePatchContract.kind(source), base: source.text)
        try job.validate()
        let review = SourcePatchReview(job: job, action: "generate", prompt: SourcePatchContract.prompt(job), executable: executable, timeout: timeout, patch: "", source: source)
        pending = review; return review
    }
    public func prepareStage(_ id: UUID, source: SelectedProjectSource) async throws -> SourcePatchReview {
        pending = nil
        guard !active, unsaved == nil else { throw SessionStoreError.invalid("Finish or save the current worker first.") }
        // Keep the actor reserved across storage awaits; a second click cannot
        // replace the new review between this read and adoption.
        active = true; defer { active = false }
        guard let job = try await store.sourcePatchJobs().first(where: { $0.id == id }), job.state == "awaitingReview", source.hash == job.baseHash,
              try SourcePatchContract.kind(source) == job.kind else { throw SessionStoreError.invalid("Select the matching unchanged original before reviewing this patch.") }
        try source.recheck(); try Task.checkCancellation()
        let review = SourcePatchReview(job: job, action: "stage", prompt: "", executable: "", timeout: 0,
            patch: try SourcePatchProposal.decode(job.response).patch(base: job.base, kind: job.kind), source: source)
        pending = review; return review
    }
    public func perform(_ review: SourcePatchReview) async throws -> SourcePatchJob {
        guard !active, unsaved == nil, let exact = pending, exact.id == review.id else { throw SessionStoreError.invalid("Review again. This approval is unavailable or already consumed.") }
        pending = nil; active = true; defer { active = false }
        try exact.source.recheck(); try Task.checkCancellation()
        var job = exact.job
        if exact.action == "stage" {
            guard let current = try await store.sourcePatchJobs().first(where: { $0.id == job.id }), current == job else { throw SessionStoreError.invalid("The saved proposal changed. Review again.") }
            try exact.source.recheck(); try Task.checkCancellation()
            job.state = "staging"; job = try await store.saveSourcePatchJob(job)
            do {
                let hash = try SourcePatchFiles.stage(root: root, job: job)
                try exact.source.recheck(); try Task.checkCancellation()
                job.manifestHash = hash; job.state = "staged"; job.message = "Isolated source copy and diff saved. Original untouched. Code is uncompiled, untested and unapplied."
            } catch { job.state = Task.isCancelled ? "cancelled" : "failed"; job.message = "Patch save stopped. Any partial files remain; no retry. " + String(error.localizedDescription.prefix(400)) }
        } else {
            let deadline = try ExecutionDeadline(seconds: Double(exact.timeout), now: now)
            job = try await store.saveSourcePatchJob(job)
            do {
                let wake = ContinuousClock.now + .seconds(try deadline.remaining())
                let reply = try await withThrowingTaskGroup(of: TeamTurnReply.self) { group in
                    group.addTask { _ = try deadline.remaining(); return try await self.client.generate(exact, deadline: deadline) }
                    group.addTask { try await Task.sleep(until: wake, clock: .continuous); throw SessionStoreError.invalid("Source worker deadline reached.") }
                    defer { group.cancelAll() }; return try await group.next()!
                }
                try Task.checkCancellation()
                guard reply.text.utf8.count <= 4000, (reply.reportedModel?.utf8.count ?? 0) <= 256,
                      reply.tokens.map({ (0...4_000_000_000).contains($0) }) ?? true else { throw SessionStoreError.invalid("Reply exceeded source worker limits.") }
                job.response = reply.text; job.reportedModel = reply.reportedModel; job.tokens = reply.tokens
                guard !reply.deadlineExceeded, !reply.limited, let tokens = reply.tokens, (0...200_000).contains(tokens) else { throw SessionStoreError.invalid("Late/capped output or unknown/excess reported usage. No patch prepared.") }
                _ = try deadline.remaining(); try exact.source.recheck()
                _ = try SourcePatchProposal.decode(reply.text).candidate(base: job.base)
                job.state = "awaitingReview"; job.message = "Proposed code is ready for diff review. Saving an isolated copy needs separate approval."
            } catch { job.state = Task.isCancelled ? "cancelled" : "failed"; job.message = String(error.localizedDescription.prefix(512)) }
        }
        // Checkpoint cancellation/failure evidence even when the task was cancelled.
        return try await persist(job)
    }
    public func verify(_ id: UUID) async throws {
        guard !active, unsaved == nil, let job = try await store.sourcePatchJobs().first(where: { $0.id == id }) else { throw SessionStoreError.invalid("Wait for worker storage before verifying.") }
        try SourcePatchFiles.verify(root: root, job: job)
    }
}
