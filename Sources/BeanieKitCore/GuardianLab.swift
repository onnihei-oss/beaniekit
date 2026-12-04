import Foundation
import Combine

/// One controller per workspace, cached by the native settings owner like RoundtableLibrary.
@MainActor public final class GuardianLab: ObservableObject {
    @Published public private(set) var jobs: [GuardianJob] = []
    @Published public var selectedID: UUID?
    @Published public private(set) var busy = false
    @Published public private(set) var error = ""
    @Published public private(set) var unsaved = false
    public var current: GuardianJob? { jobs.first { $0.id == selectedID } }
    public var canPrepare: Bool { loaded && !busy && !unsaved && jobs.count < 20 }
    public var workPending: Bool { busy || unsaved }
    private let root: URL
    private let store: RoundtableStore
    private let runner: (@Sendable (ProcessRequest) async -> ScriptResult)?
    private var task: Task<Void, Never>?
    private var loaded = false
    public init(root: URL, runner: (@Sendable (ProcessRequest) async -> ScriptResult)? = nil) {
        self.root = root; self.store = RoundtableStore(root: root); self.runner = runner
    }
    private func execute(_ request: ProcessRequest) async -> ScriptResult {
        if let runner { return await runner(request) }
        return await ScriptRunner.run(request)
    }
    public func load() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        var checkpointWrite = false
        do {
            var values = try await store.guardianJobs()
            for index in values.indices where values[index].execution == .running {
                checkpointWrite = true
                values[index].execution = .interrupted; values[index].validation = .unknown
                values[index].issue = "Interrupted outcome. Reconcile existing evidence; no automatic retry."
                values[index].append("interrupted", values[index].issue)
                values[index] = try await store.saveGuardianJob(values[index])
            }
            jobs = values; if current == nil { selectedID = jobs.first?.id }
            loaded = true; error = ""; unsaved = false
        } catch { self.error = error.localizedDescription; unsaved = unsaved || checkpointWrite }
    }
    public func loadOnce() async { if !loaded { await load() } }
    private func save(_ value: GuardianJob) async throws -> GuardianJob {
        do {
            let saved = try await store.saveGuardianJob(value)
            jobs.removeAll { $0.id == saved.id }; jobs.insert(saved, at: 0)
            selectedID = saved.id; unsaved = false; return saved
        } catch { unsaved = true; throw error }
    }
    public func prepare(_ scenario: GuardianJob.Scenario) {
        guard canPrepare else { return }
        start {
            let id = UUID()
            let request = try GuardianWorker.request(root: self.root.path, id: id, phase: .prepare, scenario: scenario, hash: nil)
            let result = await self.execute(request)
            let reply = try GuardianWorker.decode(result, id: id, phase: .prepare)
            try Task.checkCancellation()
            guard let plan = reply.plan, let hash = reply.planHash else { throw SessionStoreError.invalid("Sample plan unavailable. No copy approved.") }
            _ = try await self.save(GuardianJob(id: id, scenario: scenario, plan: plan, planHash: hash))
        }
    }
    /// The native confirmation supplies the exact displayed snapshot. Approval is consumed before the first await.
    public func approve(id: UUID, revision: Int, hash: String) {
        guard !busy, !unsaved, let value = current, value.id == id, value.revision == revision,
              value.planHash == hash, value.execution == .awaitingApproval else {
            error = "This approval is stale or unavailable. Reopen the saved plan and review again."; return
        }
        start {
            var job = value; job.execution = .running; job.append("approved", "Owner approved this exact sample plan once.")
            job = try await self.save(job)
            do {
                for phase in [GuardianJob.Phase.copy, .verify, .restore] {
                    try Task.checkCancellation()
                    job.phase = phase; job.append(phase.rawValue + "Started", "Starting \(phase.rawValue) on generated samples.")
                    job = try await self.save(job)
                    let request = try GuardianWorker.request(root: self.root.path, id: id, phase: phase, scenario: job.scenario, hash: hash)
                    let result = await self.execute(request)
                    if result.status == .cancelled || result.status == .timedOut { throw CancellationError() }
                    // A non-JSON response is ambiguous; do not label it a proven failure.
                    if (try? JSONDecoder().decode(GuardianWorkerReply.self, from: Data(result.output.utf8))) == nil { throw CancellationError() }
                    let reply = try GuardianWorker.decode(result, id: id, phase: phase)
                    try Task.checkCancellation()
                    if phase != .copy, reply.evidence != job.plannedFiles {
                        throw SessionStoreError.invalid("Sample verification did not match the frozen manifest. Originals remain.")
                    }
                    if phase == .verify { job.validation = .archiveVerified }
                    if phase == .restore { job.validation = .restoreVerified; job.execution = .completed }
                    if let evidence = reply.evidence { job.evidence = evidence }
                    job.append(phase.rawValue + "Finished", phase == .copy ? "Copy completed; bytes are not yet verified." : "\(phase.rawValue.capitalized) SHA-256 checks passed.")
                    job = try await self.save(job)
                }
            } catch {
                // Persistence failure must stop dispatch; leave the durable checkpoint for later reconciliation.
                if self.unsaved { throw error }
                job.execution = error is CancellationError ? .interrupted : .failed
                job.validation = error is CancellationError ? .unknown : .failed
                job.issue = error is CancellationError ? "Interrupted outcome. Existing evidence needs read-only reconciliation." : error.localizedDescription
                job.append("stopped", job.issue)
                _ = try await self.save(job)
            }
        }
    }
    public func reconcile(id: UUID, revision: Int) {
        guard !busy, !unsaved, let value = current, value.id == id, value.revision == revision, value.canReconcile else { error = "Reconciliation is unavailable for this saved state."; return }
        start {
            var job = value
            do {
                let request = try GuardianWorker.request(root: self.root.path, id: id, phase: .reconcile, scenario: job.scenario, hash: job.planHash)
                let result = await self.execute(request)
                let reply = try GuardianWorker.decode(result, id: id, phase: .reconcile)
                try Task.checkCancellation()
                guard reply.evidence == job.plannedFiles else { throw SessionStoreError.invalid("Incomplete reconciliation evidence.") }
                job.phase = .reconcile; job.evidence = reply.evidence ?? []
                job.execution = .completed; job.validation = .restoreVerified; job.issue = ""
                job.append("reconciled", "Existing archive and recovery bytes verified without new copies. Owner review is pending.")
            } catch {
                job.validation = .unknown; job.issue = "Existing evidence did not prove a complete restore. Partial files remain; prepare a new sample job if needed."
                job.append("reconciliationIncomplete", job.issue)
            }
            _ = try await self.save(job)
        }
    }
    public func accept(id: UUID, revision: Int) {
        guard !busy, !unsaved, var value = current, value.id == id, value.revision == revision, value.canAccept else { error = "Owner review is unavailable for this saved state."; return }
        start {
            value.review = .accepted; value.append("ownerReviewed", "Owner marked this sample result reviewed. No removal permission granted.")
            _ = try await self.save(value)
        }
    }
    private func start(_ operation: @escaping @MainActor () async throws -> Void) {
        busy = true; error = ""
        task = Task {
            do { try await operation() } catch { self.error = error.localizedDescription }
            busy = false; task = nil
        }
    }
    public func cancel() { task?.cancel() }
    public func wait() async { await task?.value }
}
