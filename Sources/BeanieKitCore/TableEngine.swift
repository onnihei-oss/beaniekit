import Foundation

/// Runs one table as a stage machine over `TableRun` (design section 4 with R1, R2, R11, R12).
/// Each stage runs only if its output is missing, so a stopped run resumes without repeating
/// finished work. The engine only sees `TableCalling`, so fixtures replace the providers in tests.
/// Every parsed output joins the run (and is checkpointed) as soon as its own call finishes.
public actor TableEngine {
    private struct Stop { var state: TableRunState; var message: String }

    static let saveFailureMessage = "Could not save the run; no further calls"
    static let timeNote = "Time limit of "

    private let client: any TableCalling
    private let now: @Sendable () -> Double
    private let checkpointHook: @Sendable (TableRun) async throws -> Void
    /// Nanoseconds per second for the per-call timer; only tests change it.
    private let timerUnit: UInt64
    /// Worst-case USD of one call (seat, prompt bytes, max output tokens); nil means unknown and reserves nothing.
    private let costEstimate: @Sendable (TableSeat, Int, Int) -> Double?
    /// Sleeps for a short rate-limit wait; tests replace it.
    private let sleeper: @Sendable (Int) async -> Void
    private let wallClock: @Sendable () -> Date
    private let graceSeconds = 5
    static let maxInRunWaitSeconds = 60
    private var r: TableRun!
    /// The run's setup after the owner's drops and swaps; `r.setup` itself stays the frozen original.
    private var active: TableSetup!
    private var reserved = 0.0
    private var reservations: [Int: Double] = [:]
    private var executing = false
    /// The owner pressed Pause: no new call starts; calls already running finish and are kept.
    private var pauseRequested = false
    private var consumedPlans = Set<UUID>()
    private var started = 0.0
    private var nextIndex = 0
    private var tokensUsed = 0
    private var costUsed = 0.0
    private var stop: Stop?
    private var saveFailed = false
    private var saveFailureText = TableEngine.saveFailureMessage
    /// Set once nothing more may be called (cap, usage unknown, cancellation, failed save).
    private var blocked = false
    /// The run's code context block, carried by every call (repairs included); nil without context.
    private var contextText: String?
    /// The plan's per-prompt byte limit (larger only with folder context and large-window seats).
    private var promptLimit = TablePlan.maxPromptBytes

    public init(client: any TableCalling, now: @escaping @Sendable () -> Double = ExecutionClock.seconds,
                checkpoint: @escaping @Sendable (TableRun) async throws -> Void = { _ in },
                timerUnit: UInt64 = 1_000_000_000,
                costEstimate: @escaping @Sendable (TableSeat, Int, Int) -> Double? = { _, _, _ in nil },
                sleeper: @escaping @Sendable (Int) async -> Void = { seconds in
                    try? await Task.sleep(nanoseconds: UInt64(max(0, seconds)) * 1_000_000_000)
                },
                wallClock: @escaping @Sendable () -> Date = { Date() }) {
        self.client = client; self.now = now; checkpointHook = checkpoint; self.timerUnit = timerUnit
        self.costEstimate = costEstimate; self.sleeper = sleeper; self.wallClock = wallClock
    }

    public func progress(runID: UUID) -> TableRun? { r?.runID == runID ? r : nil }

    /// Stops the run before its next call, as a pause with every finished call kept. Resuming continues it.
    /// A request that arrives before the run starts is kept and applies to its first call.
    public func requestPause(runID: UUID) {
        guard r == nil || r?.runID == runID else { return }
        pauseRequested = true
    }

    // MARK: Entry point

    /// A plan runs once: the same plan id a second time, or any plan while another run is active, gets an
    /// error run with a fresh id and no calls.
    public func execute(plan: TablePlan) async -> TableRun {
        func refusal(_ message: String) -> TableRun {
            var run = TableRun(runID: UUID(), sessionID: plan.sessionID, question: plan.question, setup: plan.setup, charter: plan.charter)
            run.state = .failed; run.error = message; return run
        }
        guard !executing else { return refusal("another table run is active") }
        guard consumedPlans.insert(plan.id).inserted else { return refusal("This plan was already used; make a new plan.") }
        var run = plan.resume ?? TableRun(runID: plan.id, sessionID: plan.sessionID, question: plan.question,
                                          setup: plan.setup, charter: plan.charter, codeContext: plan.codeContext)
        if plan.resume == nil { run.contextWindows = TableRun.windows(plan.contextWindows, setup: plan.setup, context: plan.codeContext) }
        // The stored text, never a reread: a resume or fork carries the same bytes the owner approved.
        contextText = run.codeContext?.text; promptLimit = plan.promptLimit
        executing = true; defer { executing = false; pauseRequested = false }
        run.state = .running; run.error = nil; run.setup = plan.setup
        for i in run.calls.indices where run.calls[i].state == .running {
            run.calls[i].state = .failed; run.calls[i].error = "Interrupted before a reply was recorded; usage unknown."
        }
        r = run
        if plan.resume == nil { for text in plan.startNotes.prefix(4) { note(Self.clipBytes(text, 1024)) } }
        stop = nil; blocked = false; saveFailed = false; saveFailureText = Self.saveFailureMessage; started = now()
        reserved = 0; reservations = [:]
        active = Self.effective(run.setup, run.substitutions)
        applyChoice(plan.choice)
        let top = run.calls.map(\.index).max() ?? -1
        let (next, overflow) = top.addingReportingOverflow(1)
        nextIndex = overflow ? Int.max : next
        tokensUsed = run.calls.filter { $0.reused != true }.compactMap(\.tokens).reduce(0, +)
        costUsed = run.calls.filter { $0.reused != true }.compactMap(\.costUSD).reduce(0, +)
        await save()
        let finished = await pipeline()
        if finished { r.state = .complete; r.error = nil; r.pause = nil }
        else if let stop { r.state = stop.state; r.error = Self.clipBytes(stop.message, 3500) }
        else { r.state = .failed; r.error = "Stopped." }
        if r.state != .paused { r.pause = nil }
        await save()
        if saveFailed { r.state = .failed; r.error = saveFailureText }
        return r
    }

    private func pipeline() async -> Bool {
        guard await draftStage() else { return false }
        guard await reviewStage() else { return false }
        guard await gateStage() else { return false }
        guard await challengeStage() else { return false }
        skip(.evidence, "evidence check arrives in M2/M4")
        guard await editStage() else { return false }
        guard await auditStage() else { return false }
        guard await fixStage() else { return false }
        finalChecks()
        if stop == nil, let message = timeMessage(before: "completion") { halt(.usageLimit, message) }
        return stop == nil
    }

    private func save() async {
        guard !saveFailed else { return }
        do { try await checkpointHook(r) } catch {
            saveFailed = true; blocked = true
            // Keep the specific reason (for example "A session holds at most fifty table runs"); the prefix stays the same.
            let reason = Self.clipBytes(error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines), 400)
            saveFailureText = reason.isEmpty ? Self.saveFailureMessage : Self.saveFailureMessage + ": " + reason
            stop = Stop(state: .failed, message: saveFailureText)
        }
    }
    private var setup: TableSetup { active }

    /// The seats actually used: the frozen setup with the owner's swaps applied (a swap keeps the old seat's id so
    /// drafts and reviews stay attached) and dropped drafters removed. Two drafters left means no challenge.
    static func effective(_ base: TableSetup, _ substitutions: [TableSubstitution]) -> TableSetup {
        var s = base, dropped = false
        for sub in substitutions {
            switch sub.kind {
            case .swap:
                guard let replacement = sub.replacement else { continue }
                for i in s.drafters.indices where s.drafters[i].id == sub.seat { s.drafters[i] = replacement }
                for i in s.editorPool.indices where s.editorPool[i].id == sub.seat { s.editorPool[i] = replacement }
                for i in s.auditorPool.indices where s.auditorPool[i].id == sub.seat { s.auditorPool[i] = replacement }
            case .drop:
                switch sub.role {
                case .editor?: s.editorPool.removeAll { $0.id == sub.seat }
                case .auditor?: s.auditorPool.removeAll { $0.id == sub.seat }
                case nil:
                    s.drafters.removeAll { $0.id == sub.seat }
                    // A dropped drafter is out for the whole run: it cannot come back as editor or auditor either.
                    s.editorPool.removeAll { $0.id == sub.seat }
                    s.auditorPool.removeAll { $0.id == sub.seat }
                    if s.gavel == sub.seat { s.gavel = nil }
                    dropped = true
                }
            }
        }
        if dropped {
            s.allowSameFamily = true
            if s.drafters.count <= 2 { s.challengeRounds = 0 }
        }
        return s
    }
    /// "Continue without it" depends on the role the seat failed in. As a drafter (draft, review, challenge): at least
    /// one other drafter remains and another editor exists. As the editor: another editor is still eligible for the
    /// spine (at the fix stage the edit simply stands). As the auditor: always (the next auditor or code checks only).
    static func canDrop(_ id: UUID, stage: TableStage, from setup: TableSetup, spine: TableSeat? = nil) -> Bool {
        switch stage {
        case .edit:
            guard setup.editorPool.contains(where: { $0.id == id }) else { return false }
            var rest = setup; rest.editorPool.removeAll { $0.id == id }
            return TableGate.editor(setup: rest, spine: spine) != nil
        case .fix: return setup.editorPool.contains { $0.id == id }
        case .audit: return setup.auditorPool.contains { $0.id == id }
        default:
            return setup.drafters.contains { $0.id == id } && setup.drafters.count >= 2 && setup.editorPool.contains { $0.id != id }
        }
    }
    private var hasDrops: Bool { r.substitutions.contains { $0.kind == .drop } }

    /// Applies the owner's choice for a paused run. A plain resume counts as waiting. Everything is recorded.
    private func applyChoice(_ choice: TableResumeChoice?) {
        guard let pause = r.pause else { return }
        r.pause = nil
        guard let old = active.allSeats.first(where: { $0.id == pause.seat }) else { return }
        let at = wallClock()
        switch choice ?? .wait {
        case .wait:
            r.waits.append(TableWait(seat: old.id, model: old.model, stage: pause.stage, seconds: 0, reason: "owner", at: at))
            note("Owner chose to wait for \(old.model) after \(pause.code).")
        case .dropSeat:
            guard Self.canDrop(old.id, stage: pause.stage, from: active, spine: r.spine.flatMap { seat($0) }) else {
                fail("The table cannot continue without \(old.model): no other seat can take its place. Nothing was changed.")
                return
            }
            if [.edit, .fix, .audit].contains(pause.stage) {
                // Only the role is given up: its drafts and reviews stay.
                let role: TableSubstitution.Role = pause.stage == .audit ? .auditor : .editor
                r.substitutions.append(TableSubstitution(kind: .drop, seat: old.id, fromProvider: old.provider, fromModel: old.model,
                                                         stage: pause.stage, replacement: nil, at: at, role: role))
                switch pause.stage {
                case .edit: r.editor = nil
                case .fix: skip(.fix, "the editor left after the audit; the edit stands without the fix")
                default: r.auditor = nil
                }
                note("Continued without \(old.model) as \(role.rawValue) after \(pause.code).")
                break
            }
            r.substitutions.append(TableSubstitution(kind: .drop, seat: old.id, fromProvider: old.provider, fromModel: old.model,
                                                     stage: pause.stage, replacement: nil, at: at))
            r.drafts.removeAll { $0.seat == old.id }
            r.reviews.removeAll { $0.reviewer == old.id }
            r.borda = nil; r.spine = nil; r.tieBreak = nil; r.gate = nil; r.gavel = nil; r.challenge = []
            r.skipped.removeAll { $0.stage == .challenge }
            note("Dropped \(old.model) after \(pause.code); the table continues without it.")
        case .swap(let seat):
            let replacement = TableSeat(id: old.id, provider: seat.provider, model: seat.model, digest: seat.digest, bytes: seat.bytes,
                                        family: seat.family, strength: seat.strength, lens: seat.lens ?? old.lens,
                                        perspective: seat.perspective ?? old.perspective, effort: seat.effort ?? old.effort)
            r.substitutions.append(TableSubstitution(kind: .swap, seat: old.id, fromProvider: old.provider, fromModel: old.model,
                                                     stage: pause.stage, replacement: replacement, at: at))
            if active.drafters.contains(where: { $0.id == old.id }) || active.editorPool.contains(where: { $0.id == old.id }) {
                r.partiallySubstituted = true
            }
            note("Swapped \(old.model) for \(seat.model) after \(pause.code) (owner's choice).")
        }
        active = Self.effective(r.setup, r.substitutions)
    }
    /// Longest prefix of `text` that fits in `n` UTF-8 bytes, cut on a scalar boundary.
    static func clipBytes(_ text: String, _ n: Int) -> String {
        guard text.utf8.count > n else { return text }
        var out = String.UnicodeScalarView(), used = 0
        for u in text.unicodeScalars {
            let size = String(u).utf8.count
            if used + size > n { break }
            out.append(u); used += size
        }
        return String(out)
    }

    private func skip(_ stage: TableStage, _ reason: String) {
        if !r.skipped.contains(where: { $0.stage == stage }) { r.skipped.append(StageSkip(stage: stage, reason: reason)) }
    }
    private func note(_ text: String) { if !r.notes.contains(text) && r.notes.count < 40 { r.notes.append(text) } }
    /// Code-check lines are capped at 200: 199 plus one "more" line.
    private func addChecks(_ lines: [String]) {
        for line in lines where !r.codeChecks.contains(line) {
            if r.codeChecks.count < 199 { r.codeChecks.append(line) }
            else if !r.codeChecks.contains("...more checks omitted") { r.codeChecks.append("...more checks omitted") }
        }
    }
    private func fail(_ message: String) { if stop == nil { stop = Stop(state: .failed, message: message) } }
    private func halt(_ state: TableRunState, _ message: String) { blocked = true; if stop == nil { stop = Stop(state: state, message: message) } }
    private func stageOK() -> Bool {
        if Task.isCancelled { halt(.cancelled, "Cancelled. An in-flight call may still consume usage.") }
        return stop == nil
    }
    private func seat(_ id: UUID) -> TableSeat? { setup.allSeats.first { $0.id == id } }
    private func reviewerNumber(_ id: UUID) -> Int { (setup.drafters.firstIndex { $0.id == id } ?? 0) + 1 }

    /// Seconds left until the absolute deadline, recomputed from the clock every time.
    private func remaining() -> Double { started + Double(setup.limits.totalSeconds) - now() }
    private func timeMessage(before what: String) -> String? {
        let left = remaining()
        guard left.isFinite, left > 0 else {
            return "\(Self.timeNote)\(setup.limits.totalSeconds) seconds reached; stopped before \(what)."
        }
        return nil
    }

    // MARK: Calls

    private func markCall(_ index: Int, _ update: (inout TableCall) -> Void) {
        if let i = r.calls.firstIndex(where: { $0.index == index }) { update(&r.calls[i]) }
    }

    private enum Dispatch {
        case reply(TableCallReply, Int)
        /// A short rate limit: the caller waits this many seconds and retries the same call.
        case wait(Int, Int)
        case stopped
    }

    /// One provider call, plus at most one in-run wait if the provider asks for a short pause (rate limit of 60 s or less).
    private func attempt(stage: TableStage, seat: TableSeat, prompt: String, effort: Effort, maxReply: Int,
                         repair: Bool) async -> (reply: TableCallReply, index: Int)? {
        var waited = false
        while true {
            switch await dispatch(stage: stage, seat: seat, prompt: prompt, effort: effort, maxReply: maxReply, repair: repair, canWait: !waited) {
            case .reply(let reply, let index): return (reply, index)
            case .stopped: return nil
            case .wait(let seconds, let callIndex):
                waited = true
                r.waits.append(TableWait(seat: seat.id, model: seat.model, stage: stage, seconds: seconds, reason: "rateLimited", at: wallClock()))
                note("Waited \(seconds) s for \(seat.model) after a rate limit (call \(callIndex)).")
                await save()
                if saveFailed { return nil }
                await sleeper(seconds)
                if !stageOK() { return nil }
            }
        }
    }

    /// Checks every cap *before* calling; records the call; returns `.stopped` after recording why the run must stop.
    private func dispatch(stage: TableStage, seat: TableSeat, prompt: String, effort: Effort, maxReply: Int,
                          repair: Bool, canWait: Bool) async -> Dispatch {
        guard !blocked, stage != .charter else { return .stopped }
        guard stageOK() else { return .stopped }
        // A repair pass is not interrupted: pausing there would re-send the paid first call on resume.
        if pauseRequested, !repair { halt(.paused, Self.ownerPauseMessage); return .stopped }
        let limits = setup.limits
        if r.calls.filter({ $0.reused != true }).count >= limits.maxCalls { halt(.usageLimit, "Call limit of \(limits.maxCalls) reached; stopped before the next call."); return .stopped }
        if tokensUsed >= limits.tokenStop { halt(.usageLimit, "Token stop of \(limits.tokenStop) reached; stopped before the next call."); return .stopped }
        if let cap = limits.maxCostUSD, costUsed >= cap { halt(.usageLimit, "Cost cap reached; stopped before the next call."); return .stopped }
        if let message = timeMessage(before: "the next call") { halt(.usageLimit, message); return .stopped }
        guard prompt.utf8.count <= promptLimit else {
            fail("The \(stage.rawValue) prompt is \(prompt.utf8.count) bytes; the limit is \(promptLimit). No call was made.")
            return .stopped
        }
        guard nextIndex <= 999 else { halt(.usageLimit, "Call index limit reached; stopped before the next call."); return .stopped }
        // Reserve this call's worst case before anything suspends, so parallel calls cannot overshoot the cap together.
        // The same output bound the provider request uses, so the reservation is the real worst case.
        let priced = costEstimate(seat, prompt.utf8.count, TableBudget.maxOutputTokens(stage: stage, effort: effort, replyBytes: maxReply)).flatMap { $0.isFinite ? $0 : nil }
        if seat.provider == .openrouter, priced == nil {
            fail("\(stage.rawValue.capitalized) call to \(seat.model) refused (noPrice): the registry has no price for it, so its cost cannot be bounded. No call was made.")
            return .stopped
        }
        let estimate = max(0, priced ?? 0)
        if let cap = limits.maxCostUSD, costUsed + reserved + estimate > cap {
            halt(.usageLimit, String(format: "Cost cap of $%.2f would be passed by the next call (worst case $%.4f); stopped before it.", cap, estimate))
            return .stopped
        }
        let index = nextIndex; nextIndex += 1
        reserved += estimate; reservations[index] = estimate
        func release() { reserved = max(0, reserved - (reservations.removeValue(forKey: index) ?? 0)) }
        r.calls.append(TableCall(index: index, stage: stage, seat: seat.id, provider: seat.provider, requestedModel: seat.model,
                                 reportedModel: nil, repair: repair, state: .running, inputTokens: nil, outputTokens: nil,
                                 tokens: nil, costUSD: nil, seconds: 0, error: nil, errorCode: nil))
        await save()
        // The save may have failed, the caller may have been cancelled, or the save may have used up the time:
        // in each case the call was never dispatched, so its record is withdrawn.
        func withdraw() { r.calls.removeAll { $0.index == index }; release() }
        if saveFailed { withdraw(); return .stopped }
        if Task.isCancelled { withdraw(); halt(.cancelled, "Cancelled. An in-flight call may still consume usage."); return .stopped }
        let left = remaining()
        guard left.isFinite, left > 0 else {
            withdraw(); halt(.usageLimit, timeMessage(before: "the next call") ?? "Time limit reached."); return .stopped
        }
        let timeout = max(1, min(limits.perCallSeconds, Int(min(left, 1e6).rounded(.up))))
        let timer = UInt64(timeout + graceSeconds) * timerUnit
        let request = TableCallRequest(runID: r.runID, sessionID: r.sessionID, callIndex: index, stage: stage, seat: seat,
                                       prompt: prompt, effort: effort, maxReplyBytes: maxReply, timeoutSeconds: timeout,
                                       estimatedCostUSD: seat.provider == .openrouter ? estimate : nil)
        let client = self.client, t0 = now()
        do {
            let reply: TableCallReply = try await withThrowingTaskGroup(of: TableCallReply.self) { group in
                group.addTask { try await client.call(request) }
                group.addTask {
                    // The client gets a grace period to kill its own process before the engine gives up.
                    try await Task.sleep(nanoseconds: timer)
                    throw TableCallError(code: "timedOut", message: "The call timed out after \(timeout) seconds.")
                }
                defer { group.cancelAll() }
                return try await group.next()!
            }
            release()
            let seconds = min(86_400, max(0, now() - t0))
            func bounded(_ v: Int?) -> Int? { v.flatMap { (0...4_000_000_000).contains($0) ? $0 : nil } }
            let total = bounded(reply.totalTokens)
            let cost = reply.costUSD.flatMap { $0.isFinite && (0...1000).contains($0) ? $0 : nil }
            markCall(index) {
                $0.reportedModel = reply.reportedModel.map { Self.clipBytes($0, 256) }; $0.inputTokens = bounded(reply.inputTokens)
                $0.outputTokens = bounded(reply.outputTokens); $0.tokens = total; $0.costUSD = cost; $0.seconds = seconds; $0.state = .succeeded
            }
            if let total { tokensUsed += total }
            if let cost { costUsed += cost }
            if total == nil { halt(.usageUnknown, "A provider reply reported no token usage; stopped after this call (usage unknown).") }
            else if let message = timeMessage(before: "the next call") { halt(.usageLimit, message) }
            await save()
            return .reply(reply, index)
        } catch {
            release()
            let cancelled = error is CancellationError || Task.isCancelled
            let failure = error as? TableCallError
            let code = failure?.code.prefix(64).description
            let text = Self.clipBytes(error.localizedDescription, 2048)
            // A rejected reply may still have been billed: keep what the provider reported in the call, the totals and the caps.
            let paidCost = failure?.costUSD.flatMap { $0.isFinite && (0...1000).contains($0) ? $0 : nil }
            let paidTokens = failure?.tokens.flatMap { (0...4_000_000_000).contains($0) ? $0 : nil }
            markCall(index) {
                $0.state = .failed; $0.seconds = min(86_400, max(0, self.now() - t0)); $0.error = text; $0.errorCode = code
                if paidCost != nil || paidTokens != nil {
                    $0.costUSD = paidCost; $0.tokens = paidTokens
                    $0.inputTokens = failure?.inputTokens.flatMap { (0...4_000_000_000).contains($0) ? $0 : nil }
                    $0.outputTokens = failure?.outputTokens.flatMap { (0...4_000_000_000).contains($0) ? $0 : nil }
                }
            }
            if let paidTokens { tokensUsed += paidTokens }
            if let paidCost { costUsed += paidCost }
            var outcome = Dispatch.stopped
            if cancelled { halt(.cancelled, "Cancelled. An in-flight call may still consume usage.") }
            else if let failure, failure.code == "usageUnknown", stop == nil {
                // Billed without a reported cost: waiting or retrying would spend more that the caps cannot see.
                halt(.usageUnknown, "\(seat.model) replied without reporting its cost; stopped so the caps stay accurate (usage unknown).")
            }
            else if let failure, stop == nil, let kind = Self.disposition(failure, canWait: canWait && r.waits.count < 40) {
                switch kind {
                case .wait(let seconds): outcome = .wait(seconds, index)
                case .pause:
                    pauseSeat(seat, stage: stage, code: failure.code.prefix(64).description, message: failure.message,
                              retryAfter: failure.retryAfterSeconds, resetsAt: failure.resetsAt)
                }
            }
            else { fail("\(stage.rawValue.capitalized) call to \(seat.model) failed" + (code.map { " (\($0))" } ?? "") + ": " + text) }
            await save()
            return outcome
        }
    }

    public static let ownerPauseMessage = "Paused by you before the next call. Finished work is kept; resume to continue."

    private enum Kind { case wait(Int), pause }
    /// Failures that mean the request itself was wrong, so neither waiting nor another seat could help.
    static let runFailures: Set<String> = ["requestRejected", "notApproved", "configurationRejected", "buildBudget"]
    /// nil means the run fails. Every seat failure pauses with the finished work kept (the owner can wait, continue
    /// without the seat or swap it); short rate limits wait inside the run instead.
    private static func disposition(_ error: TableCallError, canWait: Bool) -> Kind? {
        if error.code == "rateLimited", canWait, let seconds = error.retryAfterSeconds, (0...maxInRunWaitSeconds).contains(seconds) {
            return .wait(seconds)
        }
        return runFailures.contains(error.code) ? nil : .pause
    }

    private func pauseSeat(_ seat: TableSeat, stage: TableStage, code: String, message: String, retryAfter: Int?, resetsAt: Date?) {
        guard stop == nil else { return }
        r.pause = TablePause(seat: seat.id, model: seat.model, stage: stage, code: code,
                             message: Self.clipBytes(message, 1024), retryAfterSeconds: retryAfter,
                             canDropSeat: Self.canDrop(seat.id, stage: stage, from: setup, spine: r.spine.flatMap { self.seat($0) }),
                             at: wallClock(), resetsAt: resetsAt)
        halt(.paused, "Paused: \(seat.model) cannot continue (\(code)). Wait, continue without it, or swap it.")
    }

    /// A call plus at most one repair attempt (its own `TableCall`) if the reply does not parse.
    private func call<T: TablePayload>(_ type: T.Type, stage: TableStage, seat: TableSeat, prompt: String, effort: Effort,
                                       maxReply: Int? = nil,
                                       validate: @Sendable (T) throws -> Void = { _ in }) async -> (value: T, index: Int)? {
        let replyLimit = maxReply ?? T.replyLimit(hasContext: contextText != nil)
        var lastError = ""
        for pass in 0...1 {
            let text = pass == 0 ? prompt : TablePrompts.repair(original: prompt, error: lastError)
            guard let (reply, index) = await attempt(stage: stage, seat: seat, prompt: text, effort: effort, maxReply: replyLimit, repair: pass == 1) else { return nil }
            do {
                let value: T = try TableJSON.parse(reply.text, limit: replyLimit)
                try validate(value)
                return (value, index)
            } catch {
                lastError = Self.clipBytes(error.localizedDescription, 1024)
                let kept = Self.clipBytes(reply.text, 2048)
                markCall(index) { $0.state = .failed; $0.error = "Unusable reply (\(lastError)): " + kept }
            }
        }
        pauseSeat(seat, stage: stage, code: "invalidReply",
                  message: "\(stage.rawValue.capitalized) reply from \(seat.model) was not valid after one repair: \(lastError)",
                  retryAfter: nil, resetsAt: nil)
        await save()
        return nil
    }

    /// Cloud seats run in parallel; Ollama seats run one at a time afterwards (one large model at a time).
    /// A failed call never cancels its siblings, and each body commits its own output before it returns.
    private func runBatch(_ seats: [TableSeat], body: @escaping @Sendable (TableSeat) async -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            for seat in seats where seat.provider != .ollama { group.addTask { await body(seat) } }
            for await _ in group {}
        }
        for seat in Self.localOrder(seats) { await body(seat) }
    }

    /// Ollama seats grouped by model (first appearance order, then seat order), so lenses on one model run back to
    /// back and the model loads once per batch instead of once per seat.
    static func localOrder(_ seats: [TableSeat]) -> [TableSeat] {
        let local = seats.filter { $0.provider == .ollama }
        var first: [String: Int] = [:]
        for (i, seat) in local.enumerated() where first[seat.model] == nil { first[seat.model] = i }
        return local.enumerated().sorted { (first[$0.element.model]!, $0.offset) < (first[$1.element.model]!, $1.offset) }.map(\.element)
    }

    private func draftsBySeat() -> [UUID: SeatDraft] { Dictionary(uniqueKeysWithValues: r.drafts.map { ($0.seat, $0) }) }

    // MARK: Stage 1 and 2: drafts, cross-review

    private func draftStage() async -> Bool {
        guard stageOK() else { return false }
        let todo = setup.drafters.filter { s in !r.drafts.contains { $0.seat == s.id } }
        if !todo.isEmpty {
            let charter = r.charter, setup = self.setup, context = contextText
            await runBatch(todo) { seat in
                guard let (payload, index) = await self.call(DraftPayload.self, stage: .draft, seat: seat,
                                                             prompt: TablePrompts.draft(charter: charter, seat: seat, context: context),
                                                             effort: setup.effort(for: .draft, seat: seat), validate: { payload in
                    if charter.mode == .brainstorm { try payload.requireIdeas() }
                }) else { return }
                await self.commitDraft(seat, payload, callIndex: index)
            }
        }
        return stageOK()
    }

    private func commitDraft(_ seat: TableSeat, _ draft: DraftPayload, callIndex: Int) async {
        guard !r.drafts.contains(where: { $0.seat == seat.id }) else { return }
        var payload = draft
        // R7: unknown topic ids become null.
        for i in payload.claims.indices { payload.claims[i].topic = r.charter.topicID(payload.claims[i].topic) }
        r.drafts.append(SeatDraft(seat: seat.id, payload: payload))
        let order = setup.drafters.map(\.id)
        r.drafts.sort { (order.firstIndex(of: $0.seat) ?? 0) < (order.firstIndex(of: $1.seat) ?? 0) }
        // Design section 4: 300 to 1,800 words of content; outside that is a warning on the call, not a failure.
        var texts = [payload.answer] + payload.claims.map(\.text) + payload.alternatives + payload.risks
        for idea in payload.ideas ?? [] { texts += [idea.title, idea.pitch] }
        let words = texts.reduce(0) { $0 + $1.split(whereSeparator: \.isWhitespace).count }
        if !(300...1800).contains(words) {
            markCall(callIndex) { $0.warning = "Draft has \(words) words; the guide is 300 to 1,800." }
        }
        await save()
    }

    private func reviewStage() async -> Bool {
        guard stageOK() else { return false }
        if setup.drafters.count < 2 { skip(.review, "one draft left after a seat was dropped"); return true }
        let todo = setup.drafters.filter { s in !r.reviews.contains { $0.reviewer == s.id } }
        if !todo.isEmpty {
            let charter = r.charter, setup = self.setup, runID = r.runID, drafts = draftsBySeat(), context = contextText
            await runBatch(todo) { reviewer in
                // Never its own draft; per-reviewer deterministic shuffle (design section 4).
                let others = TableGate.shuffled(setup.drafters.filter { $0.id != reviewer.id }, runID: runID, seed: reviewer.id)
                let labelled = TableGate.labels(others.map(\.id))
                let map = TableGate.labelMap(others.map(\.id))
                let shown = labelled.compactMap { entry in drafts[entry.seat].map { (label: entry.label, draft: $0) } }
                let prompt = TablePrompts.review(charter: charter, seat: reviewer, shown: shown, context: context)
                let labelSet = Set(map.keys)
                guard let (payload, index) = await self.call(ReviewPayload.self, stage: .review, seat: reviewer, prompt: prompt,
                                                             effort: setup.effort(for: .review, seat: reviewer),
                                                             validate: { try $0.validateRanking(labels: labelSet) }) else { return }
                await self.commitReview(SeatReview(reviewer: reviewer.id, labels: map, payload: payload), callIndex: index)
            }
        }
        return stageOK()
    }

    private func commitReview(_ value: SeatReview, callIndex: Int) async {
        guard !r.reviews.contains(where: { $0.reviewer == value.reviewer }) else { return }
        var review = value
        review.payload.ranking = review.payload.ranking.map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
        let n = reviewerNumber(review.reviewer), all = r.drafts
        review.payload.objections = review.payload.objections.filter {
            keep(ref: $0.ref, labels: review.labels, drafts: all, source: "reviewer \(n)")
        }
        review.payload.conflicts = review.payload.conflicts.filter {
            keep(ref: $0.a, labels: review.labels, drafts: all, source: "reviewer \(n)")
                && keep(ref: $0.b, labels: review.labels, drafts: all, source: "reviewer \(n)")
        }
        r.reviews.append(review)
        let order = setup.drafters.map(\.id)
        r.reviews.sort { (order.firstIndex(of: $0.reviewer) ?? 0) < (order.firstIndex(of: $1.reviewer) ?? 0) }
        await save()
    }

    /// R6: refs that do not resolve are dropped and recorded.
    private func keep(ref: String, labels: [String: UUID], drafts: [SeatDraft], source: String) -> Bool {
        if TableGate.resolve(ref, labels: labels, drafts: drafts) != nil { return true }
        addChecks(["unresolved ref \(ref.prefix(12)) from \(source)"])
        return false
    }

    // MARK: Stage 3: gate (code)

    private func gateStage() async -> Bool {
        guard stageOK() else { return false }
        guard r.gate == nil else { return true }
        if setup.drafters.count == 1 {
            // The one remaining draft is the spine; there is nothing to rank or debate.
            r.spine = setup.drafters[0].id; r.borda = nil; r.tieBreak = nil
            r.gate = GateDecision(open: false, reasons: ["one draft left after a seat was dropped"], contested: [])
            await save()
            return true
        }
        var order = setup.drafters.map(\.id)
        let twoNote = "recorded only (two seats; no challenge)"
        if !setup.twoSeat || hasDrops {
            do {
                let result = try (hasDrops ? TableGate.bordaRemaining : TableGate.borda)(setup.drafters, r.drafts, r.reviews)
                r.borda = result.scores; r.spine = result.order[0]; r.tieBreak = result.tieBreak; order = result.order
            } catch { fail(error.localizedDescription); return false }
        }
        var gate = TableGate.gate(seats: setup.drafters, drafts: r.drafts, reviews: r.reviews, order: order)
        if setup.twoSeat { gate.reasons.append(twoNote); note("Gate: " + twoNote) }
        r.gate = gate
        await save()
        return true
    }

    // MARK: Stage 4: challenge

    /// A reviewer's free text rewritten from that reviewer's labels into `target`.
    private func fromReviewer(_ text: String, objector: UUID?, to target: [String: UUID]) -> String {
        guard let objector, let review = r.reviews.first(where: { $0.reviewer == objector }) else { return text }
        return TableGate.relabel(text, from: review.labels, to: target)
    }

    private func challengeStage() async -> Bool {
        guard stageOK() else { return false }
        guard let gate = r.gate else { return true }
        if setup.challengeRounds == 0 {
            skip(.challenge, hasDrops && r.setup.challengeRounds > 0 ? "no challenge after a seat was dropped" : "tier has no challenge")
            return true
        }
        if !gate.open { skip(.challenge, "gate closed: drafts agreed on central claims"); return true }
        let choice = TableGate.gavel(setup: setup, spine: r.spine)
        if let n = choice.note { note(n) }
        guard let gavelID = choice.seat, let gavelSeat = seat(gavelID) else {
            skip(.challenge, "no seat from another family to challenge"); return true
        }
        r.gavel = gavelID
        // Builder choice: claims the gavel holder wrote are not debated; they reach the editor as margin-note candidates.
        var current: [ClaimKey] = []
        for c in gate.contested where c.author != gavelID && !current.contains(c.key) { current.append(c.key) }
        if current.isEmpty { skip(.challenge, "contested claims all belong to the gavel holder; not debated"); return true }
        for round in 1...setup.challengeRounds {
            if round > 1 {
                guard let previous = r.challenge.first(where: { $0.round == round - 1 }) else { break }
                current = previous.items.map(\.key).filter { key in
                    previous.responses.contains { $0.key == key && $0.stance == .rebut }
                }
            }
            if current.isEmpty { break }
            guard await challengeRound(round, gavel: gavelSeat, current: current) else { return false }
        }
        return stageOK()
    }

    private func roundIndex(_ number: Int) -> Int? { r.challenge.firstIndex { $0.round == number } }

    private func challengeRound(_ number: Int, gavel: TableSeat, current: [ClaimKey]) async -> Bool {
        let drafts = r.drafts, charter = r.charter, setup = self.setup, runID = r.runID
        if roundIndex(number) == nil {
            var authors: [UUID] = []
            for key in current where !authors.contains(key.seat) { authors.append(key.seat) }
            let order = TableGate.shuffled(authors, runID: runID, seed: gavel.id, salt: "challenge\(number)")
            r.challenge.append(ChallengeRound(round: number, gavel: gavel.id, labels: TableGate.labelMap(order), items: [],
                                              gavelDone: false, responses: [], done: false))
        }
        guard var i = roundIndex(number) else { return false }
        let labels = r.challenge[i].labels
        func ref(_ key: ClaimKey) -> String {
            "\(labels.first { $0.value == key.seat }?.key ?? "?").\(key.index)"
        }
        if r.challenge[i].done { return true }
        if !r.challenge[i].gavelDone {
            let previous = r.challenge.first { $0.round == number - 1 }
            let claims = current.map { key -> (ref: String, text: String, objection: String, response: String?) in
                let contested = r.gate?.contested.first { $0.key == key }
                let concern = fromReviewer(contested?.objection ?? "", objector: contested?.objector, to: labels)
                var rebuttal: String?
                if let previous, let response = previous.responses.first(where: { $0.key == key }) {
                    rebuttal = TableGate.relabel(response.text, from: previous.labels, to: labels)
                    if !response.sources.isEmpty { rebuttal! += " (sources: " + TablePrompts.sources(response.sources) + ")" }
                }
                return (ref(key), TableGate.text(of: key, drafts: drafts), concern, rebuttal)
            }
            let prompt = TablePrompts.gavel(charter: charter, seat: gavel, round: number, claims: claims, context: contextText)
            guard let (payload, _) = await call(GavelPayload.self, stage: .challenge, seat: gavel, prompt: prompt,
                                                effort: setup.effort(for: .challenge, seat: gavel),
                                                validate: { try $0.require(round: number) }) else { return false }
            let raw = number == 1 ? payload.challenges : payload.rulings.filter { $0.press == true }
            var items: [ChallengeItem] = []
            for entry in raw {
                guard let key = TableGate.resolve(entry.ref, labels: labels, drafts: drafts), current.contains(key) else {
                    addChecks(["unresolved ref \(entry.ref.prefix(12)) from gavel"]); continue
                }
                if !items.contains(where: { $0.key == key }) { items.append(ChallengeItem(key: key, challenge: entry.challenge, evidence: entry.evidence)) }
            }
            i = roundIndex(number)!
            r.challenge[i].items = items; r.challenge[i].gavelDone = true; await save()
        }
        i = roundIndex(number)!
        let items = r.challenge[i].items
        var authors: [UUID] = []
        for item in items where !authors.contains(item.key.seat) { authors.append(item.key.seat) }
        func answered(_ round: ChallengeRound, _ a: UUID) -> Bool { round.answered?.contains(a) == true || round.responses.contains { $0.author == a } }
        let pending = authors.filter { a in !answered(r.challenge[i], a) }.compactMap { seat($0) }
        if !pending.isEmpty {
            let context = contextText
            await runBatch(pending) { author in
                let mine = items.filter { $0.key.seat == author.id }
                let shown = mine.map { item -> (ref: String, text: String, challenge: String, evidence: String?) in
                    let label = labels.first { $0.value == author.id }?.key ?? "?"
                    return ("\(label).\(item.key.index)", TableGate.text(of: item.key, drafts: drafts), item.challenge, item.evidence)
                }
                let allowed = Set(shown.map { $0.ref })
                guard let (payload, _) = await self.call(AuthorResponsePayload.self, stage: .challenge, seat: author,
                                                         prompt: TablePrompts.authorResponse(charter: charter, seat: author, challenged: shown, context: context),
                                                         effort: setup.effort(for: .challenge, seat: author), validate: { payload in
                    guard payload.responses.allSatisfy({ allowed.contains($0.ref.trimmingCharacters(in: .whitespaces).uppercased()) }) else {
                        throw SessionStoreError.invalid("Respond only to the refs \(allowed.sorted().joined(separator: ", ")).")
                    }
                }) else { return }
                await self.commitAuthor(round: number, author: author, payload: payload)
            }
            guard stop == nil, let k = roundIndex(number), authors.allSatisfy({ answered(r.challenge[k], $0) }) else { return false }
        }
        guard let k = roundIndex(number) else { return false }
        r.challenge[k].done = true; await save()
        return stageOK()
    }

    private func commitAuthor(round number: Int, author: TableSeat, payload: AuthorResponsePayload) async {
        guard let i = roundIndex(number) else { return }
        let labels = r.challenge[i].labels, drafts = r.drafts
        for response in payload.responses {
            guard let key = TableGate.resolve(response.ref, labels: labels, drafts: drafts), key.seat == author.id else { continue }
            if !r.challenge[i].responses.contains(where: { $0.key == key }) {
                r.challenge[i].responses.append(ChallengeResponse(key: key, author: author.id, stance: response.stance,
                                                                  text: response.text, sources: response.sources))
            }
        }
        // An author who answered nothing usable is recorded so a resume does not ask twice.
        var answered = r.challenge[i].answered ?? []
        if !answered.contains(author.id) { answered.append(author.id) }
        r.challenge[i].answered = answered
        if !r.challenge[i].responses.contains(where: { $0.author == author.id }) {
            note("Author \(author.model) gave no usable response in challenge round \(number).")
        }
        await save()
    }

    // MARK: Stage 6 to 8: edit, audit, fix

    private func editRef(_ key: ClaimKey) -> String {
        let label = r.editLabels.first { $0.value == key.seat }?.key ?? "?"
        return "\(label).\(key.index)"
    }
    private func translate(_ ref: String, labels: [String: UUID]) -> String? {
        guard let parsed = TableRef.parse(ref), let seat = labels[parsed.label],
              let mine = r.editLabels.first(where: { $0.value == seat })?.key else { return nil }
        return "\(mine).\(parsed.index)"
    }
    private func clip(_ text: String, _ n: Int = 500) -> String { text.utf8.count <= n ? text : Self.clipBytes(text, n) + "..." }

    /// Latest response to each challenged claim over all rounds, with the label space it was written in.
    private func finalResponses() -> [ClaimKey: (response: ChallengeResponse, labels: [String: UUID])] {
        var result: [ClaimKey: (response: ChallengeResponse, labels: [String: UUID])] = [:]
        for round in r.challenge.sorted(by: { $0.round < $1.round }) { for response in round.responses { result[response.key] = (response, round.labels) } }
        return result
    }
    /// Contested claims that nobody debated: they go to the editor as margin-note candidates.
    private func undebatedContested() -> [ContestedClaim] {
        let debated = Set(r.challenge.flatMap { $0.items.map(\.key) })
        var seen = Set<ClaimKey>()
        return (r.gate?.contested ?? []).filter { !debated.contains($0.key) && seen.insert($0.key).inserted }
    }

    private func shownForEditor() -> [(label: String, draft: SeatDraft)] {
        let drafts = draftsBySeat()
        return r.editLabels.sorted { $0.key < $1.key }.compactMap { entry in drafts[entry.value].map { (label: entry.key, draft: $0) } }
    }

    private func editStage() async -> Bool {
        guard stageOK() else { return false }
        guard r.edit == nil else { return true }
        let setup = self.setup, charter = r.charter
        let spineSeat = r.spine.flatMap { seat($0) }
        guard let choice = TableGate.editor(setup: setup, spine: spineSeat) else {
            fail("No eligible editor from a family other than the spine author's."); return false
        }
        let editor = choice.seat
        if let n = choice.note { note(n) }
        r.editor = editor.id
        let ordered = TableGate.shuffled(setup.drafters, runID: r.runID, seed: editor.id, salt: "edit")
        let labelled = TableGate.labels(ordered.map(\.id))
        r.editLabels = TableGate.labelMap(ordered.map(\.id))
        let shown = shownForEditor()
        let fuse = setup.effectiveCombine == .fuse, brainstorm = charter.mode == .brainstorm
        let spineLabel = (fuse ? nil : r.spine).flatMap { id in labelled.first { $0.seat == id }?.label }
        let editorPicks = r.spine == nil && !fuse
        let toEditor: (String, [String: UUID]) -> String = { TableGate.relabel($0, from: $1, to: self.r.editLabels) }

        // Reviewer summaries are not passed on; objections are rewritten into the editor's label space.
        var reviewNotes: [String] = []
        for review in r.reviews {
            for o in review.payload.objections where o.severity >= .medium && o.kind != .preference {
                if let ref = translate(o.ref, labels: review.labels) {
                    reviewNotes.append("Reviewer \(reviewerNumber(review.reviewer)) on \(ref) [\(o.severity.rawValue) \(o.kind.rawValue)]: "
                                       + clip(toEditor(o.text, review.labels), 300))
                }
            }
        }
        let responses = finalResponses()
        var challengeNotes: [String] = []
        for round in r.challenge.sorted(by: { $0.round < $1.round }) {
            for item in round.items {
                var line = "\(editRef(item.key)) challenged: " + clip(toEditor(item.challenge, round.labels), 300)
                if let (response, responseLabels) = responses[item.key] {
                    let text = clip(toEditor(response.text, responseLabels), 300)
                    let evidence = response.sources.isEmpty ? "" : " Sources: " + clip(TablePrompts.sources(response.sources), 400)
                    switch response.stance {
                    case .concede: line += " -> CONCEDED: drop or correct this claim."
                    case .rebut: line += " -> REBUTTED: claim stands; keep the evidence: " + text + evidence
                    case .dissent: line += " -> DISSENT: mandatory margin note: " + text + evidence
                    }
                } else { line += " -> unanswered: add a margin note." }
                challengeNotes.append(line)
            }
        }
        let candidates = undebatedContested().map {
            "\(editRef($0.key)): " + clip($0.text, 300) + " (concern: " + clip(fromReviewer($0.objection, objector: $0.objector, to: r.editLabels), 200) + ")"
        }
        let prompt = TablePrompts.edit(.init(charter: charter, editor: editor, shown: shown, spineLabel: spineLabel,
                                             editorPicksSpine: editorPicks, fuse: fuse, reviewNotes: reviewNotes,
                                             challengeNotes: challengeNotes, marginCandidates: candidates, context: contextText))
        let labels = r.editLabels
        guard let (payload, _) = await call(EditPayload.self, stage: .edit, seat: editor, prompt: prompt,
                                            effort: setup.effort(for: .edit, seat: editor), validate: { payload in
            if editorPicks {
                guard let label = payload.spine.map(TableGate.spineLabel), labels[label] != nil else {
                    throw SessionStoreError.invalid("`spine` must be one of the labels \(labels.keys.sorted().joined(separator: ", ")).")
                }
            }
            if brainstorm {
                guard !(payload.ideas ?? []).isEmpty, payload.pick != nil else {
                    throw SessionStoreError.invalid("A fused brainstorm needs ideas and a pick.")
                }
            }
        }) else { return false }
        if editorPicks, let label = payload.spine.map(TableGate.spineLabel) {
            r.spine = labels[label]; note("The fixed editor picked the spine.")
        }
        r.edit = payload
        await save()
        return stageOK()
    }

    private func auditStage() async -> Bool {
        guard stageOK() else { return false }
        guard r.audit == nil, !r.skipped.contains(where: { $0.stage == .audit }), let edit = r.edit,
              let editorID = r.editor, let editor = seat(editorID) else { return true }
        guard let auditor = TableGate.auditor(setup: setup, editor: editor) else {
            if !setup.auditorPool.isEmpty { note("No auditor from a family other than the editor's; code checks only.") }
            skip(.audit, "code checks only"); return true
        }
        r.auditor = auditor.id
        guard let (payload, _) = await call(AuditPayload.self, stage: .audit, seat: auditor,
                                            prompt: TablePrompts.audit(charter: r.charter, document: edit, context: contextText,
                                                                       replyLimit: AuditPayload.replyLimit(hasContext: contextText != nil)),
                                            effort: setup.effort(for: .audit, seat: auditor)) else { return false }
        r.audit = payload
        await save()
        return stageOK()
    }

    private func provenanceCount(_ edit: EditPayload) -> Int {
        let tags = edit.claims.flatMap(\.support) + edit.grafts.map(\.from) + (edit.ideas ?? []).flatMap(\.from)
        return tags.filter { TableGate.resolve($0, labels: r.editLabels, drafts: r.drafts) != nil }.count
    }

    /// One revision by the editor if the audit found anything of medium or high severity; the audit is not rerun.
    /// The reply is a full document that gets the same resolution and code checks as the first edit.
    private func fixStage() async -> Bool {
        guard stageOK() else { return false }
        guard !r.fixApplied, !r.skipped.contains(where: { $0.stage == .fix }), let findings = r.audit?.actionable, !findings.isEmpty, let edit = r.edit,
              let editorID = r.editor, let editor = seat(editorID) else { return true }
        let fuse = setup.effectiveCombine == .fuse, brainstorm = r.charter.mode == .brainstorm
        let spineLabel = (fuse ? nil : r.spine).flatMap { id in r.editLabels.first { $0.value == id }?.key }
        let prompt = TablePrompts.fix(charter: r.charter, editor: editor, document: edit, findings: findings,
                                      shown: shownForEditor(), spineLabel: spineLabel, context: contextText)
        guard let (payload, _) = await call(EditPayload.self, stage: .fix, seat: editor, prompt: prompt,
                                            effort: setup.effort(for: .fix, seat: editor), validate: { payload in
            if brainstorm, (payload.ideas ?? []).isEmpty || payload.pick == nil { throw SessionStoreError.invalid("A fused brainstorm needs ideas and a pick.") }
        }) else { return false }
        var revised = payload
        revised.spine = edit.spine
        let dropped = provenanceCount(edit) - provenanceCount(revised)
        if dropped > 0 { addChecks(["fix dropped \(dropped) provenance tags"]) }
        r.edit = revised; r.fixApplied = true
        await save()
        return stageOK()
    }

    // MARK: Code checks and claim marks (design section 6)

    /// Claims that must appear in the margin notes: surviving dissent, plus contested claims by the gavel holder.
    private func mandatoryMargins() -> [ClaimKey] {
        var keys = finalResponses().values.filter { $0.response.stance == .dissent }.map(\.response.key)
        if let gavel = r.gavel { keys += (r.gate?.contested ?? []).filter { $0.author == gavel }.map(\.key) }
        var seen = Set<ClaimKey>()
        return keys.filter { seen.insert($0).inserted }
    }

    private func finalChecks() {
        r.codeChecks.removeAll { $0.hasPrefix("check: ") }
        guard let edit = r.edit else { return }
        var checks: [String] = []
        let drafts = r.drafts
        if edit.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { checks.append("check: the answer is empty") }
        let tags = edit.claims.flatMap(\.support) + edit.grafts.map(\.from) + (edit.ideas ?? []).flatMap(\.from)
        for tag in tags where TableGate.resolve(tag, labels: r.editLabels, drafts: drafts) == nil {
            let line = "check: tag \(tag.prefix(12)) does not match a draft claim"
            if !checks.contains(line) { checks.append(line) }
        }
        for key in mandatoryMargins() {
            let ref = editRef(key).uppercased()
            if !edit.marginNotes.contains(where: { $0.claim.uppercased().contains(ref) }) {
                checks.append("check: no margin note for contested claim \(ref)")
            }
        }
        let text = edit.visibleText.lowercased()
        for topic in r.charter.topics {
            let words = topic.text.lowercased().split(whereSeparator: { !$0.isLetter }).filter { $0.count >= 4 }
            if !words.isEmpty, !words.contains(where: { text.contains($0) }) { checks.append("check: charter topic \(topic.id) is not mentioned") }
        }
        let count = text.split(whereSeparator: \.isWhitespace).count
        if count < 150 || count > 4000 { checks.append("check: length \(count) words is outside 150 to 4000") }
        addChecks(checks)
        let verified = Set(r.evidence.filter(\.verified).map(\.key))
        r.marks = Array(edit.claims.map { claim in
            let keys = claim.support.compactMap { TableGate.resolve($0, labels: r.editLabels, drafts: drafts) }
            if !claim.sources.isEmpty, keys.contains(where: { verified.contains($0) }) { return ClaimMark.verifiedSource }
            if !claim.sources.isEmpty { return .notVerified }
            if Set(keys.map(\.seat)).count >= 2 { return .agreedUnverified }
            return .reasoned
        }.prefix(60))
    }
}

