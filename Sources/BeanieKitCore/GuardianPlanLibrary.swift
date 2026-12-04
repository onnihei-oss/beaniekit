import Foundation
import Combine

@MainActor public final class GuardianPlanLibrary: ObservableObject {
    @Published public var source = "" { didSet { if oldValue != source { inputsChanged() } } }
    @Published public var destination = "" { didSet { if oldValue != destination { inputsChanged() } } }
    @Published public var kind: GuardianPlanSnapshot.Kind = .captures { didSet { if oldValue != kind { inputsChanged() } } }
    @Published public private(set) var plans: [GuardianArchivePlan] = []
    @Published public private(set) var draft: GuardianArchivePlan?
    @Published public private(set) var busy = false
    @Published public private(set) var ready = false
    @Published public private(set) var saveFailed = false
    @Published public private(set) var error = ""
    @Published public private(set) var message = ""
    @Published public private(set) var copies: [GuardianCopyJob] = []
    @Published public private(set) var restores: [GuardianRestoreJob] = []
    @Published public private(set) var restoreReview: GuardianRestoreJob?
    @Published public var recoveryTarget = "" { didSet { if recoveryTarget != oldValue { invalidateRestoreReview(); task?.cancel() } } }
    public var workPending: Bool { busy || saveFailed }
    public var canScan: Bool { ready && !busy && !saveFailed && source.hasPrefix("/") }
    private let root: URL
    private let store: RoundtableStore
    private let runner: (@Sendable (ProcessRequest) async -> ScriptResult)?
    private var generation = 0
    private var task: Task<Void, Never>?
    private var pendingCopyReview: GuardianCopyJob?
    private var restoreGeneration = 0
    public init(root: URL, runner: (@Sendable (ProcessRequest) async -> ScriptResult)? = nil) {
        self.root = root; self.store = RoundtableStore(root: root); self.runner = runner
    }
    private func execute(_ request: ProcessRequest) async -> ScriptResult {
        if let runner { return await runner(request) }
        return await ScriptRunner.run(request)
    }
    private func inputsChanged() {
        invalidateRestoreReview()
        pendingCopyReview = nil
        generation += 1; task?.cancel(); draft = nil; error = ""; message = "Inputs changed. Scan explicitly; saved plans are unchanged."
    }
    public func loadOnce() async { if !ready { await load() } }
    public func load() async {
        guard !busy else { return }
        pendingCopyReview = nil
        invalidateRestoreReview()
        busy = true; ready = false; defer { busy = false }
        do {
            plans = try await store.archivePlans()
            var records = try await store.guardianCopies()
            for index in records.indices where records[index].state == .running {
                records[index].state = .interrupted
                records[index].issue = "Interrupted outcome. Existing copy can only be checked explicitly; no automatic restart."
                records[index] = try await persistCopy(records[index])
            }
            copies = records
            var restored = try await store.guardianRestores()
            for index in restored.indices where restored[index].state == .running {
                restored[index].state = .interrupted
                restored[index].issue = "Interrupted restore outcome. Reopen grants no approval and never restarts work. Check existing bytes explicitly."
                restored[index] = try await persistRestore(restored[index])
            }
            restores = restored; ready = true; saveFailed = false; error = ""
            if let draft, draft.revision > 0 { self.draft = plans.first { $0.id == draft.id } }
        } catch { self.error = "Saved archive plans could not be read. \(error.localizedDescription)" }
    }
    public func scan() {
        guard canScan else { return }
        let submitted = generation, folder = source, target = destination, selectedKind = kind
        start {
            let request = try GuardianPlanScanner.request(root: self.root.path, source: folder, kind: selectedKind, destination: target)
            let result = await self.execute(request)
            try Task.checkCancellation()
            guard self.generation == submitted else { return }
            let value = try GuardianPlanScanner.decode(result, source: folder, kind: selectedKind, destination: target)
            self.draft = try GuardianArchivePlan(snapshot: value)
            self.message = "Unsaved read-only preview. Save before quitting. No archive or removal is approved."
        }
    }
    /// Saving an exact preview grants no permission to read sources again or execute anything.
    public func savePreview(id: UUID, hash: String) {
        guard !busy, !saveFailed, ready, let draft, draft.id == id, draft.snapshotHash == hash,
              draft.revision == 0, plans.count < 20 else { error = "This preview cannot be saved. Review the current snapshot or reload saved plans."; return }
        start { _ = try await self.persist(draft); self.message = "Archive plan saved locally. Opening it never scans or runs it." }
    }
    public func open(_ id: UUID) {
        guard !busy, let value = plans.first(where: { $0.id == id }) else { return }
        pendingCopyReview = nil
        invalidateRestoreReview()
        source = value.snapshot.source; destination = value.snapshot.destination.path; kind = value.snapshot.kind
        draft = value; message = "Saved observation opened without scanning. Recheck explicitly before relying on it."; error = ""
    }
    /// This is an explicit user-requested metadata read, never an execution approval.
    public func recheck(id: UUID, revision: Int) {
        guard !busy, !saveFailed, let current = draft, current.id == id, current.revision == revision, revision > 0 else {
            error = "Reload the saved plan before checking its folders."; return
        }
        let submitted = generation
        start {
            var value = current
            do {
                let original = current.snapshot
                let request = try GuardianPlanScanner.request(root: self.root.path, source: original.source, kind: original.kind, destination: original.destination.path)
                let result = await self.execute(request)
                try Task.checkCancellation()
                guard self.generation == submitted else { return }
                let observed = try GuardianPlanScanner.decode(result, source: original.source, kind: original.kind, destination: original.destination.path)
                if !original.complete || !observed.complete {
                    value.lastCheck = .init(state: "unavailable", message: "Preview is incomplete or unstable. No archive readiness was established.")
                } else if original.metadataDigest == observed.metadataDigest {
                    value.lastCheck = .init(state: "matches", message: "Metadata matched at this check. Content hashes, active use and restore safety remain unverified.")
                } else {
                    value.lastCheck = .init(state: "changed", message: "Files, root identity, destination conflicts or policy observations changed. Keep the saved snapshot and create a new preview.")
                }
            } catch {
                if Task.isCancelled { throw CancellationError() }
                value.lastCheck = .init(state: "unavailable", message: "Folders could not be checked. The saved observation was kept; no action was approved.")
            }
            _ = try await self.persist(value)
            self.message = "Check saved separately from the original snapshot. This is not copy or restore proof."
        }
    }
    /// Builds an ephemeral exact review. No files or job records are created here.
    private func copyCandidate() throws -> GuardianCopyJob {
        guard ready, !busy, !saveFailed, let draft, copies.count < 20,
              !copies.contains(where: { $0.planID == draft.id }) else {
            throw SessionStoreError.invalid("A copy attempt already exists or is unavailable. Inspect it; a new attempt needs a new scanned and saved plan.")
        }
        return try GuardianCopyJob(plan: draft)
    }
    public func copyReview() throws -> GuardianCopyJob {
        let value = try copyCandidate(); pendingCopyReview = value; return value
    }
    public func cancelCopyReview() { pendingCopyReview = nil }
    public var canReviewCopy: Bool { (try? copyCandidate()) != nil }
    /// Consumed before the first await; the store atomically checks the exact saved plan and duplicate attempts.
    public func approveCopy(_ reviewed: GuardianCopyJob) {
        guard pendingCopyReview == reviewed else { error = "This copy review was cancelled, replaced or closed. Review again."; return }
        pendingCopyReview = nil
        guard let current = try? copyCandidate(), let draft, reviewed.revision == 0,
              reviewed.planID == draft.id, reviewed.planRevision == draft.revision,
              reviewed.spec == current.spec else {
            error = "Copy approval is stale. Reopen the saved plan and review again."; return
        }
        start {
            var job = try await self.persistCopy(reviewed)
            do {
                for phase in ["copy", "verify"] {
                    try Task.checkCancellation()
                    let result = await self.execute(try GuardianCopyWorker.request(root: self.root.path, job: job, phase: phase))
                    let reply = try GuardianCopyWorker.reply(result, job: job, phase: phase)
                    try Task.checkCancellation()
                    if phase == "verify", reply.evidence != job.evidence { throw CancellationError() }
                    job.evidence = reply.evidence ?? []
                    job.state = phase == "copy" ? .copied : .verified
                    job = try await self.persistCopy(job)
                }
                self.message = "Local copy SHA-256 verified. This is not restore proof. Originals remain; removal is disabled."
            } catch {
                if self.saveFailed { throw error }
                job.state = error is CancellationError ? .interrupted : .failed
                job.issue = error is CancellationError ? "Interrupted or unknown outcome. Partial files remain. No retry; verify existing copy explicitly." : error.localizedDescription
                _ = try await self.persistCopy(job)
            }
        }
    }
    /// Explicit read-only verification of existing bytes. Never starts or repairs a copy.
    public func verifyCopy(id: UUID, revision: Int) {
        guard ready, !busy, !saveFailed, var job = copies.first(where: { $0.id == id && $0.revision == revision }), job.canVerify else {
            error = "Existing-copy verification is unavailable."; return
        }
        start {
            do {
                let result = await self.execute(try GuardianCopyWorker.request(root: self.root.path, job: job, phase: "verify"))
                let reply = try GuardianCopyWorker.reply(result, job: job, phase: "verify")
                try Task.checkCancellation()
                if !job.evidence.isEmpty, reply.evidence != job.evidence { throw CancellationError() }
                job.evidence = reply.evidence ?? []; job.state = .verified; job.issue = ""
            } catch {
                job.state = error is CancellationError ? .interrupted : .failed
                job.issue = error is CancellationError ? "Existing-copy outcome remains unknown. No new files were created." : error.localizedDescription
            }
            _ = try await self.persistCopy(job)
        }
    }
    private func persistCopy(_ job: GuardianCopyJob) async throws -> GuardianCopyJob {
        do {
            let saved = try await store.saveGuardianCopy(job)
            copies.removeAll { $0.id == saved.id }; copies.insert(saved, at: 0); saveFailed = false
            return saved
        } catch { saveFailed = true; throw error }
    }
    private func invalidateRestoreReview() { restoreGeneration += 1; restoreReview = nil }
    public func cancelRestoreReview() { invalidateRestoreReview() }
    public func canPrepareRestore(_ copy: GuardianCopyJob) -> Bool {
        ready && !busy && !saveFailed && copy.state == .verified && copy.revision > 0 &&
        recoveryTarget.hasPrefix("/") && restores.count < 20 && !restores.contains { $0.copyID == copy.id }
    }
    /// Explicit read-only content check. Does not save a job or approve a restore.
    public func prepareRestore(copyID: UUID) {
        guard let copy = copies.first(where: { $0.id == copyID }), canPrepareRestore(copy) else { error = "Choose a separate recovery folder and a verified copy without a restore attempt."; return }
        invalidateRestoreReview()
        let target = recoveryTarget, id = UUID(), submitted = restoreGeneration
        start(invalidateRestore: false) {
            let request = try GuardianRestoreWorker.prepare(root: self.root.path, id: id, copy: copy, target: target)
            let result = await self.execute(request)
            let reply = try GuardianRestoreWorker.reply(result, id: id, phase: "prepare")
            try Task.checkCancellation()
            guard self.restoreGeneration == submitted, let spec = reply.spec else { return }
            self.restoreReview = try GuardianRestoreJob(id: id, copy: copy, target: target, spec: spec, hash: reply.specHash)
        }
    }
    public func approveRestore(_ reviewed: GuardianRestoreJob) {
        guard restoreReview == reviewed else { error = "Restore review was cancelled, replaced or closed. Prepare a new review."; return }
        invalidateRestoreReview()
        guard ready, !busy, !saveFailed, reviewed.revision == 0, let details = reviewed.details,
              recoveryTarget == details.target, let copy = copies.first(where: { $0.id == reviewed.copyID }),
              canPrepareRestore(copy), copy.revision == reviewed.copyRevision,
              (try? GuardianRestoreJob.Source(copy: copy)) == details.source else { error = "Restore approval is stale. Reload and review again."; return }
        start {
            var job = try await self.persistRestore(reviewed)
            do {
                for phase in ["restore", "verify"] {
                    try Task.checkCancellation()
                    let result = await self.execute(try GuardianRestoreWorker.request(root: self.root.path, job: job, phase: phase))
                    let reply = try GuardianRestoreWorker.reply(result, id: job.id, phase: phase, hash: job.specHash)
                    try Task.checkCancellation()
                    guard reply.folder == job.folder, let evidence = reply.evidence else { throw CancellationError() }
                    if phase == "verify", job.evidence != evidence { throw CancellationError() }
                    job.evidence = evidence; job.state = phase == "restore" ? .restored : .verified
                    try job.validate(); job = try await self.persistRestore(job)
                }
                self.message = "Local restore SHA-256 verified from the saved copy without original-file access. Removal remains disabled."
            } catch {
                if self.saveFailed { throw error }
                job.state = error is CancellationError ? .interrupted : .failed
                job.issue = error is CancellationError ? "Interrupted or unknown restore. Partial files remain; check existing bytes explicitly. No restart or repair." : error.localizedDescription
                _ = try await self.persistRestore(job)
            }
        }
    }
    public func verifyRestore(id: UUID, revision: Int) {
        guard ready, !busy, !saveFailed, var job = restores.first(where: { $0.id == id && $0.revision == revision }), job.canVerify else { error = "Existing-restore verification unavailable."; return }
        start {
            do {
                let result = await self.execute(try GuardianRestoreWorker.request(root: self.root.path, job: job, phase: "verify"))
                let reply = try GuardianRestoreWorker.reply(result, id: job.id, phase: "verify", hash: job.specHash)
                try Task.checkCancellation()
                guard reply.folder == job.folder, let evidence = reply.evidence else { throw CancellationError() }
                if !job.evidence.isEmpty, job.evidence != evidence { throw CancellationError() }
                job.evidence = evidence; job.state = .verified; job.issue = ""; try job.validate()
            } catch {
                job.state = error is CancellationError ? .interrupted : .failed
                job.issue = error is CancellationError ? "Restore evidence remains unknown. No new files were created." : error.localizedDescription
            }
            _ = try await self.persistRestore(job)
        }
    }
    private func persistRestore(_ job: GuardianRestoreJob) async throws -> GuardianRestoreJob {
        do {
            let saved = try await store.saveGuardianRestore(job)
            restores.removeAll { $0.id == saved.id }; restores.insert(saved, at: 0); saveFailed = false
            return saved
        } catch { saveFailed = true; throw error }
    }
    private func persist(_ value: GuardianArchivePlan) async throws -> GuardianArchivePlan {
        do {
            let saved = try await store.saveArchivePlan(value)
            plans.removeAll { $0.id == saved.id }; plans.insert(saved, at: 0); draft = saved; saveFailed = false
            return saved
        } catch { saveFailed = true; throw error }
    }
    private func start(invalidateRestore: Bool = true, _ operation: @escaping @MainActor () async throws -> Void) {
        if invalidateRestore { invalidateRestoreReview() }
        pendingCopyReview = nil
        busy = true; error = ""
        task = Task {
            do { try await operation() }
            catch { self.error = Task.isCancelled ? "Work cancelled. Saved records and any partial files were kept." : error.localizedDescription }
            busy = false; task = nil
        }
    }
    public func cancel() { pendingCopyReview = nil; invalidateRestoreReview(); task?.cancel() }
    public func wait() async { await task?.value }
}
