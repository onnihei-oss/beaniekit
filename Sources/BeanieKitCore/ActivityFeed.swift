import Foundation

/// A read-only derivation of what is happening in a project, for the Workbench Dashboard, the Harri tab and the rail card
/// (build rule 5). It reads saved records through the store's existing read APIs and takes live signals from the caller.
/// It has no table of its own, never writes, never starts work and never grants or restores anything. A "needs you" row
/// exists only for a request pending in this session or for a paused table run, and it only names the screen to open.
public struct ActivityRow: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case classicRun, tableRun, request, workProposal, workCheck, workApply, projectTask, guardianCopy, guardianRestore }
    public enum Status: String, CaseIterable, Sendable { case needsYou, running, queued, done, failed, stopped }
    /// The existing screen a row opens. Opening never approves, restores or applies anything.
    public enum Target: String, Sendable { case roundtable, table, work, guardian }
    /// Where `time` comes from. `TableRun` has no timestamps of its own, so a table row uses its session's last save.
    public enum TimeBasis: String, Sendable { case recorded, sessionUpdated }

    public let id: String
    public let kind: Kind
    public let status: Status
    public let title: String
    public let detail: String
    public let time: Date?
    public let timeBasis: TimeBasis
    public let target: Target

    public init(id: String, kind: Kind, status: Status, title: String, detail: String, time: Date?, timeBasis: TimeBasis = .recorded, target: Target) {
        self.id = id; self.kind = kind; self.status = status; self.title = title; self.detail = detail
        self.time = time; self.timeBasis = timeBasis; self.target = target
    }

    /// The LED for this row. A running table is a Roundtable (coral diamond); every other running thing is teal.
    public var signal: WorkbenchSignal {
        switch status {
        case .needsYou: return .needsYou
        case .running: return kind == .tableRun || kind == .classicRun ? .roundtable : .running
        case .queued: return .queued
        case .done: return .done
        case .failed: return .failed
        case .stopped: return .off
        }
    }
    /// Said next to the time when it is not the record's own time.
    public var timeNote: String? { timeBasis == .sessionUpdated ? "session last saved" : nil }
}

public struct ActivityLogEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let time: Date
    public let basis: ActivityRow.TimeBasis
    public let signal: WorkbenchSignal
    public let text: String
}

public enum ActivityFeed {
    /// A request the caller knows is waiting for the owner in this session (an approval sheet that is open).
    public struct PendingRequest: Equatable, Sendable {
        public let id: String
        public let title: String
        public let detail: String
        public let target: ActivityRow.Target
        public init(id: String, title: String, detail: String, target: ActivityRow.Target) {
            self.id = id; self.title = title; self.detail = detail; self.target = target
        }
    }

    /// What only the running app knows. Everything defaults to "nothing live".
    public struct LiveSignals: Equatable, Sendable {
        public var classicRunning = false
        public var classicTitle: String?
        /// The table controller's current run, if any; it is shown even before its first save lands.
        public var tableRun: TableRun?
        public var tableRunning = false
        public var workRunning = false
        public var guardianRunning = false
        public var pendingRequests: [PendingRequest] = []
        /// The providers of the Classic live run this app is driving, from its reviewed plan's team (Claude and Codex
        /// when the plan has no team). Empty when no Classic run is live or its plan is not known.
        public var classicProviders: Set<TableProvider> = []
        /// The providers of the Classic run's turns in flight right now (turn state "running" in its live progress).
        public var classicCalling: Set<TableProvider> = []
        public init(classicRunning: Bool = false, classicTitle: String? = nil, tableRun: TableRun? = nil, tableRunning: Bool = false,
                    workRunning: Bool = false, guardianRunning: Bool = false, pendingRequests: [PendingRequest] = [],
                    classicProviders: Set<TableProvider> = [], classicCalling: Set<TableProvider> = []) {
            self.classicRunning = classicRunning; self.classicTitle = classicTitle; self.tableRun = tableRun
            self.tableRunning = tableRunning; self.workRunning = workRunning; self.guardianRunning = guardianRunning
            self.pendingRequests = pendingRequests; self.classicProviders = classicProviders; self.classicCalling = classicCalling
        }
    }

