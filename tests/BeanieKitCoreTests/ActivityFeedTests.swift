import XCTest
import Foundation
import CSQLite
@testable import BeanieKitCore

/// The feed is derived and read-only (build rule 5): rows come from seeded temporary stores, live signals are passed in.
final class ActivityFeedTests: XCTestCase {
    private func workspace() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Activity feed \(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("Inert workspace marker\n".utf8).write(to: file)
        }
        return root
    }
    private func tableRun(_ session: UUID, _ question: String, state: TableRunState, error: String? = nil, pause: TablePause? = nil) throws -> TableRun {
        var run = TableRun(runID: UUID(), sessionID: session, question: question, setup: TableFix.balanced(rounds: 0), charter: TableCharter.make(question: question, mode: .plan))
        run.state = state; run.error = error; run.pause = pause
        return run
    }
    private func save(_ run: TableRun, _ store: RoundtableStore) async throws {
        _ = try await store.saveTableRunPayload(runID: run.runID, sessionID: run.sessionID, payload: JSONEncoder().encode(run), expectedRevision: nil)
    }
    private func row(_ snapshot: ActivityFeed.Snapshot, _ run: TableRun) throws -> ActivityRow {
        try XCTUnwrap(snapshot.rows.first { $0.id == "table:" + run.runID.uuidString })
    }
    private func load(_ store: RoundtableStore, guardian: RoundtableStore? = nil, profile: String? = nil, live: ActivityFeed.LiveSignals = .init(), quota: TableQuotaStore? = nil) async -> ActivityFeed.Snapshot {
        await ActivityFeed.load(store: store, guardianStore: guardian, profileID: profile, live: live, quota: quota)
    }

    // MARK: Table runs

    private func waitingDetailHasDoublePeriod(_ feed: ActivityFeed.Snapshot, _ run: TableRun) -> Bool {
        (try? row(feed, run).detail.contains("..")) ?? true
    }

    func testSavedTableRunsMapToStatesAndUseTheSessionTime() async throws {
        let root = try workspace(), store = RoundtableStore(root: root)
        let session = try await store.save(RoundtableSession())
        let pause = TablePause(seat: TableFix.id(1), model: "claude-opus-5-5", stage: .draft, code: "authenticationRejected", message: "not signed in", retryAfterSeconds: nil, canDropSeat: true, at: Date(timeIntervalSince1970: 1_700_000_000))
        let done = try tableRun(session.id, "Done run", state: .complete), failed = try tableRun(session.id, "Failed run", state: .failed, error: "Seat timed out")
        let paused = try tableRun(session.id, "Paused run", state: .paused, pause: pause), cancelled = try tableRun(session.id, "Stopped run", state: .cancelled)
        let limit = try tableRun(session.id, "Limit run", state: .usageLimit), orphan = try tableRun(session.id, "Orphan run", state: .running)
        // The paused run is saved last: only a session's newest run can be resumed.
        for run in [done, failed, cancelled, limit, orphan, paused] { try await save(run, store) }
        let feed = await load(store)
        XCTAssertTrue(feed.unreadable.isEmpty)
        XCTAssertEqual(try row(feed, done).status, .done)
        XCTAssertEqual(try row(feed, failed).status, .failed); XCTAssertTrue(try row(feed, failed).detail.contains("Seat timed out"))
        // The owner's own cancel is not a failure: neutral, and never counted in "failed today".
        XCTAssertEqual(try row(feed, cancelled).status, .stopped); XCTAssertEqual(try row(feed, cancelled).signal, .off)
        XCTAssertTrue(try row(feed, cancelled).detail.contains("stopped by you"))
        XCTAssertFalse(waitingDetailHasDoublePeriod(feed, paused), "no '..' before the next step")
        XCTAssertEqual(try row(feed, limit).status, .failed)
        // Saved as running, with nobody driving it: it was interrupted, never "running".
        XCTAssertEqual(try row(feed, orphan).status, .failed); XCTAssertTrue(try row(feed, orphan).detail.contains("interrupted"))
        XCTAssertTrue(try row(feed, orphan).detail.contains("may already have been billed"))
        XCTAssertFalse(feed.rows.contains { $0.status == .running })
        // A paused run needs the owner, and it opens the Table screen.
        let waiting = try row(feed, paused)
        XCTAssertEqual(waiting.status, .needsYou); XCTAssertEqual(waiting.signal, .needsYou); XCTAssertEqual(waiting.target, .table)
        XCTAssertEqual(waiting.time, pause.at); XCTAssertEqual(waiting.timeBasis, .recorded)
        XCTAssertTrue(waiting.detail.contains("not signed in"), waiting.detail)
        XCTAssertTrue(waiting.detail.contains("Open Table, fix the cause, then choose Resume run"), "a pause names the next step")
        // TableRun has no timestamps: every other row says it uses the session's last save.
        let finished = try row(feed, done)
        XCTAssertEqual(finished.timeBasis, .sessionUpdated); XCTAssertEqual(finished.timeNote, "session last saved")
        let listed = try await store.list()
        XCTAssertEqual(finished.time, listed.first?.updatedAt)
        XCTAssertEqual(feed.rows.first?.id, waiting.id, "needs you sorts first")
    }

    func testRunningTableNeedsALiveDriverAndUnsavedLiveRunStillShows() async throws {
        let root = try workspace(), store = RoundtableStore(root: root)
        let session = try await store.save(RoundtableSession())
        let saved = try tableRun(session.id, "Saved and live", state: .running)
        try await save(saved, store)
        let unsaved = try tableRun(session.id, "Not saved yet", state: .running)
        let live = ActivityFeed.LiveSignals(tableRun: saved, tableRunning: true)
        var feed = await load(store, live: live)
        XCTAssertEqual(try row(feed, saved).status, .running); XCTAssertEqual(try row(feed, saved).signal, .roundtable)
        feed = await load(store, live: ActivityFeed.LiveSignals(tableRun: unsaved, tableRunning: true))
        XCTAssertEqual(try row(feed, unsaved).status, .running); XCTAssertNil(try row(feed, unsaved).time, "no invented time")
        XCTAssertEqual(try row(feed, saved).status, .needsYou, "the newest saved run that nobody is driving was interrupted and waits for the owner")
        XCTAssertTrue(try row(feed, saved).detail.contains("Resume run"))
    }

    func testStatusLineProvidersComeOnlyFromRunsThisAppDrives() throws {
        XCTAssertEqual(ActivityFeed.liveProviders(.init()), .init(), "nothing live, nothing running")
        var run = try tableRun(UUID(), "Seated", state: .running)
        let seated = Set(run.setup.allSeats.map(\.provider))
        XCTAssertEqual(ActivityFeed.liveProviders(.init(tableRun: run, tableRunning: false)), .init(), "a shown run nobody drives is not running")
        var table = ActivityFeed.liveProviders(.init(tableRun: run, tableRunning: true))
        XCTAssertEqual(table.running, [], "no call in flight, nothing running"); XCTAssertEqual(table.seated, seated); XCTAssertTrue(table.unattributed.isEmpty)
        let seat = try XCTUnwrap(run.setup.drafters.first)
        run.calls = [TableCall(index: 0, stage: .draft, seat: seat.id, provider: seat.provider, requestedModel: seat.model, reportedModel: nil, repair: false,
                               state: .running, inputTokens: nil, outputTokens: nil, tokens: nil, costUSD: nil, seconds: 0, error: nil, errorCode: nil, warning: nil, reused: nil)]
        table = ActivityFeed.liveProviders(.init(tableRun: run, tableRunning: true))
        XCTAssertEqual(table.running, [seat.provider], "only the provider with a call in flight runs")
        XCTAssertFalse(table.seated.contains(seat.provider))
        run.calls[0].state = .succeeded
        XCTAssertEqual(ActivityFeed.liveProviders(.init(tableRun: run, tableRunning: true)).running, [], "a finished call is not running")
        XCTAssertEqual(ActivityFeed.liveProviders(.init(tableRunning: true)).unattributed, ["Table"], "no run yet: provider not known")
        let classic = ActivityFeed.liveProviders(.init(classicRunning: true, classicProviders: [.claude, .codex], classicCalling: [.codex]))
        XCTAssertEqual(classic.running, [.codex]); XCTAssertEqual(classic.seated, [.claude])
        XCTAssertEqual(ActivityFeed.liveProviders(.init(classicRunning: true)).unattributed, ["Roundtable"])
        let work = ActivityFeed.liveProviders(.init(workRunning: true))
        XCTAssertEqual(work.running, [], "Work's flag names no provider"); XCTAssertEqual(work.unattributed, ["Work"])
        XCTAssertEqual(ActivityFeed.liveProviders(.init(guardianRunning: true)), .init(), "Guardian calls no provider")
    }

    // MARK: Needs you, live signals

    func testOnlyTheNewestPausedRunOfASessionNeedsYouAndOwnerPausesSaySo() async throws {
        let root = try workspace(), store = RoundtableStore(root: root)
        var named = RoundtableSession(); named.title = "Puzzle plan"
        let session = try await store.save(named)
        let pause = TablePause(seat: TableFix.id(1), model: "claude-opus-5-5", stage: .draft, code: "authenticationRejected", message: "not signed in", retryAfterSeconds: nil, canDropSeat: true, at: Date(timeIntervalSince1970: 1_700_000_000))
        let older = try tableRun(session.id, "Older paused run", state: .paused, pause: pause)
        let newer = try tableRun(session.id, "Owner paused run", state: .paused, error: TableEngine.ownerPauseMessage)
        for run in [older, newer] { try await save(run, store) }
        let feed = await load(store)
        // The older run cannot be resumed any more (TableController refuses it), so it does not ask for the owner.
        let olderRow = try row(feed, older)
        XCTAssertEqual(olderRow.status, .stopped)
        XCTAssertTrue(olderRow.detail.contains("can be read, not resumed"), olderRow.detail)
        // The owner's own pause names the owner, not a cause to fix, and names the session Table must show.
        let waiting = try row(feed, newer)
        XCTAssertEqual(waiting.status, .needsYou)
        XCTAssertTrue(waiting.detail.contains("you paused it. Open Table and choose Resume run"), waiting.detail)
        XCTAssertFalse(waiting.detail.contains("paused: paused"), waiting.detail)
        XCTAssertFalse(waiting.detail.contains("fix the cause"), waiting.detail)
        XCTAssertTrue(waiting.detail.contains("“Puzzle plan”"), waiting.detail)
        XCTAssertEqual(feed.rows.filter { $0.status == .needsYou }.count, 1)
    }

    func testNeedsYouOnlyForPendingRequestsAndPausedRuns() async throws {
        let root = try workspace(), store = RoundtableStore(root: root)
        let session = try await store.save(RoundtableSession())
        try await save(tableRun(session.id, "Plain", state: .complete), store)
        try await save(tableRun(session.id, "Broken", state: .failed, error: "x"), store)
        var feed = await load(store)
        XCTAssertEqual(feed.rows.filter { $0.status == .needsYou }.count, 0, "finished and failed work never asks for the owner")
        XCTAssertEqual(ActivityFeed.harriLine(feed.rows), "nothing running")
        let request = ActivityFeed.PendingRequest(id: "classic-plan", title: "Approve this Roundtable run", detail: "Review the exact team and limits", target: .roundtable)
        feed = await load(store, live: ActivityFeed.LiveSignals(classicRunning: true, classicTitle: "Plan the door", pendingRequests: [request]))
        let needs = feed.rows.filter { $0.status == .needsYou }
        XCTAssertEqual(needs.map(\.id), ["request:classic-plan"]); XCTAssertEqual(needs.first?.target, .roundtable)
        let classic = try XCTUnwrap(feed.rows.first { $0.kind == .classicRun })
        XCTAssertEqual(classic.status, .running); XCTAssertNil(classic.time)
        XCTAssertEqual(ActivityFeed.harriLine(feed.rows), "1 needs you")
        XCTAssertEqual(feed.rows.map(\.status).prefix(2), [.needsYou, .running])
    }

    // MARK: Work

    func testWorkAttemptsAndMutationsFromAReallySeededProject() async throws {
        let root = try workspace()
        let folder = root.appendingPathComponent("Selected project"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let project = try WorkspaceProject(name: "Feed sample", goal: "Improve selected sample helpers", folder: folder.path)
        let store = RoundtableStore(root: root, projectID: project.id, createProjectStorage: true); _ = try await store.list()
        var task = ProjectWork(profileID: project.profile.id); task.title = "Coordinated change"; task.outcome = "Improve a helper"; task.acceptance = "Review the source. Runtime unchecked."
        task = try await store.saveProjectWork(task)
        _ = try await store.saveWorkCapabilities(WorkCapabilities(projectID: project.id))
        let file = try WorkFile(id: "f1", path: "First.swift", base: "func first() -> Int {1}\n")
        try Data(file.base.utf8).write(to: folder.appendingPathComponent(file.path))
        var attempt = try WorkAttempt(projectID: project.id, task: ProjectSourceWork(task), files: [file], skills: [], behavior: WorkCapabilities(projectID: project.id).behavior, capabilitiesRevision: 1,
                                      model: TeamModel(provider: .codex, model: "gpt-feed-fixture", source: "Fixed source only; no model call"))
        attempt = try await store.saveWorkAttempt(attempt)
        let response: [String: Any] = ["version": 1, "summary": "One change", "files": [["id": "f1", "baseSHA256": file.hash, "edits": [["old": "{1}", "new": "{2}"]]]]]
        attempt.response = String(decoding: try JSONSerialization.data(withJSONObject: response), as: UTF8.self); attempt.tokens = 80; attempt.state = "proposed"
        attempt = try await store.saveWorkAttempt(attempt)
        var feed = await load(store, profile: project.profile.id)
        XCTAssertEqual(feed.rows.first { $0.id == "work-attempt:" + attempt.id.uuidString }?.status, .queued, "a proposal is not done until reviewed")
        XCTAssertTrue(feed.rows.first { $0.id == "work-attempt:" + attempt.id.uuidString }?.detail.contains("waiting for your review") == true)
        XCTAssertEqual(feed.rows.first { $0.id == "task:" + task.id.uuidString }?.status, .queued, "a saved task is not finished")
        XCTAssertTrue(feed.rows.first { $0.id == "task:" + task.id.uuidString }?.detail.contains("saved, not reviewed") == true)
        XCTAssertFalse(feed.rows.contains { $0.detail.contains("waiting its turn") })
        attempt.state = "staging"; attempt = try await store.saveWorkAttempt(attempt)
        feed = await load(store, profile: project.profile.id)
        XCTAssertEqual(feed.rows.first { $0.id == "work-attempt:" + attempt.id.uuidString }?.status, .failed, "staging with no live worker was interrupted")
        feed = await load(store, profile: project.profile.id, live: ActivityFeed.LiveSignals(workRunning: true))
        XCTAssertEqual(feed.rows.first { $0.id == "work-attempt:" + attempt.id.uuidString }?.status, .running)
        attempt.manifestHash = try WorkBundleFiles.stage(root: root, attempt: attempt); attempt.state = "staged"; attempt = try await store.saveWorkAttempt(attempt)
        var check = try WorkCheck(attempt: attempt, plugin: .swiftLibrary, sources: Dictionary(uniqueKeysWithValues: WorkBuildContract.sources.map { ($0, String(repeating: "a", count: 64)) }))
        var caps = try await store.workCapabilities(); caps.plugins = [.swiftLibrary]; _ = try await store.saveWorkCapabilities(caps)
        check = try await store.saveWorkCheck(check); check.state = "failed"; check.message = "Fixed failure evidence; compiler was not invoked"; check = try await store.saveWorkCheck(check)
        let service = WorkMutationService(root: root, project: project)
        let review = try await service.prepareApply(attempt.id, access: WorkProjectAccess(project: project, url: folder))
        let applied = try await service.perform(review)
        XCTAssertEqual(applied.state, "applied", applied.message)
        feed = await load(store, profile: project.profile.id)
        XCTAssertEqual(feed.rows.first { $0.id == "work-mutation:" + applied.id.uuidString }?.status, .done)
        XCTAssertEqual(feed.rows.first { $0.id == "work-mutation:" + applied.id.uuidString }?.title, "Coordinated change")
        XCTAssertEqual(feed.rows.first { $0.id == "work-check:" + check.id.uuidString }?.status, .failed)
        XCTAssertEqual(feed.rows.first { $0.id == "work-attempt:" + attempt.id.uuidString }?.status, .queued, "a staged candidate is not done")
        XCTAssertTrue(feed.log.contains { $0.text.contains("failed") && $0.text.contains("Coordinated change") }, "a saved check failure is worth knowing")
        XCTAssertTrue(feed.rows.allSatisfy { $0.target == .work })
    }

    // MARK: Guardian

    func testGuardianCopyAndRestoreRowsAreReadOnlyLinks() throws {
        func copy(_ state: String, issue: String = "") throws -> GuardianCopyJob {
            let json = #"{"recordVersion":1,"id":"\#(UUID().uuidString)","revision":2,"planRevision":1,"createdAt":1000,"updatedAt":2000,"spec":"{}","specHash":"h","state":"\#(state)","evidence":[],"issue":"\#(issue)"}"#
            return try JSONDecoder().decode(GuardianCopyJob.self, from: Data(json.utf8))
        }
        func restore(_ state: String) throws -> GuardianRestoreJob {
            let json = #"{"recordVersion":1,"id":"\#(UUID().uuidString)","revision":2,"copyRevision":1,"createdAt":1000,"updatedAt":2000,"spec":"{}","specHash":"h","state":"\#(state)","evidence":[],"issue":""}"#
            return try JSONDecoder().decode(GuardianRestoreJob.self, from: Data(json.utf8))
        }
        let idle = ActivityFeed.LiveSignals()
        XCTAssertEqual(ActivityFeed.copyRow(try copy("verified"), live: idle).status, .done)
        let failed = ActivityFeed.copyRow(try copy("failed", issue: "Disk full"), live: idle)
        XCTAssertEqual(failed.status, .failed); XCTAssertTrue(failed.detail.contains("Disk full"))
        XCTAssertEqual(ActivityFeed.copyRow(try copy("running"), live: idle).status, .failed, "running with no live copy was interrupted")
        XCTAssertEqual(ActivityFeed.copyRow(try copy("running"), live: ActivityFeed.LiveSignals(guardianRunning: true)).status, .running)
        let verified = ActivityFeed.restoreRow(try restore("verified"), live: idle)
        XCTAssertEqual(verified.status, .done); XCTAssertEqual(verified.target, .guardian)
        XCTAssertEqual(ActivityFeed.restoreRow(try restore("interrupted"), live: idle).status, .failed)
        XCTAssertNotEqual(ActivityFeed.restoreRow(try restore("restored"), live: idle).status, .needsYou, "a restore is never offered or approved from the feed")
    }

    // MARK: Read-only

    func testLoadingTheFeedNeverChangesSavedData() async throws {
        let root = try workspace(), store = RoundtableStore(root: root)
        let session = try await store.save(RoundtableSession())
        try await save(tableRun(session.id, "One", state: .complete), store)
        try await save(tableRun(session.id, "Two", state: .failed, error: "x"), store)
        func fingerprint() -> [String] {
            var db: OpaquePointer?; XCTAssertEqual(sqlite3_open(root.appendingPathComponent("local-data/roundtable/sessions.sqlite").path, &db), SQLITE_OK); defer { sqlite3_close(db) }
            var out: [String] = []
            var names: OpaquePointer?; sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name", -1, &names, nil)
            var tables: [String] = []
            while sqlite3_step(names) == SQLITE_ROW { tables.append(String(cString: sqlite3_column_text(names, 0))) }
            sqlite3_finalize(names)
            for table in tables {
                var count: OpaquePointer?; sqlite3_prepare_v2(db, "SELECT count(*), coalesce(sum(length(payload)), 0) FROM \"\(table)\"", -1, &count, nil)
                if sqlite3_step(count) == SQLITE_ROW { out.append("\(table):\(sqlite3_column_int(count, 0)):\(sqlite3_column_int64(count, 1))") } else { out.append(table) }
                sqlite3_finalize(count)
            }
            var version: OpaquePointer?; sqlite3_prepare_v2(db, "SELECT user_version FROM pragma_user_version", -1, &version, nil)
            if sqlite3_step(version) == SQLITE_ROW { out.append("v\(sqlite3_column_int(version, 0))") }
            sqlite3_finalize(version)
            return out
        }
        let before = fingerprint()
        _ = await load(store, guardian: RoundtableStore(root: root), profile: nil)
        _ = await load(store)
        XCTAssertEqual(fingerprint(), before, "no new table, no changed row, same schema version")
    }

    func testOneUnreadableSourceIsNamedAndTheRestStillShow() async throws {
        let root = try workspace(), store = RoundtableStore(root: root)
        let session = try await store.save(RoundtableSession())
        try await save(tableRun(session.id, "Still shown", state: .complete), store)
        // A corrupt table-run payload is skipped; the readable run stays.
        _ = try await store.saveTableRunPayload(runID: UUID(), sessionID: session.id, payload: Data("not json".utf8), expectedRevision: nil)
        let feed = await load(store)
        XCTAssertEqual(feed.rows.filter { $0.kind == .tableRun }.count, 1)
    }

    // MARK: Counters, chart, log

    func testCountersAndHourChartUseSavedTimestampsOnly() throws {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 15, minute: 30))!
        func at(_ hour: Int, day: Int = 24) -> Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: 5))! }
        func row(_ id: String, _ kind: ActivityRow.Kind, _ status: ActivityRow.Status, _ time: Date?, basis: ActivityRow.TimeBasis = .recorded) -> ActivityRow {
            ActivityRow(id: id, kind: kind, status: status, title: id, detail: "", time: time, timeBasis: basis, target: .work)
        }
        let rows = [row("a", .workApply, .done, at(10)), row("b", .workCheck, .done, at(10)), row("c", .tableRun, .done, at(14), basis: .sessionUpdated),
                    row("d", .guardianCopy, .failed, at(11)), row("e", .workApply, .done, at(9, day: 23)), row("f", .request, .needsYou, nil),
                    row("g", .classicRun, .running, nil), row("h", .projectTask, .queued, at(8))]
        let summary = ActivityFeed.summary(rows, now: now, calendar: calendar)
        XCTAssertEqual(summary.needsYou, 1); XCTAssertEqual(summary.running, 1); XCTAssertEqual(summary.queued, 1)
        XCTAssertEqual(summary.doneToday, 3, "yesterday's record is not done today; a table run at its session's last save today is"); XCTAssertEqual(summary.failedToday, 1)
        XCTAssertEqual(summary.sessionSavedToday, 1, "the table run is counted and named as timed by its session's last save")
        XCTAssertEqual(summary.doneWords, "1 Roundtable, 2 Work")
        let chart = ActivityFeed.hourBuckets(rows, now: now, calendar: calendar)
        XCTAssertEqual(chart.buckets.count, 24)
        XCTAssertEqual(chart.buckets[10].done, 2); XCTAssertEqual(chart.buckets[11].failed, 1); XCTAssertEqual(chart.buckets[14].done, 1)
        XCTAssertEqual(chart.buckets.map(\.total).reduce(0, +), 4, "rows with no saved time, queued rows and other days are left out")
        XCTAssertTrue(chart.hasSessionTimes, "the chart says when blocks sit at a session's last save")
        XCTAssertFalse(ActivityFeed.hourBuckets(rows.filter { $0.timeBasis == .recorded }, now: now, calendar: calendar).hasSessionTimes)
    }

    func testWorthKnowingHoldsOnlySavedFailuresAndLimits() async throws {
        let root = try workspace(), store = RoundtableStore(root: root)
        let session = try await store.save(RoundtableSession())
        let at = Date(timeIntervalSince1970: 1_700_000_000)
        var run = try tableRun(session.id, "Question that hit trouble", state: .failed, error: "Kimi timed out after 60 s")
        run.pause = TablePause(seat: TableFix.id(1), model: "claude-opus-5-5", stage: .draft, code: "rateLimited", message: "slow down", retryAfterSeconds: 30, canDropSeat: true, at: at)
        run.waits = [TableWait(seat: TableFix.id(1), model: "claude-opus-5-5", stage: .draft, seconds: 30, reason: "rateLimited", at: at.addingTimeInterval(60))]
        try await save(run, store)
        try await save(tableRun(session.id, "Fine", state: .complete), store)
        let quota = TableQuotaStore.ephemeral()
        quota.record(.codex, resetsAt: Date().addingTimeInterval(3600), at: Date())
        let feed = await load(store, quota: quota)
        let text = feed.log.map(\.text)
        XCTAssertTrue(text.contains { $0.contains("timed out") }, "\(text)")
        XCTAssertTrue(text.contains { $0.contains("made the table wait 30 s") })
        XCTAssertTrue(text.contains { $0.contains("usage limit is reached") }, "a remembered limit shows with the time it was seen")
        XCTAssertFalse(text.contains { $0.contains("Fine") }, "a finished run is not worth knowing")
        XCTAssertEqual(feed.log.first { $0.id.hasPrefix("fail:") }?.basis, .sessionUpdated)
        XCTAssertEqual(feed.log.first { $0.id.hasPrefix("wait:") }?.basis, .recorded)
        XCTAssertEqual(feed.log, feed.log.sorted { $0.time > $1.time }, "newest first")
        let none = await load(store, quota: TableQuotaStore.ephemeral())
        XCTAssertFalse(none.log.contains { $0.id.hasPrefix("quota:") }, "no stored limit, no row")
    }

    func testEmptyProjectGivesAnEmptyFeed() async throws {
        let root = try workspace()
        let feed = await load(RoundtableStore(root: root))
        XCTAssertEqual(feed.rows, []); XCTAssertEqual(feed.log, []); XCTAssertTrue(feed.unreadable.isEmpty)
        XCTAssertEqual(ActivityFeed.harriLine(feed.rows), "nothing running")
    }
}
