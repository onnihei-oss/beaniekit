import Foundation
import CryptoKit

// Roundtable benchmark runner: task x arm (x2 for runTwice tasks when the arms file says repeat), resumable,
// stops cleanly when the budget guard (or a provider limit) refuses, and writes the owner's blind pairwise pack.

public struct BenchOutput: Codable, Equatable, Sendable {
    public var taskID: String
    public var armID: String
    public var rep: Int
    /// `complete`, `failed`, or `stopped` (a budget or provider stop; a table run is kept and resumed next time).
    public var state: String
    public var error: String?
    public var document: String?
    public var sessionID: UUID?
    public var runID: UUID?
    public var measures: BenchMeasures?
    public var run: TableRun?
    /// The provider boundary's error code (`buildBudget`, `quotaOrBilling`, a pause code...) when there was one.
    public var errorCode: String? = nil
    /// Every call the arm made (direct arms; table arms keep theirs in `run`). Accounting survives failures.
    public var calls: [BenchCall]? = nil
    /// sha256 of the task file bytes plus the arm config; a resume reports a change.
    public var fingerprint: String? = nil
    /// Seconds spent so far on a stopped or failed pair.
    public var seconds: Double? = nil

    public var complete: Bool { state == "complete" && document != nil }
    public var stopped: Bool { state == "stopped" }
}

public struct BenchArmAverage: Codable, Equatable, Sendable {
    public var arm: String
    public var completed: Int
    public var flawRecall: Double?
    public var constraintPass: Double?
    public var resolveShare: Double?
    public var quoteShare: Double?
    public var words: Double
    public var calls: Double
    public var tokens: Double
    public var openRouterUSD: Double
    public var seconds: Double
    public var standaloneCalls: Double?
    public var standaloneTokens: Double?
    public var standaloneOpenRouterUSD: Double?
    public var standaloneSeconds: Double?
}

/// Mean absolute difference between run 1 and run 2 of the same task, over the runTwice tasks both runs finished.
public struct BenchVariation: Codable, Equatable, Sendable {
    public var arm: String
    public var pairs: Int
    public var flawRecall: Double?
    public var constraintPass: Double?
    public var words: Double
    public var tokens: Double
    public var openRouterUSD: Double
}

public struct BenchSummary: Codable, Equatable, Sendable {
    public var ran: [String] = []
    public var skippedExisting: [String] = []
    public var skippedOther: [String] = []
    public var failed: [String] = []
    public var stopped: [String] = []
    public var notRun: [String] = []
    /// Pairs whose task file or arm config changed since they ran; skipped unless the run was told to rerun them.
    public var changed: [String] = []
    public var remeasured: [String] = []
    /// Arm id -> why it was switched off for the rest of the bench.
    public var disabledArms: [String: String] = [:]
    public var budgetExhausted = false
    public var stopReason: String?
    public var line: String {
        "ran \(ran.count), already done \(skippedExisting.count), skipped \(skippedOther.count), failed \(failed.count), stopped \(stopped.count), not run \(notRun.count)"
            + (changed.isEmpty ? "" : ", changed since run \(changed.count)")
            + (remeasured.isEmpty ? "" : ", remeasured \(remeasured.count)")
            + (disabledArms.isEmpty ? "" : ", arms disabled: " + disabledArms.keys.sorted().joined(separator: ","))
            + (budgetExhausted ? " (budget exhausted: \(stopReason ?? "provider refused"))" : "")
    }
}

struct BenchResultsFile: Codable {
    var generatedAt: Date
    var arms: [String]
    var tasks: [String]
    var reference: String
    var entries: [BenchOutput]
    var averages: [BenchArmAverage]
    var variation: [BenchVariation]
    var notRun: [String]
    var changed: [String]
    var disabledArms: [String: String]
    var budgetExhausted: Bool
    var stopReason: String?
}

/// The blind key: pair id -> which arm sat in X and in Y. Not to be opened before judging.
struct BenchBlindKeyEntry: Codable, Equatable {
    var pair: String
    var task: String
    var x: String
    var y: String
}