    /// Which providers a run this app is driving right now uses, for the status line. Live signals only: nothing is
    /// probed and no saved record is read. A live run whose provider the app cannot tell is named in `unattributed`.
    public struct LiveProviders: Equatable, Sendable {
        /// Providers with a call in flight right now in a run this app drives.
        public var running: Set<TableProvider> = []
        /// Providers seated in a live run this app drives, with no call in flight right now.
        public var seated: Set<TableProvider> = []
        /// Live work with no provider known to the shell ("Work", or "Table" / "Roundtable" before the run's plan is known).
        public var unattributed: [String] = []
        public init(running: Set<TableProvider> = [], seated: Set<TableProvider> = [], unattributed: [String] = []) {
            self.running = running; self.seated = seated; self.unattributed = unattributed
        }
    }

    public static func liveProviders(_ live: LiveSignals) -> LiveProviders {
        var result = LiveProviders()
        if live.tableRunning {
            if let run = live.tableRun {
                result.running.formUnion(run.calls.filter { $0.state == .running }.map(\.provider))
                result.seated.formUnion(run.setup.allSeats.map(\.provider))
                result.seated.formUnion(run.calls.map(\.provider))
                result.seated.formUnion(run.substitutions.compactMap { $0.replacement?.provider })
            } else { result.unattributed.append("Table") }
        }
        if live.classicRunning {
            if live.classicProviders.isEmpty { result.unattributed.append("Roundtable") }
            else { result.seated.formUnion(live.classicProviders); result.running.formUnion(live.classicCalling) }
        }
        result.seated.subtract(result.running)
        // Work's live flag does not say which model a step is calling (or whether it calls one at all).
        if live.workRunning { result.unattributed.append("Work") }
        return result
    }

    public struct Snapshot: Equatable, Sendable {
        public var rows: [ActivityRow] = []
        public var log: [ActivityLogEntry] = []
        /// One plain sentence per saved source that could not be read; the other sources still show.
        public var unreadable: [String] = []
        public init(rows: [ActivityRow] = [], log: [ActivityLogEntry] = [], unreadable: [String] = []) { self.rows = rows; self.log = log; self.unreadable = unreadable }
    }

    // MARK: Limits

    /// Table runs are read for this many most recently saved sessions (each session holds at most fifty runs).
    public static let sessionLimit = 30
    static let titleLimit = 90

    // MARK: Loading

