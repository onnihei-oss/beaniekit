import Foundation

/// Runs table plans against `RoundtableStore`: every engine checkpoint is saved as a table-run record
/// (tracked revision, so a second writer makes the engine stop), and every call with reported usage lands
/// in the registry's usage ledger. The service never sees a provider key; the client does.
public actor TableRoundtableService {
    private let store: RoundtableStore
    private let registry: ModelRegistry?
    private let client: any TableCalling
    private let now: @Sendable () -> Date
    private let clock: @Sendable () -> Double
    private let sleeper: @Sendable (Int) async -> Void
    private let costEstimate: @Sendable (TableSeat, Int, Int) -> Double?
    private let timerUnit: UInt64
    private var engines: [UUID: TableEngine] = [:]
    private var revisions: [UUID: Int] = [:]
    private var ledgered = Set<String>()
    /// Plan ids this service has already run, and the run ids running right now, across engine instances.
    private var consumedPlans = Set<UUID>()
    private var activeRuns = Set<UUID>()
    private var saveChain: Task<Void, Error>?

    /// `now` is the wall clock (receipts, ledger); `clock` is the monotonic clock for deadlines.
    public init(store: RoundtableStore, registry: ModelRegistry?, client: any TableCalling,
                now: @escaping @Sendable () -> Date = { Date() },
                clock: @escaping @Sendable () -> Double = ExecutionClock.seconds,
                sleeper: @escaping @Sendable (Int) async -> Void = { seconds in
                    try? await Task.sleep(nanoseconds: UInt64(max(0, seconds)) * 1_000_000_000)
                },
                costEstimate: @escaping @Sendable (TableSeat, Int, Int) -> Double? = { _, _, _ in nil },
                timerUnit: UInt64 = 1_000_000_000) {
        self.store = store; self.registry = registry; self.client = client; self.now = now; self.clock = clock
        self.sleeper = sleeper; self.costEstimate = costEstimate; self.timerUnit = timerUnit
    }

    public func start(plan: TablePlan) async -> TableRun { await run(plan) }

    /// A resume is a plan carrying the paused or interrupted run (and, for a paused run, the owner's choice).
    public func resume(plan: TablePlan) async -> TableRun {
        guard plan.resume != nil else {
            var refusal = TableRun(runID: UUID(), sessionID: plan.sessionID, question: plan.question, setup: plan.setup, charter: plan.charter)
            refusal.state = .failed; refusal.error = "Resume needs a plan that carries the earlier run."
            return refusal
        }
        return await run(plan)
    }

    /// The session's saved runs. A row that cannot be read is skipped (see `runsReport`).
    public func runs(sessionID: UUID) async throws -> [TableRun] { try await runsReport(sessionID: sessionID).runs }

    /// The readable runs plus how many saved rows could not be read (bad row, undecodable, or not matching its row).
    /// One bad row no longer hides the session's other runs; the bad row stays in the database untouched.
    public func runsReport(sessionID: UUID) async throws -> (runs: [TableRun], unreadable: Int) {
        let stored = try await store.tableRunPayloadsSkippingUnreadable(sessionID: sessionID)
        var loaded: [TableRun] = [], unreadable = stored.unreadable
        for row in stored.rows {
            guard let run = try? JSONDecoder().decode(TableRun.self, from: row.payload),
                  run.runID == row.runID, run.sessionID == sessionID, (try? run.validate()) != nil else { unreadable += 1; continue }
            loaded.append(run)
        }
        return (loaded, unreadable)
    }

    /// The plain sentence for a count of unreadable runs, or nil when there are none.
    public static func unreadableText(_ count: Int) -> String? {
        count <= 0 ? nil : (count == 1 ? "1 earlier run could not be read. It was kept, not deleted."
                                      : "\(count) earlier runs could not be read. They were kept, not deleted.")
    }

    public func requestPause(runID: UUID) async {
        if let engine = engines[runID] { await engine.requestPause(runID: runID) } else { pendingPauses.insert(runID) }
    }
    /// Pauses asked for before the run's engine exists; applied when it is created.
    private var pendingPauses: Set<UUID> = []

    public func progress(runID: UUID) async -> TableRun? {
        guard let engine = engines[runID] else { return nil }
        return await engine.progress(runID: runID)
    }

    public func saveSetup(_ setup: TableSetup, sessionID: UUID) async throws {
        try setup.validate()
        try await store.saveTableSetupPayload(sessionID: sessionID, payload: Self.encoder.encode(setup))
    }

    public func setup(sessionID: UUID) async throws -> TableSetup? {
        guard let data = try await store.tableSetupPayload(sessionID: sessionID) else { return nil }
        let setup = try JSONDecoder().decode(TableSetup.self, from: data)
        try setup.validate()
        return setup
    }

    // MARK: Running

    private func refusal(_ plan: TablePlan, _ message: String) -> TableRun {
        var run = TableRun(runID: UUID(), sessionID: plan.sessionID, question: plan.question, setup: plan.setup, charter: plan.charter)
        run.state = .failed; run.error = message
        return run
    }

    /// A plan runs once. A first run must have a run id with no stored row; a resume continues the STORED run
    /// (the caller's copy is never trusted) and only while that run is neither complete nor cancelled.
    private func run(_ plan: TablePlan) async -> TableRun {
        var plan = plan
        let runID = plan.resume?.runID ?? plan.id
        guard !activeRuns.contains(runID) else { return refusal(plan, "This run is already active.") }
        guard consumedPlans.insert(plan.id).inserted else { return refusal(plan, "This plan was already used; make a new plan.") }
        let rows: [(runID: UUID, revision: Int, payload: Data)]
        do { rows = try await store.tableRunPayloads(sessionID: plan.sessionID).map { ($0.runID, $0.revision, $0.payload) } }
        catch { return refusal(plan, "The stored runs could not be read, so nothing was started.") }
        let stored = rows.first { $0.runID == runID }
        if let earlier = plan.resume {
            if let stored {
                // The stored payload is the source of truth for the earlier run.
                guard let saved = try? JSONDecoder().decode(TableRun.self, from: stored.payload), saved.runID == runID,
                      saved.sessionID == plan.sessionID else {
                    return refusal(plan, "The stored run could not be read, so it was not resumed.")
                }
                guard saved.state != .complete, saved.state != .cancelled else {
                    return refusal(plan, "That run is already \(saved.state.rawValue); it cannot be resumed.")
                }
                guard let rebuilt = try? TablePlan(sessionID: plan.sessionID, question: plan.question, setup: plan.setup, resume: saved,
                                                   choice: plan.choice, id: plan.id, codeContext: plan.codeContext,
                                                   contextWindows: plan.contextWindows) else {
                    return refusal(plan, "The stored run does not match this resume plan.")
                }
                plan = rebuilt
                revisions[runID] = stored.revision
            } else if earlier.calls.isEmpty || !earlier.calls.allSatisfy({ $0.reused == true }) {
                // Only a fork (a new run id whose earlier calls are all reused) may resume a run that has no stored row.
                return refusal(plan, "No stored run to resume.")
            }
        } else if stored != nil {
            return refusal(plan, "A run with this id already exists; make a new plan.")
        }
        activeRuns.insert(runID); defer { activeRuns.remove(runID) }
        // Calls an earlier session already put in the ledger are ignored (the first row stands).
        let engine = TableEngine(client: client, now: clock, checkpoint: { [self] run in try await checkpoint(run) },
                                 timerUnit: timerUnit, costEstimate: costEstimate, sleeper: sleeper, wallClock: now)
        engines[runID] = engine
        if pendingPauses.remove(runID) != nil { await engine.requestPause(runID: runID) }
        return await engine.execute(plan: plan)
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]; return encoder
    }()

    /// Saves in arrival order, one at a time: the engine checkpoints from parallel calls, and the revision
    /// check must see each save finish before the next one starts.
    private func checkpoint(_ run: TableRun) async throws {
        let previous = saveChain
        let task = Task { [self] in
            _ = await previous?.result
            try await persist(run)
        }
        saveChain = task
        try await task.value
    }

    private func persist(_ run: TableRun) async throws {
        let data = try Self.encoder.encode(run)
        let revision = try await store.saveTableRunPayload(runID: run.runID, sessionID: run.sessionID, payload: data,
                                                           expectedRevision: revisions[run.runID])
        revisions[run.runID] = revision
        await record(run)
    }

    /// Ledger rows for calls whose usage is known. A failed reply parse still cost tokens, so state does not matter.
    private func record(_ run: TableRun) async {
        guard let registry else { return }
        for call in run.calls where call.reused != true && (call.tokens != nil || call.costUSD != nil) {
            let key = "\(run.runID.uuidString):\(call.index)"
            guard ledgered.insert(key).inserted else { continue }
            try? await registry.record(runID: run.runID, callIndex: call.index, provider: call.provider, model: call.requestedModel,
                                       inputTokens: call.inputTokens ?? 0, outputTokens: call.outputTokens ?? 0,
                                       costUSD: call.costUSD ?? 0, at: now())
        }
    }
}

public enum TableCostEstimate {
    /// Worst-case USD for one OpenRouter call from registry prices: prompt at about 3 bytes per token, the full
    /// output allowance (which includes reasoning). Other providers cost nothing per call here.
    public static func closure(registry: [RegistryModel]) -> @Sendable (TableSeat, Int, Int) -> Double? {
        let prices = Dictionary(registry.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return { seat, promptBytes, maxOutputTokens in
            guard seat.provider == .openrouter, let model = prices[seat.model] else { return nil }
            // `maxOutputTokens` already includes reasoning (it is the request's max_tokens).
            let input = Double(promptBytes) / 3, output = Double(maxOutputTokens)
            return (input * model.promptUSDPerMTok + output * model.completionUSDPerMTok) / 1_000_000
        }
    }
}