// MARK: - Rendering

public enum TableRender {
    /// The finished document: answer first, then sections, risks, alternatives, sources, margin notes,
    /// claim marks and a receipt. Rendered on demand from the run; never stored (R3).
    public static func markdown(_ run: TableRun) -> String {
        var out: [String] = []
        if let edit = run.edit {
            out.append("# " + (edit.title.isEmpty ? "Table result" : edit.title))
            out.append(edit.answer)
            for s in edit.sections { out.append("## " + s.heading + "\n\n" + s.body) }
            if let ideas = edit.ideas, !ideas.isEmpty { out.append("## Ideas\n\n" + ideas.map { "- **\($0.title)**: \($0.pitch)" }.joined(separator: "\n")) }
            if let shortlist = edit.shortlist, !shortlist.isEmpty { out.append("## Shortlist\n\n" + shortlist.map { "- " + $0 }.joined(separator: "\n")) }
            if let pick = edit.pick { out.append("## Pick\n\n**\(pick.title)**. \(pick.reasons)") }
            if !edit.risks.isEmpty { out.append("## Risks\n\n" + edit.risks.map { "- " + $0 }.joined(separator: "\n")) }
            if !edit.alternatives.isEmpty { out.append("## Alternatives\n\n" + edit.alternatives.map { "- " + $0 }.joined(separator: "\n")) }
            var seen = Set<String>(), sources: [String] = []
            for claim in edit.claims { for s in claim.sources where seen.insert(s.url).inserted { sources.append("- " + s.url + (s.quote.map { " \"\($0)\"" } ?? "")) } }
            if !sources.isEmpty { out.append("## Sources\n\n" + sources.joined(separator: "\n")) }
            if !edit.marginNotes.isEmpty {
                out.append("## Margin notes\n\n" + edit.marginNotes.map {
                    "- \($0.claim): \($0.dissent)" + ($0.by.isEmpty ? "" : " (\($0.by))") + ($0.ruling.map { " Ruling: \($0)" } ?? "")
                }.joined(separator: "\n"))
            }
            if !edit.claims.isEmpty {
                let names: [ClaimMark: String] = [.verifiedSource: "verified source", .notVerified: "sources not verified",
                                                  .agreedUnverified: "agreed, unverified", .reasoned: "reasoned"]
                out.append("## Claim marks\n\n" + edit.claims.enumerated().map { i, claim in
                    "- " + claim.text + " (" + (names[run.marks.indices.contains(i) ? run.marks[i] : .reasoned] ?? "reasoned") + ")"
                }.joined(separator: "\n"))
            }
        } else {
            out.append("# No document\n\nThe run ended as \(run.shownState.rawValue)" + (run.error.map { ": " + $0 } ?? "."))
        }
        out.append(receipt(run))
        return out.joined(separator: "\n\n")
    }