    /// Reads saved records and merges the live signals. `store` is the project's store; `guardianStore` is the
    /// workspace store the Guardian screens use. Each source is read on its own: one that fails is named in
    /// `unreadable` and the rest still show.
    public static func load(store: RoundtableStore, guardianStore: RoundtableStore?, profileID: String?,
                            live: LiveSignals, quota: TableQuotaStore? = nil, now: Date = Date()) async -> Snapshot {
        var rows: [ActivityRow] = [], log: [ActivityLogEntry] = [], unreadable: [String] = []
        var unreadableRuns = 0
        var seenRuns = Set<UUID>()

        do {
            let sessions = try await store.list().prefix(sessionLimit)
            for session in sessions {
                let read = try await store.tableRunPayloadsSkippingUnreadable(sessionID: session.id)
                let payloads = read.rows
                unreadableRuns += read.unreadable
                for (index, payload) in payloads.enumerated() {
                    guard let run = try? JSONDecoder().decode(TableRun.self, from: payload.payload) else { continue }
                    seenRuns.insert(run.runID)
                    // Only a session's newest run can be resumed (`TableController.viewingOlderRun`).
                    rows.append(tableRow(run, sessionUpdatedAt: session.updatedAt, live: live,
                                         newestInSession: index == payloads.count - 1, sessionTitle: session.title))
                    log += tableLog(run, sessionUpdatedAt: session.updatedAt)
                }
            }
        } catch { unreadable.append("Saved Roundtable runs could not be read. They were kept.") }
        if let text = TableRoundtableService.unreadableText(unreadableRuns) { unreadable.append(text) }
        // A table run that is live but not saved yet still shows.
        if let run = live.tableRun, !seenRuns.contains(run.runID) {
            rows.append(tableRow(run, sessionUpdatedAt: nil, live: live))
        }

        do {
            let attempts = try await store.workAttempts(), checks = try await store.workChecks(), mutations = try await store.workMutations()
            let titles = Dictionary(attempts.map { ($0.task.id, $0.task.title) }, uniquingKeysWith: { first, _ in first })
            for value in attempts { rows.append(attemptRow(value, live: live)); log += workLog(id: value.id, title: value.task.title, state: value.state, message: value.message, at: value.updatedAt) }
            for value in checks {
                let title = titles[value.taskID] ?? "Work task"
                rows.append(checkRow(value, taskTitle: title, live: live)); log += workLog(id: value.id, title: title, state: value.state, message: value.message, at: value.updatedAt)
            }
            let attemptTitles = Dictionary(attempts.map { ($0.id, $0.task.title) }, uniquingKeysWith: { first, _ in first })
            for value in mutations {
                let title = titles[value.plan.taskID] ?? attemptTitles[value.plan.attemptID] ?? "Work task"
                rows.append(mutationRow(value, taskTitle: title, live: live)); log += workLog(id: value.id, title: title, state: value.state, message: value.message, at: value.updatedAt)
            }
        } catch { unreadable.append("Saved Work records could not be read. They were kept.") }

        if let profileID {
            do { for work in try await store.projectWorks(profileID) { rows.append(taskRow(work)) } }
            catch { unreadable.append("Saved project tasks could not be read. They were kept.") }
        }

        if let guardianStore {
            do {
                for job in try await guardianStore.guardianCopies() { rows.append(copyRow(job, live: live)); log += guardianLog(id: job.id, kind: "copy", state: job.state.rawValue, issue: job.issue, at: job.updatedAt) }
                for job in try await guardianStore.guardianRestores() { rows.append(restoreRow(job, live: live)); log += guardianLog(id: job.id, kind: "restore", state: job.state.rawValue, issue: job.issue, at: job.updatedAt) }
            } catch { unreadable.append("Saved Guardian copies could not be read. They were kept.") }
        }

        if let quota { log += quotaLog(quota, now: now) }
        return assemble(Snapshot(rows: rows, log: log, unreadable: unreadable), live: live)
    }

    /// Adds the live rows (a Classic run, pending requests) and sorts: needs you first, then running, then by time.
    public static func assemble(_ snapshot: Snapshot, live: LiveSignals) -> Snapshot {
        var rows = snapshot.rows
        if live.classicRunning {
            rows.append(ActivityRow(id: "live:classic", kind: .classicRun, status: .running, title: clip(live.classicTitle ?? "Roundtable run"),
                                    detail: "Roundtable · running now", time: nil, target: .roundtable))
        }
        for request in live.pendingRequests {
            rows.append(ActivityRow(id: "request:" + request.id, kind: .request, status: .needsYou, title: clip(request.title), detail: request.detail, time: nil, target: request.target))
        }
        let rank: [ActivityRow.Status: Int] = [.needsYou: 0, .running: 1, .failed: 2, .stopped: 3, .queued: 4, .done: 5]
        rows.sort { a, b in
            if a.status != b.status, rank[a.status]! != rank[b.status]! { return rank[a.status]! < rank[b.status]! }
            switch (a.time, b.time) {
            case let (x?, y?): return x == y ? a.id < b.id : x > y
            case (_?, nil): return false
            case (nil, _?): return true
            default: return a.id < b.id
            }
        }
        var log = snapshot.log
        log.sort { $0.time == $1.time ? $0.id < $1.id : $0.time > $1.time }
        return Snapshot(rows: rows, log: log, unreadable: snapshot.unreadable)
    }