public enum BenchDocument {
    /// The finished document without the receipt and claim marks, so nothing in it names the arm, models or cost.
    public static func render(_ run: TableRun) -> String {
        let full = TableRender.markdown(run)
        let cuts = ["\n\n## Claim marks", "\n\n## Receipt"].compactMap { full.range(of: $0)?.lowerBound }
        guard let cut = cuts.min() else { return full }
        return String(full[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum BenchPrompts {
    private static let plain = "Plain Markdown only: no JSON, no code fence around the whole answer, no preface about what you are doing."
    static func solo(_ charter: TableCharter) -> String {
        [TablePrompts.preamble, TablePrompts.charterText(charter),
         "Answer the goal directly as a finished Markdown document that delivers: \(charter.rubric). Cover the central topics, respect every constraint, "
            + "and give sources only if you are sure they are real; never invent URLs. " + plain].joined(separator: "\n\n")
    }
    /// Self-refine step 2: a critique and nothing else.
    static func critique(_ charter: TableCharter, draft: String) -> String {
        [TablePrompts.preamble, TablePrompts.charterText(charter), "YOUR ANSWER:\n" + draft,
         "Write the critique only. Check your answer against the charter: the goal, every constraint, the rubric and each central topic. "
            + "List the concrete problems and what to change for each. Do not rewrite the answer."].joined(separator: "\n\n")
    }
    /// Self-refine step 3: the revision, given the draft and the critique.
    static func revise(_ charter: TableCharter, draft: String, critique: String) -> String {
        [TablePrompts.preamble, TablePrompts.charterText(charter), "YOUR ANSWER:\n" + draft, "YOUR CRITIQUE:\n" + critique,
         "Revise your answer so that it fixes every point of the critique. Return only the revised answer. " + plain].joined(separator: "\n\n")
    }
    /// Best-of-3: the same model picks the best of its three drafts and polishes it (no cross-review).
    static func pickBest(_ charter: TableCharter, drafts: [String]) -> String {
        var parts = [TablePrompts.preamble, TablePrompts.charterText(charter)]
        for (i, d) in drafts.enumerated() { parts.append("CANDIDATE \(i + 1):\n" + d) }
        parts.append("Pick the single candidate that best serves the charter, then polish it: fix errors and weak spots, keep its structure, "
                     + "and respect every constraint. Return only the final answer. " + plain)
        return parts.joined(separator: "\n\n")
    }
}

public actor BenchRunner {
    private struct Job { var task: BenchTask; var arm: BenchArm; var rep: Int }
    private enum Outcome { case skipped(String), done(BenchOutput) }
    /// A pause or failure with one of these codes switches the arm off for the rest of the bench.
    static let disableCodes: Set<String> = ["modelUnavailable", "localUnavailable", "quotaOrBilling"]
    /// These stop the whole bench.
    static let stopCodes: Set<String> = [BudgetGuardClient.refusalCode, "rateLimited"]

    private let tasks: [BenchTask]
    private let file: BenchArmsFile
    private let out: URL
    private let store: RoundtableStore
    private let service: TableRoundtableService
    private let client: any TableCalling
    private let fetcher: (any BenchFetching)?
    private let presets: @Sendable (TableTier, TableMode) async throws -> TableSetup
    private let clock: @Sendable () -> Double
    private let now: @Sendable () -> Date
    private let seed: UInt64
    private let rerunChanged: Bool
    private let refetch: Bool
    private let refetchLog = BenchFetchCache.Log()
    private let progress: @Sendable (String) -> Void
    private var sessions: [String: UUID] = [:]

    public init(tasks: [BenchTask], arms: BenchArmsFile, out: URL, store: RoundtableStore, service: TableRoundtableService,
                client: any TableCalling, fetcher: (any BenchFetching)?,
                presets: @escaping @Sendable (TableTier, TableMode) async throws -> TableSetup,
                clock: @escaping @Sendable () -> Double = ExecutionClock.seconds, now: @escaping @Sendable () -> Date = { Date() },
                seed: UInt64 = 20_261_123, rerunChanged: Bool = false, refetch: Bool = false,
                progress: @escaping @Sendable (String) -> Void = { _ in }) {
        self.tasks = tasks; file = arms; self.out = out; self.store = store; self.service = service; self.client = client
        self.fetcher = fetcher; self.presets = presets; self.clock = clock; self.now = now; self.seed = seed
        self.rerunChanged = rerunChanged; self.refetch = refetch; self.progress = progress
    }

    // MARK: Paths

    private func name(_ arm: BenchArm, _ rep: Int) -> String { arm.id + (rep > 1 ? "-r\(rep)" : "") }
    private func url(_ job: Job, _ ext: String) -> URL {
        out.appendingPathComponent(job.task.id).appendingPathComponent(name(job.arm, job.rep) + "." + ext)
    }
    private var jobs: [Job] {
        tasks.flatMap { task in
            (1...(task.runTwice && file.repeatRunTwice ? 2 : 1)).flatMap { rep in file.arms.map { Job(task: task, arm: $0, rep: rep) } }
        }
    }
    private func label(_ job: Job) -> String { "\(job.task.id)/\(name(job.arm, job.rep))" }
    private var cacheDirectory: URL { out.appendingPathComponent("fetch-cache") }
    /// Citation checks go through the on-disk cache; nil when checking is off.
    private var measureFetcher: BenchFetchCache? { fetcher.map { BenchFetchCache(live: $0, directory: cacheDirectory, refetch: refetch, log: refetchLog) } }

    private static var encoder: JSONEncoder { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .prettyPrinted]; return e }

    /// sha256 of the task file bytes plus the arm config (and, for a fuse arm, the arm it forks).
    private func fingerprint(_ job: Job) -> String {
        var data = job.task.raw.isEmpty ? Data((job.task.id + "\n" + job.task.brief + "\n" + job.task.question).utf8) : job.task.raw
        data.append(Data("\n--arm--\n".utf8))
        data.append((try? Self.encoder.encode(job.arm)) ?? Data())
        if job.arm.kind == .fuse, let base = file.arms.first(where: { $0.id == job.arm.of }) {
            data.append(Data("\n--base--\n".utf8)); data.append((try? Self.encoder.encode(base)) ?? Data())
        }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Running

    public func run() async throws -> BenchSummary {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        loadSessions()
        var summary = BenchSummary()
        let all = jobs
        var index = 0
        for job in all {
            index += 1
            let tag = "[\(index)/\(all.count)] \(label(job))"
            let existing = loadOutput(job)
            if let existing, existing.complete, FileManager.default.fileExists(atPath: url(job, "md").path) {
                if let stored = existing.fingerprint, stored != fingerprint(job) {
                    if rerunChanged {
                        try? FileManager.default.removeItem(at: url(job, "md"))
                        progress("\(tag): task or arm changed since it ran; rerunning")
                    } else {
                        summary.changed.append(label(job))
                        progress("\(tag): WARNING task or arm changed since it ran; kept (use --rerun-changed to rerun)")
                        continue
                    }
                } else {
                    summary.skippedExisting.append(label(job)); progress("\(tag): already done"); continue
                }
            }
            if summary.budgetExhausted { summary.notRun.append(label(job)); continue }
            if let reason = summary.disabledArms[job.arm.id] {
                summary.skippedOther.append(label(job)); progress("\(tag): skipped (arm disabled: \(reason))"); continue
            }
            let resuming = existing.flatMap { $0.stopped && $0.run != nil ? $0 : nil }
            do {
                switch try await execute(job, resuming: resuming) {
                case .skipped(let reason): summary.skippedOther.append(label(job)); progress("\(tag): skipped (\(reason))")
                case .done(var output):
                    output.fingerprint = fingerprint(job)
                    try write(output, job)
                    switch output.state {
                    case "complete": summary.ran.append(label(job))
                    case "stopped": summary.stopped.append(label(job)); summary.notRun.append(label(job))
                    default: summary.failed.append(label(job))
                    }
                    progress("\(tag): \(describe(output))")
                    if let code = output.errorCode {
                        if Self.disableCodes.contains(code) {
                            summary.disabledArms[job.arm.id] = "\(code)"
                            progress("arm \(job.arm.id) disabled for the rest of the bench (\(code))")
                        }
                        if output.stopped, Self.stopCodes.contains(code) {
                            summary.budgetExhausted = true; summary.stopReason = output.error ?? code
                            progress("stopping the bench: \(output.error ?? code)")
                        }
                    }
                }
            } catch {
                summary.failed.append(label(job)); progress("\(tag): failed (\(error.localizedDescription))")
            }
        }
        try await writeResults(summary: summary)
        return summary
    }

    /// No model call: recompute flaws, constraints, words and citations from the stored documents, then rewrite the results.
    /// Citations reuse stored fetch results unless the runner was made with `refetch`.
    public func remeasure() async throws -> BenchSummary {
        guard FileManager.default.fileExists(atPath: out.path) else { throw SessionStoreError.invalid("There is no output folder to remeasure.") }
        var summary = BenchSummary()
        for job in jobs {
            guard let existing = loadOutput(job), existing.complete, FileManager.default.fileExists(atPath: url(job, "md").path) else { continue }
            summary.remeasured.append(label(job))
            if let stored = existing.fingerprint, stored != fingerprint(job) { summary.changed.append(label(job)) }
        }
        try await writeResults(summary: summary)
        return summary
    }

    private func describe(_ o: BenchOutput) -> String {
        guard o.complete, let m = o.measures else {
            return "\(o.state): " + (o.errorCode.map { "[\($0)] " } ?? "") + (o.error ?? "no document")
        }
        var parts = ["done", "words \(m.words)", "calls \(m.calls)" + (m.reusedCalls > 0 ? "+\(m.reusedCalls) reused" : "")]
        if m.flawsTotal > 0 { parts.append("flaws \(m.flawsFound.count)/\(m.flawsTotal)") }
        if !m.constraints.isEmpty { parts.append("constraints \(m.constraintsPassed)/\(m.constraintsTotal)") }
        if let share = m.resolveShare { parts.append(String(format: "urls resolve %.0f%%", share * 100)) }
        if let share = m.quoteShare { parts.append(String(format: "quotes %.0f%%", share * 100)) }
        parts.append(String(format: "$%.4f %.0fs", m.openRouterUSD, m.seconds))
        return parts.joined(separator: ", ")
    }

    private func execute(_ job: Job, resuming: BenchOutput?) async throws -> Outcome {
        let session = try await sessionID(for: job.task)
        let started = clock()
        if job.arm.isDirect { return .done(await direct(job, session: session, started: started)) }
        if let stopped = resuming, let earlier = stopped.run, earlier.state != .complete {
            progress("\(label(job)): resuming the stopped run")
            do {
                let plan = try TablePlan(sessionID: earlier.sessionID, question: earlier.question, setup: earlier.setup, resume: earlier, choice: nil,
                                         codeContext: earlier.codeContext)
                return .done(await finish(job, run: await service.resume(plan: plan), started: started, prior: stopped.seconds ?? 0))
            } catch { return .done(failure(job, session: session, error.localizedDescription, run: earlier)) }
        }
        if job.arm.kind == .fuse { return await fork(job, started: started) }
        let setup: TableSetup?
        do { setup = try await job.arm.setup(mode: job.task.mode, presets: presets) }
        catch { return .done(failure(job, session: session, error.localizedDescription)) }
        guard let setup else { return .skipped("no table setup") }
        let plan: TablePlan
        do { plan = try TablePlan(sessionID: session, question: job.task.question, setup: setup) }
        catch { return .done(failure(job, session: session, error.localizedDescription)) }
        return .done(await finish(job, run: await service.start(plan: plan), started: started))
    }

    private func failure(_ job: Job, session: UUID?, _ message: String, run: TableRun? = nil, code: String? = nil,
                         calls: [BenchCall]? = nil, seconds: Double? = nil) -> BenchOutput {
        BenchOutput(taskID: job.task.id, armID: job.arm.id, rep: job.rep, state: "failed", error: message, document: nil,
                    sessionID: session, runID: run?.runID, measures: nil, run: run, errorCode: code,
                    calls: calls ?? run?.calls.map(BenchCall.init), seconds: seconds)
    }

    /// A table run turned into an output. A finished run is measured; a budget refusal or a pause is kept as `stopped`
    /// (the run itself is saved so the next invocation resumes it); anything else is a failure with its calls kept.
    private func finish(_ job: Job, run: TableRun, started: Double, prior: Double = 0) async -> BenchOutput {
        let elapsed = prior + clock() - started
        let calls = run.calls.map(BenchCall.init)
        if run.state == .complete, run.edit != nil {
            let document = BenchDocument.render(run)
            let measures = await BenchMeasure.compute(task: job.task, document: document, calls: calls, seconds: elapsed, fetcher: measureFetcher)
            return BenchOutput(taskID: job.task.id, armID: job.arm.id, rep: job.rep, state: "complete", error: nil, document: document,
                               sessionID: run.sessionID, runID: run.runID, measures: measures, run: run, calls: calls, seconds: elapsed)
        }
        var code: String?
        var message = "The table ended as \(run.shownState.rawValue)" + (run.error.map { ": " + $0 } ?? ".")
        if run.calls.contains(where: { $0.errorCode == BudgetGuardClient.refusalCode }) {
            code = BudgetGuardClient.refusalCode; message = run.error ?? "the build budget refused a call"
        } else if run.state == .paused, let pause = run.pause {
            code = pause.code; message = "\(pause.model) \(pause.code) at \(pause.stage.rawValue)"
        }
        guard let code else { return failure(job, session: run.sessionID, message, run: run, seconds: elapsed) }
        return BenchOutput(taskID: job.task.id, armID: job.arm.id, rep: job.rep, state: "stopped", error: message, document: nil,
                           sessionID: run.sessionID, runID: run.runID, measures: nil, run: run, errorCode: code, calls: calls, seconds: elapsed)
    }

    private func fork(_ job: Job, started: Double) async -> Outcome {
        guard let baseID = job.arm.of, let base = file.arms.first(where: { $0.id == baseID }),
              let baseOutput = loadComplete(job.task, base, job.rep), let baseRun = baseOutput.run else {
            return .skipped("the base arm \(job.arm.of ?? "?") has no completed run")
        }
        if baseRun.setup.effectiveCombine == .fuse { return .skipped("\(baseID) already fuses in \(job.task.mode.rawValue) mode") }
        let plan: TablePlan
        do { plan = try TablePlan(fork: baseRun, setup: BenchArm.fused(baseRun.setup)) }
        catch { return .done(failure(job, session: baseRun.sessionID, error.localizedDescription)) }
        return .done(await finish(job, run: await service.start(plan: plan), started: started))
    }

    // MARK: Direct arms (solo, self-refine, best-of-3)

    private func ask(session: UUID, seat: TableSeat, prompt: String, index: Int, runID: UUID) async throws -> (TableCallReply, BenchCall) {
        let request = TableCallRequest(runID: runID, sessionID: session, callIndex: index, stage: .edit, seat: seat, prompt: prompt,
                                       effort: seat.effort ?? .high, maxReplyBytes: 24_000, timeoutSeconds: 240)
        let t0 = clock()
        let reply = try await client.call(request)
        return (reply, BenchCall(provider: seat.provider, model: seat.model, inputTokens: reply.inputTokens, outputTokens: reply.outputTokens,
                                 tokens: reply.totalTokens, costUSD: reply.costUSD, seconds: clock() - t0))
    }

    /// Solo: one call. Self-refine: the solo draft (reused when a solo arm on the same model ran), a critique call, a revise call.
    /// Best-of-3: three drafts, then the same model picks the best and polishes it. Every call made is kept, also on failure.
    private func direct(_ job: Job, session: UUID, started: Double) async -> BenchOutput {
        guard let model = job.arm.model else { return failure(job, session: session, "The arm has no model.") }
        let charter = TableCharter.make(question: job.task.question, mode: job.task.mode)
        let seat = model.seat(), runID = UUID()
        var own: [BenchCall] = []
        var reused: [BenchCall] = []
        func step(_ prompt: String) async throws -> String {
            let (reply, call) = try await ask(session: session, seat: seat, prompt: prompt, index: own.count, runID: runID)
            own.append(call)
            let text = reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw TableCallError(code: "emptyReply", message: "The model returned no text.") }
            return text
        }
        do {
            let document: String
            switch job.arm.kind {
            case .selfRefine:
                let draft: String
                if let solo = file.arms.first(where: { $0.kind == .solo && $0.model == model }),
                   let earlier = loadComplete(job.task, solo, job.rep), let text = earlier.document {
                    draft = text
                    reused = (earlier.calls ?? [BenchCall(provider: seat.provider, model: seat.model, tokens: earlier.measures?.tokens,
                                                           seconds: earlier.measures?.seconds ?? 0)]).map(\.asReused)
                } else { draft = try await step(BenchPrompts.solo(charter)) }
                let critique = try await step(BenchPrompts.critique(charter, draft: draft))
                document = try await step(BenchPrompts.revise(charter, draft: draft, critique: critique))
            case .bestOf3:
                var drafts: [String] = []
                for _ in 0..<3 { drafts.append(try await step(BenchPrompts.solo(charter))) }
                document = try await step(BenchPrompts.pickBest(charter, drafts: drafts))
            default:
                document = try await step(BenchPrompts.solo(charter))
            }
            let calls = reused + own
            let measures = await BenchMeasure.compute(task: job.task, document: document, calls: calls, seconds: clock() - started, fetcher: measureFetcher)
            return BenchOutput(taskID: job.task.id, armID: job.arm.id, rep: job.rep, state: "complete", error: nil, document: document,
                               sessionID: session, runID: runID, measures: measures, run: nil, calls: calls, seconds: clock() - started)
        } catch {
            let failed = error as? TableCallError
            let code = failed?.code
            var output = failure(job, session: session, failed?.message ?? error.localizedDescription, code: code,
                                 calls: reused + own, seconds: clock() - started)
            output.runID = runID
            if let code, Self.stopCodes.contains(code) { output.state = "stopped" }
            return output
        }
    }

    // MARK: Sessions and files

    private var sessionsFile: URL { out.appendingPathComponent("sessions.json") }
    private func loadSessions() {
        guard let data = try? Data(contentsOf: sessionsFile), let map = try? JSONDecoder().decode([String: UUID].self, from: data) else { return }
        sessions = map
    }
    /// One session per task, kept across resumed runs.
    private func sessionID(for task: BenchTask) async throws -> UUID {
        if let known = sessions[task.id] { return known }
        var session = RoundtableSession()
        session.title = String("Benchmark \(task.id): \(task.title)".prefix(200)); session.prompt = task.question
        let saved = try await store.save(session)
        sessions[task.id] = saved.id
        try Self.encoder.encode(sessions).write(to: sessionsFile, options: .atomic)
        return saved.id
    }

    private func write(_ output: BenchOutput, _ job: Job) throws {
        try FileManager.default.createDirectory(at: out.appendingPathComponent(job.task.id), withIntermediateDirectories: true)
        try Self.encoder.encode(output).write(to: url(job, "json"), options: .atomic)
        // The document is written last: its presence marks the pair as done.
        if output.complete, let document = output.document { try Data((document + "\n").utf8).write(to: url(job, "md"), options: .atomic) }
    }

    /// The stored output of a pair in any state (complete, failed or stopped), or nil.
    private func loadOutput(_ job: Job) -> BenchOutput? {
        guard let data = try? Data(contentsOf: url(job, "json")) else { return nil }
        return try? JSONDecoder().decode(BenchOutput.self, from: data)
    }
    private func loadComplete(_ task: BenchTask, _ arm: BenchArm, _ rep: Int) -> BenchOutput? {
        let job = Job(task: task, arm: arm, rep: rep)
        guard FileManager.default.fileExists(atPath: url(job, "md").path), let output = loadOutput(job), output.complete else { return nil }
        return output
    }

    // MARK: Results

    /// Recomputes the document-derived measures from the stored `<arm>.md` (and keeps the call fields), rewriting the json when they change.
    private func recompute(_ output: BenchOutput, _ job: Job) async -> BenchOutput {
        guard output.complete, let previous = output.measures,
              let text = try? String(contentsOf: url(job, "md"), encoding: .utf8) else { return output }
        let document = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let cache = measureFetcher
        // Statuses stored by an earlier version (no page text) are reused; their quotes need `--refetch` to be checked.
        for citation in previous.citations { cache?.seed(url: citation.url, status: citation.status, error: citation.status == nil ? citation.note : nil) }
        var updated = output
        updated.measures = await BenchMeasure.applyDocument(to: previous, task: job.task, document: document, fetcher: cache)
        if updated.measures != previous { try? Self.encoder.encode(updated).write(to: url(job, "json"), options: .atomic) }
        return updated
    }

    private func writeResults(summary: BenchSummary) async throws {
        var entries: [BenchOutput] = []
        var missing: [String] = []
        var changed: [String] = []
        for job in jobs {
            guard var output = loadOutput(job) else { missing.append(label(job)); continue }
            if output.complete {
                output = await recompute(output, job)
                if let stored = output.fingerprint, stored != fingerprint(job) { changed.append(label(job)) }
            }
            entries.append(output)
        }
        let notRun = missing + entries.filter(\.stopped).map { "\($0.taskID)/\($0.armID)" + ($0.rep > 1 ? "-r\($0.rep)" : "") }
        let averages = file.arms.map { arm in Self.average(arm.id, entries.filter { $0.armID == arm.id && $0.complete }) }
        let slim = entries.map { var e = $0; e.run = nil; return e }
        let results = BenchResultsFile(generatedAt: now(), arms: file.arms.map(\.id), tasks: tasks.map(\.id), reference: file.referenceArm,
                                       entries: slim, averages: averages, variation: Self.variation(arms: file.arms.map(\.id), entries: entries),
                                       notRun: notRun, changed: changed, disabledArms: summary.disabledArms,
                                       budgetExhausted: summary.budgetExhausted, stopReason: summary.stopReason)
        let encoder = Self.encoder; encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(results).write(to: out.appendingPathComponent("results.json"), options: .atomic)
        try Data(Self.resultsMarkdown(results).utf8).write(to: out.appendingPathComponent("RESULTS.md"), options: .atomic)
        let (pack, key) = blindPack(entries: entries)
        try Data(pack.utf8).write(to: out.appendingPathComponent("blind-pairs.md"), options: .atomic)
        try Self.encoder.encode(key).write(to: out.appendingPathComponent("blind-key.json"), options: .atomic)
    }

    static func average(_ arm: String, _ done: [BenchOutput]) -> BenchArmAverage {
        let ms = done.compactMap(\.measures)
        func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
        let passes = ms.filter { $0.constraintsTotal > 0 }.map { Double($0.constraintsPassed) / Double($0.constraintsTotal) }
        return BenchArmAverage(arm: arm, completed: done.count, flawRecall: mean(ms.compactMap(\.flawRecall)), constraintPass: mean(passes),
                               resolveShare: mean(ms.compactMap { $0.resolveShare ?? $0.citationShare }), quoteShare: mean(ms.compactMap(\.quoteShare)),
                               words: mean(ms.map { Double($0.words) }) ?? 0,
                               calls: mean(ms.map { Double($0.calls) }) ?? 0, tokens: mean(ms.map { Double($0.tokens) }) ?? 0,
                               openRouterUSD: mean(ms.map(\.openRouterUSD)) ?? 0, seconds: mean(ms.map(\.seconds)) ?? 0,
                               standaloneCalls: mean(ms.compactMap { $0.standaloneCalls.map(Double.init) }),
                               standaloneTokens: mean(ms.compactMap { $0.standaloneTokens.map(Double.init) }),
                               standaloneOpenRouterUSD: mean(ms.compactMap(\.standaloneOpenRouterUSD)),
                               standaloneSeconds: mean(ms.compactMap(\.standaloneSeconds)))
    }

    static func variation(arms: [String], entries: [BenchOutput]) -> [BenchVariation] {
        func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
        func passRate(_ m: BenchMeasures) -> Double? { m.constraintsTotal > 0 ? Double(m.constraintsPassed) / Double(m.constraintsTotal) : nil }
        return arms.compactMap { arm in
            var pairs: [(BenchMeasures, BenchMeasures)] = []
            for task in Set(entries.filter { $0.armID == arm && $0.rep == 2 }.map(\.taskID)).sorted() {
                guard let a = entries.first(where: { $0.taskID == task && $0.armID == arm && $0.rep == 1 && $0.complete })?.measures,
                      let b = entries.first(where: { $0.taskID == task && $0.armID == arm && $0.rep == 2 && $0.complete })?.measures else { continue }
                pairs.append((a, b))
            }
            guard !pairs.isEmpty else { return nil }
            func absDiff(_ f: (BenchMeasures) -> Double?) -> [Double] { pairs.compactMap { p in f(p.0).flatMap { x in f(p.1).map { abs(x - $0) } } } }
            return BenchVariation(arm: arm, pairs: pairs.count, flawRecall: mean(absDiff { $0.flawRecall }), constraintPass: mean(absDiff(passRate)),
                                  words: mean(absDiff { Double($0.words) }) ?? 0, tokens: mean(absDiff { Double($0.tokens) }) ?? 0,
                                  openRouterUSD: mean(absDiff { $0.openRouterUSD }) ?? 0)
        }
    }

    private static func pct(_ v: Double?) -> String { v.map { String(format: "%.0f%%", $0 * 100) } ?? "n/a" }
    private static func cell(_ text: String) -> String { text.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ") }
    /// "own" alone, or "own (alone N)" when a reused part makes the standalone figure larger.
    private static func both(_ own: String, _ standalone: String?) -> String { standalone.map { $0 != own ? "\(own) (alone \($0))" : own } ?? own }

    static func resultsMarkdown(_ r: BenchResultsFile) -> String {
        var lines = ["# Benchmark results", "",
                     "Automatic measures only; the primary measure is your blind pairwise preference (`blind-pairs.md`).",
                     "False alarms are not computed (`n/a`): a finding that matches no planted flaw cannot be told from a real extra defect without judging.",
                     "Citations are read from the document text for every arm alike: **Resolve** = cited https URLs that answered 2xx; **Quotes** = quoted strings "
                        + "next to a URL (same line) that the fetched page contains.",
                     "Calls, tokens, dollars and seconds show what the arm itself spent; when it reused earlier work (self-refine's solo draft, the kept stages of a fuse fork) "
                        + "the standalone total (own + reused) follows as `(alone N)`.", ""]
        if r.budgetExhausted { lines += ["**Budget exhausted:** \(r.stopReason ?? "a provider refused"). The pairs listed under 'Not run' were not finished; stopped table runs resume on the next invocation.", ""] }
        if !r.disabledArms.isEmpty {
            lines += ["**Arms disabled for the rest of the bench:**"] + r.disabledArms.sorted { $0.key < $1.key }.map { "- \($0.key): \($0.value)" } + [""]
        }
        if !r.changed.isEmpty {
            lines += ["**Changed since they ran (kept, not rerun; pass `--rerun-changed`):**"] + r.changed.map { "- " + $0 } + [""]
        }
        lines += ["## Per task and arm", "",
                  "| Task | Arm | State | Flaws found | Constraints | Resolve | Quotes | Words | Calls | Tokens | OpenRouter $ | Seconds |",
                  "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |"]
        for e in r.entries {
            let label = e.rep > 1 ? "\(e.armID) (run \(e.rep))" : e.armID
            guard e.complete, let m = e.measures else {
                let why = cell(e.errorCode ?? String((e.error ?? "").prefix(60)))
                lines.append("| \(e.taskID) | \(label) | \(e.state)\(why.isEmpty ? "" : " (\(why))") | | | | | | | | | |"); continue
            }
            let flaws = m.flawsTotal == 0 ? "n/a" : "\(m.flawsFound.count)/\(m.flawsTotal)" + (m.flawsFound.isEmpty ? "" : " (\(m.flawsFound.joined(separator: ",")))")
            let resolve = !m.citationsChecked ? "not checked (\(m.cited) cited)" : (m.cited == 0 ? "none cited" : "\(m.citationsValid)/\(m.cited)")
            let quotes = !m.citationsChecked ? "not checked" : ((m.quoted ?? 0) == 0 ? "none" : "\(m.quotesFound ?? 0)/\(m.quoted ?? 0)")
            lines.append("| \(e.taskID) | \(label) | ok | \(flaws) | \(m.constraintsPassed)/\(m.constraintsTotal) | \(resolve) | \(quotes) | \(m.words) | "
                         + both("\(m.calls)", m.standaloneCalls.map(String.init)) + " | "
                         + both("\(m.tokens)" + (m.usageUnknown ? "+" : ""), m.standaloneTokens.map(String.init)) + " | "
                         + both(String(format: "%.4f", m.openRouterUSD), m.standaloneOpenRouterUSD.map { String(format: "%.4f", $0) }) + " | "
                         + both(String(format: "%.0f", m.seconds), m.standaloneSeconds.map { String(format: "%.0f", $0) }) + " |")
        }
        lines += ["", "## Per-arm averages", "",
                  "| Arm | Completed | Flaw recall | Constraints passed | Resolve | Quotes | Words | Calls | Tokens | OpenRouter $ | Seconds |",
                  "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |"]
        for a in r.averages {
            lines.append("| \(a.arm) | \(a.completed) | \(pct(a.flawRecall)) | \(pct(a.constraintPass)) | \(pct(a.resolveShare)) | \(pct(a.quoteShare)) | "
                         + both(String(format: "%.0f", a.words), nil) + " | "
                         + both(String(format: "%.1f", a.calls), a.standaloneCalls.map { String(format: "%.1f", $0) }) + " | "
                         + both(String(format: "%.0f", a.tokens), a.standaloneTokens.map { String(format: "%.0f", $0) }) + " | "
                         + both(String(format: "%.4f", a.openRouterUSD), a.standaloneOpenRouterUSD.map { String(format: "%.4f", $0) }) + " | "
                         + both(String(format: "%.0f", a.seconds), a.standaloneSeconds.map { String(format: "%.0f", $0) }) + " |")
        }
        if !r.variation.isEmpty {
            lines += ["", "## Run-to-run variation", "",
                      "Mean absolute difference between run 1 and run 2 of the same task (tasks marked runTwice, both runs finished): how much a measure moves with no change at all.", "",
                      "| Arm | Task pairs | Flaw recall | Constraints passed | Words | Tokens | OpenRouter $ |", "| --- | --- | --- | --- | --- | --- | --- |"]
            for v in r.variation {
                lines.append("| \(v.arm) | \(v.pairs) | \(v.flawRecall.map { String(format: "%.0f pts", $0 * 100) } ?? "n/a") | "
                             + "\(v.constraintPass.map { String(format: "%.0f pts", $0 * 100) } ?? "n/a") | "
                             + String(format: "%.0f | %.0f | %.4f", v.words, v.tokens, v.openRouterUSD) + " |")
            }
        }
        if !r.notRun.isEmpty { lines += ["", "## Not run", ""] + r.notRun.map { "- " + $0 } }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: Blind pairs

    /// Each non-reference arm against the reference arm, per task (first run only). The pair id and the X/Y orientation come from a
    /// hash of (seed, task, reference arm, other arm), and the pairs are ordered by that hash, so adding or losing a pair never
    /// renumbers or flips another. The key file is merged with the one already on disk. Documents go through `BenchBlind.sanitize`.
    private func blindPack(entries: [BenchOutput]) -> (String, [BenchBlindKeyEntry]) {
        let reference = file.referenceArm
        struct Candidate { var task: BenchTask; var ref: BenchOutput; var alt: BenchOutput; var id: String; var refIsX: Bool }
        var candidates: [Candidate] = []
        for task in tasks {
            guard let ref = entries.first(where: { $0.taskID == task.id && $0.armID == reference && $0.rep == 1 && $0.complete }) else { continue }
            for arm in file.arms where arm.id != reference {
                guard let alt = entries.first(where: { $0.taskID == task.id && $0.armID == arm.id && $0.rep == 1 && $0.complete }) else { continue }
                let hash = BenchBlind.hash(seed: seed, task: task.id, a: reference, b: arm.id)
                candidates.append(Candidate(task: task, ref: ref, alt: alt, id: BenchBlind.pairID(hash), refIsX: hash[8] & 1 == 0))
            }
        }
        candidates.sort { $0.id < $1.id }
        var stored: [String: BenchBlindKeyEntry] = [:]
        if let data = try? Data(contentsOf: out.appendingPathComponent("blind-key.json")),
           let old = try? JSONDecoder().decode([BenchBlindKeyEntry].self, from: data) { for e in old { stored[e.pair] = e } }
        var lines = ["# Blind pairwise pack", "",
                     "For each pair, read the task, then both answers, and tick the better one for that task (or a tie). Do not open `blind-key.json` before judging.", ""]
        for c in candidates {
            // A pair already in the key keeps its recorded orientation.
            let known = stored[c.id]
            let (x, y) = known.map { $0.x == c.ref.armID } ?? c.refIsX ? (c.ref, c.alt) : (c.alt, c.ref)
            stored[c.id] = known ?? BenchBlindKeyEntry(pair: c.id, task: c.task.id, x: x.armID, y: y.armID)
            lines += ["---", "", "## \(c.id) (task \(c.task.id): \(c.task.title))", "", "**Task brief**", ""]
            lines += c.task.question.split(separator: "\n", omittingEmptySubsequences: false).map { "> " + $0 }
            lines += ["", "### Answer X", "", BenchBlind.sanitize(x.document ?? ""), "", "### Answer Y", "", BenchBlind.sanitize(y.document ?? ""), "",
                      "**Your pick:** [ ] X   [ ] Y   [ ] tie", ""]
        }
        if candidates.isEmpty { lines.append("No pairs yet: the reference arm and at least one other arm need a completed answer for the same task.") }
        return (lines.joined(separator: "\n") + "\n", stored.values.sorted { $0.pair < $1.pair })
    }
}

// MARK: - Blind pack helpers

enum BenchBlind {
    /// SHA-256 of seed, task and the two arm ids.
    static func hash(seed: UInt64, task: String, a: String, b: String) -> [UInt8] {
        Array(SHA256.hash(data: Data("\(seed)|\(task)|\(a)|\(b)".utf8)))
    }
    static func pairID(_ hash: [UInt8]) -> String { "P-" + hash.prefix(4).map { String(format: "%02x", $0) }.joined() }

    private static func replace(_ text: String, _ pattern: String, _ with: String = "") -> String {
        text.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
    }

    /// Source tags and claim refs removed (`[B.3]`, `[A.1, B.2]`, `(B.3)`; bare refs in margin notes too), a receipt or claim-mark section cut.
    static func scrub(_ text: String, margin: Bool = false) -> String {
        let ref = #"[A-Z]\.[iI]?\d{1,3}"#
        var s = replace(text, #"[ \t]*\[\s*"# + ref + #"(?:\s*[,;]\s*"# + ref + #")*\s*\]"#)
        s = replace(s, #"[ \t]*\((?:see |from |per )?"# + ref + #"(?:\s*[,;]\s*"# + ref + #")*\)"#)
        if margin {
            s = replace(s, #"[ \t]*\((?:draft |seat |by )?[A-Za-z]\)[ \t]*"#, " ")
            s = replace(s, #"\b[A-Z]\.[iI]?\d{1,3}\b"#)
            s = replace(s, #"(?m)^([ \t]*[-*] )[ \t:,;]+"#, "$1")
        }
        s = replace(s, #"(?<=\S)[ \t]{2,}"#, " ")
        s = replace(s, #"[ \t]+([.,;:!?])"#, "$1")
        return s
    }

    private static func heading(_ line: String) -> (level: Int, text: String)? {
        guard let regex = try? NSRegularExpression(pattern: #"^(#{1,6})\s+(.+?)\s*#*\s*$"#),
              let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) else { return nil }
        return (m.range(at: 1).length, (line as NSString).substring(with: m.range(at: 2)))
    }

    /// The same skeleton for every arm: Answer, Work, Risks, Alternatives, Sources; empty sections omitted. The first `#` title, the
    /// receipt and the claim marks are dropped.
    static func sanitize(_ document: String) -> String {
        let lines = document.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var preamble: [String] = []
        var sections: [(heading: String, body: [String])] = []
        var fenced = false, titled = false
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { fenced.toggle() }
            if !fenced, let h = heading(line), h.level <= 2 {
                if h.level == 1, !titled, sections.isEmpty, preamble.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { titled = true; continue }
                sections.append((h.text, [])); continue
            }
            if sections.isEmpty { preamble.append(line) } else { sections[sections.count - 1].body.append(line) }
        }
        var answer = preamble, risks: [String] = [], alternatives: [String] = [], sources: [String] = []
        var work: [(String, [String])] = []
        func isWord(_ key: String, _ pattern: String) -> Bool { key.range(of: #"\b(?:"# + pattern + #")\b"#, options: .regularExpression) != nil }
        for section in sections {
            let key = section.heading.lowercased()
            if key.contains("claim mark") || key.hasPrefix("receipt") { continue }
            else if isWord(key, "risks?") { risks += section.body }
            else if isWord(key, "alternatives?") { alternatives += section.body }
            else if isWord(key, "sources?|references?|citations?") { sources += section.body }
            else if ["answer", "short answer", "summary", "tl;dr", "recommendation", "bottom line", "verdict"].contains(key) { answer += section.body }
            else { work.append((section.heading, scrub(section.body.joined(separator: "\n"), margin: key.contains("margin note")).components(separatedBy: "\n"))) }
        }
        func block(_ title: String, _ body: [String], margin: Bool = false) -> String? {
            let text = scrub(body.joined(separator: "\n"), margin: margin).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : "#### \(title)\n\n\(text)"
        }
        var parts: [String] = []
        if let a = block("Answer", answer) { parts.append(a) }
        let workText = work.compactMap { heading, body -> String? in
            let text = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : "**\(heading)**\n\n\(text)"
        }.joined(separator: "\n\n")
        if !workText.isEmpty { parts.append("#### Work\n\n" + workText) }
        for (title, body) in [("Risks", risks), ("Alternatives", alternatives), ("Sources", sources)] { if let b = block(title, body) { parts.append(b) } }
        let result = parts.joined(separator: "\n\n")
        return result.isEmpty ? scrub(document).trimmingCharacters(in: .whitespacesAndNewlines) : replace(result, #"\n{3,}"#, "\n\n")
    }
}