    static func receipt(_ run: TableRun) -> String {
        var lines = ["## Receipt", "- State: " + run.shownState.rawValue]
        let own = run.calls.filter { $0.reused != true }, reused = run.calls.count - own.count
        var perProvider: [String: Int] = [:]
        for call in own { perProvider[call.provider.rawValue, default: 0] += 1 }
        lines.append("- Calls: \(own.count)" + (perProvider.isEmpty ? "" : " (" + perProvider.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ") + ")"))
        let tokens = own.compactMap(\.tokens).reduce(0, +)
        lines.append("- Tokens: \(tokens)" + (run.usageUnknown ? " (some usage unknown)" : ""))
        let cost = own.compactMap(\.costUSD).reduce(0, +)
        lines.append("- Cost: " + String(format: "$%.4f", cost))
        lines.append("- Time: " + String(format: "%.1f", own.map(\.seconds).reduce(0, +)) + " s")
        if reused > 0 { lines.append("- Reused calls: \(reused) (from the run this one was forked from; not counted above)") }
        for skip in run.skipped { lines.append("- Skipped \(skip.stage.rawValue): \(skip.reason)") }
        if let pause = run.pause {
            lines.append("- Paused at \(pause.stage.rawValue): \(pause.model) (\(pause.code))" + (pause.retryAfterSeconds.map { ", retry after \($0) s" } ?? ""))
        }
        for wait in run.waits { lines.append("- Wait: \(wait.model) at \(wait.stage.rawValue), \(wait.seconds) s (\(wait.reason))") }
        for sub in run.substitutions {
            switch sub.kind {
            case .drop: lines.append("- Dropped seat: \(sub.fromModel) at \(sub.stage.rawValue)")
            case .swap: lines.append("- Swapped seat: \(sub.fromModel) -> \(sub.replacement?.model ?? "?") at \(sub.stage.rawValue)")
            }
        }
        if run.partiallySubstituted { lines.append("- Partially substituted: a drafter or the editor is not the model the table was set up with") }
        if let tie = run.tieBreak { lines.append("- " + tie) }
        for note in run.notes { lines.append("- Note: " + note) }
        for call in run.calls { if let warning = call.warning { lines.append("- Warning (call \(call.index)): " + warning) } }
        for check in run.codeChecks { lines.append("- Code check: " + check) }
        return lines.joined(separator: "\n")
    }
}