    // MARK: Row mapping (pure)

    static func clip(_ text: String, _ limit: Int = titleLimit) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return flat.count <= limit ? flat : String(flat.prefix(limit - 1)) + "…"
    }

    /// `newestInSession` is false for an older run of its session, which can be read but no longer resumed.
    /// `sessionTitle` names the saved session a paused run belongs to, because Table opens on the session in front.
    public static func tableRow(_ run: TableRun, sessionUpdatedAt: Date?, live: LiveSignals,
                                newestInSession: Bool = true, sessionTitle: String? = nil) -> ActivityRow {
        let driven = live.tableRunning && live.tableRun?.runID == run.runID
        let calls = run.calls.filter { $0.reused != true }.count
        let base = "Table · \(run.setup.drafters.count) drafters · \(calls) \(calls == 1 ? "call" : "calls")"
        let status: ActivityRow.Status, detail: String
        switch run.state {
        case .running where driven: status = .running; detail = base + " · running now"
        case .running where newestInSession:
            // The newest run of a session that was cut off waits for the owner, so the rail lights at launch.
            status = .needsYou
            let session = sessionTitle.map { " (saved session “\(clip($0, 60))”)" } ?? ""
            detail = base + " · interrupted when the app closed; its last call may already have been billed. Open Table and choose Resume run" + session + "."
        case .running, .interrupted: status = .failed; detail = base + " · interrupted when the app closed; its last call may already have been billed; the saved part was kept"
        case .paused where !newestInSession:
            status = .stopped; detail = base + " · paused, then a newer run started in the same session; it can be read, not resumed"
        case .paused:
            status = .needsYou
            let session = sessionTitle.map { " (saved session “\(clip($0, 60))”)" } ?? ""
            if run.pause == nil, run.error == TableEngine.ownerPauseMessage {
                detail = base + " · you paused it. Open Table and choose Resume run" + session + "."
            } else {
                let reason = run.pause.map { TableFailureText.forPause($0).sentence } ?? "stopped before the next call"
                let sentence = reason.hasSuffix(".") ? String(reason.dropLast()) : reason
                detail = base + " · paused: " + sentence + ". Open Table, fix the cause, then choose Resume run" + session + "."
            }
        case .complete: status = .done; detail = base + " · finished"
        case .failed: status = .failed; detail = base + " · failed" + (run.error.map { ": " + clip($0, 100) } ?? "")
        case .cancelled: status = .stopped; detail = base + " · stopped by you"
        case .usageLimit: status = .failed; detail = base + " · stopped at a usage limit"
        case .usageUnknown: status = .failed; detail = base + " · stopped, usage unknown"
        }
        // A pause stamps its own time; every other state falls back to the owning session's last save.
        if run.state == .paused, let at = run.pause?.at {
            return ActivityRow(id: "table:" + run.runID.uuidString, kind: .tableRun, status: status, title: clip(run.question), detail: detail, time: at, timeBasis: .recorded, target: .table)
        }
        return ActivityRow(id: "table:" + run.runID.uuidString, kind: .tableRun, status: status, title: clip(run.question), detail: detail,
                           time: sessionUpdatedAt, timeBasis: .sessionUpdated, target: .table)
    }

    public static func attemptRow(_ value: WorkAttempt, live: LiveSignals) -> ActivityRow {
        let model = TableNames.display(value.model.model)
        let status: ActivityRow.Status, words: String
        switch value.state {
        case "generating": (status, words) = live.workRunning ? (.running, "asking \(model) for a proposal") : (.failed, "interrupted before a proposal was saved")
        case "staging": (status, words) = live.workRunning ? (.running, "saving the candidate") : (.failed, "interrupted while saving the candidate")
        case "proposed": (status, words) = (.queued, "proposed, waiting for your review; no candidate saved yet")
        case "staged": (status, words) = (.queued, "staged, waiting for your review; not applied")
        case "cancelled": (status, words) = (.stopped, "stopped by you")
        default: (status, words) = (.failed, value.state == "failed" ? "failed" + (value.message.isEmpty ? "" : ": " + clip(value.message, 100)) : "interrupted")
        }
        return ActivityRow(id: "work-attempt:" + value.id.uuidString, kind: .workProposal, status: status, title: clip(value.task.title.isEmpty ? "Work task" : value.task.title),
                           detail: "Work · \(words) · \(value.files.count) \(value.files.count == 1 ? "file" : "files")", time: value.updatedAt, target: .work)
    }

    public static func checkRow(_ value: WorkCheck, taskTitle: String, live: LiveSignals) -> ActivityRow {
        let status: ActivityRow.Status, words: String
        switch value.state {
        case "checking": (status, words) = live.workRunning ? (.running, "check running") : (.failed, "check interrupted")
        case "built": (status, words) = (.done, "check built")
        case "reviewed": (status, words) = (.done, "check built and reviewed")
        case "cancelled": (status, words) = (.stopped, "check stopped by you")
        case "failed": (status, words) = (.failed, "check failed" + (value.message.isEmpty ? "" : ": " + clip(value.message, 100)))
        default: (status, words) = (.failed, "check interrupted")
        }
        return ActivityRow(id: "work-check:" + value.id.uuidString, kind: .workCheck, status: status, title: clip(taskTitle), detail: "Work · " + words, time: value.updatedAt, target: .work)
    }

    public static func mutationRow(_ value: WorkMutation, taskTitle: String, live: LiveSignals) -> ActivityRow {
        let direction = value.plan.direction == "rollback" ? "rollback" : "apply"
        let status: ActivityRow.Status, words: String
        switch value.state {
        case "applied": (status, words) = (.done, "changes applied")
        case "rolledBack": (status, words) = (.done, "changes rolled back")
        case "preparing", "mutating": (status, words) = live.workRunning ? (.running, direction + " running") : (.failed, direction + " interrupted; backups were kept")
        case "cancelled": (status, words) = (.stopped, direction + " stopped by you")
        case "failed": (status, words) = (.failed, direction + " failed" + (value.message.isEmpty ? "" : ": " + clip(value.message, 100)))
        default: (status, words) = (.failed, direction + " interrupted; backups were kept")
        }
        return ActivityRow(id: "work-mutation:" + value.id.uuidString, kind: .workApply, status: status, title: clip(taskTitle), detail: "Work · " + words, time: value.updatedAt, target: .work)
    }

    /// A saved task. Only a task with a current owner review counts as done; every other task is saved, not reviewed.
    public static func taskRow(_ work: ProjectWork) -> ActivityRow {
        let reviewed = work.currentAssessment
        return ActivityRow(id: "task:" + work.id.uuidString, kind: .projectTask, status: reviewed == nil ? .queued : .done,
                           title: clip(work.title.isEmpty ? "Untitled task" : work.title), detail: "Work · " + (reviewed == nil ? "saved, not reviewed · " : "reviewed · ") + work.summary, time: work.updatedAt, target: .work)
    }

    public static func copyRow(_ job: GuardianCopyJob, live: LiveSignals) -> ActivityRow {
        let status: ActivityRow.Status, words: String
        switch job.state {
        case .running: (status, words) = live.guardianRunning ? (.running, "copying now") : (.failed, "copy interrupted; the original was not touched")
        case .copied: (status, words) = (.done, "copied, verification pending")
        case .verified: (status, words) = (.done, "copy verified")
        case .failed: (status, words) = (.failed, "copy failed" + (job.issue.isEmpty ? "" : ": " + clip(job.issue, 100)))
        case .interrupted: (status, words) = (.failed, "copy interrupted; the original was not touched")
        }
        return ActivityRow(id: "guardian-copy:" + job.id.uuidString, kind: .guardianCopy, status: status, title: "Guardian copy " + job.shortID,
                           detail: "Guardian · " + words, time: job.updatedAt, target: .guardian)
    }

    public static func restoreRow(_ job: GuardianRestoreJob, live: LiveSignals) -> ActivityRow {
        let status: ActivityRow.Status, words: String
        switch job.state {
        case .running: (status, words) = live.guardianRunning ? (.running, "restoring now") : (.failed, "restore interrupted; the saved copy was not touched")
        case .restored: (status, words) = (.done, "restored, verification pending")
        case .verified: (status, words) = (.done, "restore verified")
        case .failed: (status, words) = (.failed, "restore failed" + (job.issue.isEmpty ? "" : ": " + clip(job.issue, 100)))
        case .interrupted: (status, words) = (.failed, "restore interrupted; the saved copy was not touched")
        }
        return ActivityRow(id: "guardian-restore:" + job.id.uuidString, kind: .guardianRestore, status: status, title: "Guardian restore " + job.shortID,
                           detail: "Guardian · " + words, time: job.updatedAt, target: .guardian)
    }

    // MARK: Log (worth knowing): saved failures and limits only

    static func tableLog(_ run: TableRun, sessionUpdatedAt: Date) -> [ActivityLogEntry] {
        var out: [ActivityLogEntry] = []
        let short = run.runID.uuidString.prefix(8)
        let name = clip(run.question, 50)
        if let pause = run.pause {
            let text = TableFailureText.forPause(pause)
            out.append(ActivityLogEntry(id: "pause:\(short)", time: pause.at, basis: .recorded, signal: .needsYou, text: "Table \u{201C}\(name)\u{201D} paused. \(text.sentence)"))
        }
        // A wait of 0 s changed nothing, so it is not worth knowing.
        for (index, wait) in run.waits.enumerated() where wait.seconds > 0 {
            out.append(ActivityLogEntry(id: "wait:\(short):\(index)", time: wait.at, basis: .recorded, signal: .off,
                                        text: "\(TableNames.display(wait.model)) made the table wait \(wait.seconds) s (\(wait.reason == "rateLimited" ? "rate limit" : "you chose to wait"))."))
        }
        for (index, change) in run.substitutions.enumerated() {
            let verb = change.kind == .drop ? "dropped" : "swapped out"
            out.append(ActivityLogEntry(id: "sub:\(short):\(index)", time: change.at, basis: .recorded, signal: .off,
                                        text: "\(TableNames.display(change.fromModel)) was \(verb) at \(change.stage.rawValue) on \u{201C}\(name)\u{201D}."))
        }
        switch run.state {
        case .failed: out.append(ActivityLogEntry(id: "fail:\(short)", time: sessionUpdatedAt, basis: .sessionUpdated, signal: .failed, text: "Table \u{201C}\(name)\u{201D} failed" + (run.error.map { ": " + clip($0, 140) } ?? ".")))
        case .usageLimit: out.append(ActivityLogEntry(id: "limit:\(short)", time: sessionUpdatedAt, basis: .sessionUpdated, signal: .failed, text: "Table \u{201C}\(name)\u{201D} stopped at a usage limit."))
        default: break
        }
        return out
    }

    static func workLog(id: UUID, title: String, state: String, message: String, at: Date) -> [ActivityLogEntry] {
        guard state == "failed" else { return [] }
        return [ActivityLogEntry(id: "work:\(id.uuidString.prefix(8))", time: at, basis: .recorded, signal: .failed,
                                 text: "Work \u{201C}\(clip(title, 50))\u{201D} failed" + (message.isEmpty ? "." : ": " + clip(message, 140)))]
    }

    static func guardianLog(id: UUID, kind: String, state: String, issue: String, at: Date) -> [ActivityLogEntry] {
        guard state == "failed" else { return [] }
        return [ActivityLogEntry(id: "guardian:\(id.uuidString.prefix(8))", time: at, basis: .recorded, signal: .failed,
                                 text: "Guardian \(kind) failed" + (issue.isEmpty ? "." : ": " + clip(issue, 140)) + " Nothing was deleted.")]
    }

    /// The limits still in force, with the time the limit was seen.
    public static func quotaLog(_ quota: TableQuotaStore, now: Date) -> [ActivityLogEntry] {
        [TableProvider.claude, .codex].compactMap { provider in
            guard let entry = quota.limit(provider, now: now), let reason = quota.reason(provider, now: now) else { return nil }
            return ActivityLogEntry(id: "quota:" + provider.rawValue, time: entry.at, basis: .recorded, signal: .off, text: reason)
        }
    }

    // MARK: Counters and chart

    public struct Summary: Equatable, Sendable {
        public var needsYou = 0, running = 0, queued = 0, doneToday = 0, failedToday = 0
        /// Of the runs counted today, the Table runs whose only time is their session's last save today.
        /// The owner chose to count them (2026-11-30); the Dashboard says their time is the session's last save.
        public var sessionSavedToday = 0
        /// Done today by area, for the line under the counter: "2 Table, 1 Work".
        public var doneByArea: [String: Int] = [:]
        public init() {}
        public var doneWords: String {
            ["Roundtable", "Work", "Guardian"].compactMap { key in doneByArea[key].map { "\($0) \(key)" } }.joined(separator: ", ")
        }
    }

    public static func area(_ kind: ActivityRow.Kind) -> String {
        switch kind {
        case .classicRun, .tableRun: return "Roundtable"
        case .request: return "Request"
        case .workProposal, .workCheck, .workApply, .projectTask: return "Work"
        case .guardianCopy, .guardianRestore: return "Guardian"
        }
    }

    public static func summary(_ rows: [ActivityRow], now: Date, calendar: Calendar = .current) -> Summary {
        var out = Summary()
        for row in rows {
            switch row.status {
            case .needsYou: out.needsYou += 1
            case .running: out.running += 1
            case .queued: out.queued += 1
            case .stopped: continue
            case .done, .failed:
                guard let time = row.time, calendar.isDate(time, inSameDayAs: now) else { continue }
                if row.timeBasis == .sessionUpdated { out.sessionSavedToday += 1 }
                if row.status == .done { out.doneToday += 1; out.doneByArea[area(row.kind), default: 0] += 1 } else { out.failedToday += 1 }
            }
        }
        return out
    }

    public struct HourBucket: Equatable, Identifiable, Sendable {
        public let hour: Int
        public var done = 0, failed = 0, running = 0, needsYou = 0
        public var id: Int { hour }
        public var total: Int { done + failed + running + needsYou }
    }

    /// Rows with a saved time on today's date, one block each, grouped by hour. Rows without a saved time are left out.
    /// `hasSessionTimes` says some blocks come from a session's last save, so the chart can say so.
    public static func hourBuckets(_ rows: [ActivityRow], now: Date, calendar: Calendar = .current) -> (buckets: [HourBucket], hasSessionTimes: Bool) {
        var buckets = (0..<24).map { HourBucket(hour: $0) }
        var session = false
        for row in rows {
            guard let time = row.time, calendar.isDate(time, inSameDayAs: now) else { continue }
            let hour = calendar.component(.hour, from: time)
            switch row.status {
            case .done: buckets[hour].done += 1
            case .failed: buckets[hour].failed += 1
            case .running: buckets[hour].running += 1
            case .needsYou: buckets[hour].needsYou += 1
            case .queued, .stopped: continue
            }
            if row.timeBasis == .sessionUpdated { session = true }
        }
        return (buckets, session)
    }

    /// One line for the rail card, from the same rows: "1 needs you", "2 running", "nothing running".
    public static func harriLine(_ rows: [ActivityRow]) -> String {
        let needs = rows.filter { $0.status == .needsYou }.count
        let running = rows.filter { $0.status == .running }.count
        if needs > 0 { return needs == 1 ? "1 needs you" : "\(needs) need you" }
        if running > 0 { return running == 1 ? "1 running" : "\(running) running" }
        return "nothing running"
    }
}
