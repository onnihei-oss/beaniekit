import Foundation
import Combine

/// Kept alive by the app for each workspace, so sidebar navigation retains unsaved work.
@MainActor
public final class RoundtableLibrary: ObservableObject {
    @Published public private(set) var draft: RoundtableSession
    @Published public private(set) var history: [SessionSummary] = []
    @Published public private(set) var busy = false
    @Published public private(set) var error = ""
    @Published public private(set) var followUpOrigin: RoundtableFollowUp?
    @Published public private(set) var followUpWarning = ""
    @Published public private(set) var sourceContextOrigin: ProjectSourceContext?
    @Published public private(set) var sourceContextWarning = ""
    private var baseline: RoundtableSession?
    @Published public private(set) var pendingLivePlan: LivePlan?
    @Published public private(set) var liveRunning = false { didSet { updateKeepAwake() } }
    @Published public private(set) var liveProgress: LiveRunResult?
    /// True while a table run is in flight; the session cannot be swapped out from under it.
    @Published public private(set) var tableRunning = false { didSet { updateKeepAwake() } }
    public func setTableRunning(_ value: Bool) { tableRunning = value }
    /// While a run is going the Mac doesn't go to sleep on its own (owner decision, 2026-12-01). The display may
    /// still turn off. Closing the lid or choosing Sleep still sleeps.
    private var awakeActivity: NSObjectProtocol?
    public var keepsMacAwake: Bool { awakeActivity != nil }
    private func updateKeepAwake() {
        let running = tableRunning || liveRunning
        if running, awakeActivity == nil {
            awakeActivity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "A BeanieKit Roundtable run is going")
        } else if !running, let activity = awakeActivity {
            ProcessInfo.processInfo.endActivity(activity); awakeActivity = nil
        }
    }
    private var liveTask: Task<Void, Never>?
    private let liveService: any LiveExecuting
    private let store: RoundtableStore
    private let workspaceRoot:URL
    private var decisionWorkReservation:UUID?
    private var approvalGeneration = 0
    public var hasUnsavedChanges: Bool { baseline.map { draft != $0 } ?? (draft != initialDraft) }
    /// A later draft edit does not make an already persisted result unsaved.
    public func isLiveRunSaved(_ result: LiveRunResult) -> Bool { baseline?.liveRuns?.contains(result) == true }
    public private(set) var contextActive=true
    public func suspendProjectContext() {contextActive=false}
    public func resumeProjectContext() {contextActive=true}
    public func retireProjectContext() {contextActive=false;dismissLiveApproval()}
    private let project: WorkspaceProject?
    private let initialDraft: RoundtableSession
    /// The table interface's state lives as long as this library, so navigating away never loses a run in progress.
    public lazy var table = TableController()
    /// Work that must finish (or be cancelled and awaited) before the session, project or workspace changes or the app
    /// quits: a Classic live run or a table run.
    public var liveWorkPending: Bool { liveTask != nil || tableRunning }
    public var isSaved: Bool { draft.revision > 0 }
    public var preview: TeamPreview? {
        draft.previewJSON.flatMap { try? JSONDecoder().decode(TeamPreview.self, from: Data($0.utf8)) }
    }
    public init(root: URL, liveService: (any LiveExecuting)? = nil, project: WorkspaceProject? = nil) {
        self.liveService = liveService ?? RoundtableExecutionService(root: root)
        self.project=project
        workspaceRoot=root
        store = RoundtableStore(root: root, projectID: project?.id)
        var draft = RoundtableSession()
        if let project {draft.title=project.name+" · Planning";draft.prompt=project.planningQuestion}
        self.draft = draft
        initialDraft = draft
    }
    public func ownsProject(root:URL,id:UUID)->Bool {workspaceRoot.standardizedFileURL==root.standardizedFileURL && project?.id==id}
    public func decisionSourceForWork(_ decisionID:UUID,replacing snapshot:RoundtableSession,root:URL,projectID:UUID) async throws -> ProjectDecisionReference {
        guard contextActive,ownsProject(root:root,id:projectID),!busy,!liveWorkPending,!liveRunning,isSaved,!hasUnsavedChanges,draft==snapshot else {throw SessionStoreError.invalid("Save the selected project's Roundtable changes and finish current work before preparing a task.")}
        busy=true;defer {busy=false}
        let saved=try await store.load(snapshot.id);try Task.checkCancellation()
        guard contextActive,draft==snapshot,saved==snapshot else {throw SessionStoreError.invalid("The saved session changed. Reopen the decision before creating a task; current drafts were kept.")}
        return try ProjectDecisionReference(session:saved,decisionID:decisionID)
    }
    public func reserveDecisionWorkSave(_ snapshot:RoundtableSession,root:URL,projectID:UUID) throws -> UUID {
        guard contextActive,ownsProject(root:root,id:projectID),!busy,!liveRunning,!liveWorkPending,isSaved,!hasUnsavedChanges,draft==snapshot else {throw SessionStoreError.invalid("The Roundtable changed or is busy. Save it and prepare the decision task again; nothing was created.")}
        let token=UUID();decisionWorkReservation=token;busy=true;dismissLiveApproval();return token
    }
    public func releaseDecisionWorkSave(_ token:UUID) {if decisionWorkReservation==token {decisionWorkReservation=nil;busy=false}}
    public func editTitle(_ value: String) { guard contextActive, !busy, !liveRunning, !tableRunning else { return }; draft.title = value; pendingLivePlan = nil }
    public func editNotes(_ value: String) { guard contextActive, !busy, !liveRunning, !tableRunning else { return }; draft.notes = value; pendingLivePlan = nil }
    public func editInputs(prompt: String, mode: String, objective: String) {
        guard contextActive, !busy, !liveRunning, !tableRunning else { return }; draft.updateInputs(prompt: prompt, mode: mode, objective: objective); pendingLivePlan = nil
    }
    public func recordPreview(_ json: String, for submitted: RoundtableSession) {
        guard contextActive, !busy, !liveRunning, draft.id == submitted.id, draft.prompt == submitted.prompt,
              draft.mode == submitted.mode, draft.objective == submitted.objective else { return }
        do { try draft.recordPreview(json) } catch { self.error = error.localizedDescription }
    }
    public func newSession() {
        guard contextActive, !busy, !liveRunning, !tableRunning else { return }
        draft = RoundtableSession(); if let project {draft.title=project.name+" · Planning";draft.prompt=project.planningQuestion}; baseline = draft; error = ""; pendingLivePlan = nil; liveProgress = nil
        followUpOrigin = nil; followUpWarning = ""; sourceContextOrigin = nil; sourceContextWarning = ""
    }
    public func refresh() async {
        guard contextActive, !busy, !liveRunning else { return }; busy = true; defer { busy = false }
        do { history = try await store.list(); error = "" }
        catch { self.error = error.localizedDescription }
    }
    public func open(_ id: UUID) async {
        guard contextActive, !busy, !liveRunning, !tableRunning else { return }; busy = true; defer { busy = false }
        do {
            let loaded = try await store.load(id)
            var origin: RoundtableFollowUp?
            var warning = ""
            do { origin = try await store.followUp(for: id) }
            catch { warning = "Session opened; its follow-up origin could not be read. The saved question and session data were kept." }
            var sourceOrigin: ProjectSourceContext?
            var sourceWarning = ""
            do { sourceOrigin = try await store.sourceContext(for: id) }
            catch { sourceWarning = "Session opened; selected-source origin could not be read. The saved question was kept." }
            sourceContextOrigin = sourceOrigin; sourceContextWarning = sourceWarning
            draft = loaded; baseline = loaded; error = ""; pendingLivePlan = nil; liveProgress = nil
            followUpOrigin = origin; followUpWarning = warning
        } catch { self.error = error.localizedDescription }
    }
    public func save(asNew: Bool = false) async {
        guard contextActive, !busy, !liveRunning, !tableRunning else { return }; busy = true; defer { busy = false }
        do {
            var submitted = draft
            if asNew { submitted.id = UUID(); submitted.revision = 0; submitted.createdAt = Date() }
            let saved = try await store.save(submitted)
            draft = saved; baseline = saved; error = ""
            if asNew { followUpOrigin = nil; followUpWarning = ""; sourceContextOrigin = nil; sourceContextWarning = "" }
            // Saving succeeds independently of a corrupt unrelated history record.
            do { history = try await store.list() }
            catch { self.error = "Saved this session. History refresh failed: \(error.localizedDescription)" }
        } catch { self.error = error.localizedDescription }
    }
    /// Save a separate reviewed project starter before switching the current draft.
    /// No history, private notes, readiness or approval is carried into the new session.
    @discardableResult public func createProjectSession(_ starter:ProjectStarter,replacing reviewed:RoundtableSession)async->Bool {
        guard contextActive, !busy,!liveWorkPending,draft==reviewed else {
            error="The current Roundtable changed. Review the project starter again.";return false
        }
        pendingLivePlan=nil
        busy=true;defer {busy=false}
        do {
            var session=RoundtableSession()
            session.title=starter.sessionTitle
            session.updateInputs(prompt:starter.question,mode:reviewed.mode,objective:"plan")
            session.teamConfiguration=reviewed.teamConfiguration
            let saved=try await store.save(session,matchingProjectMemory:starter.context?.memory)
            draft=saved;baseline=saved;liveProgress=nil;error=""
            followUpOrigin=nil;followUpWarning=""; sourceContextOrigin=nil;sourceContextWarning=""
            do {history=try await store.list()}
            catch {self.error="Project session saved. History refresh failed: \(error.localizedDescription)"}
            return true
        } catch {self.error=error.localizedDescription;return false}
    }
    /// Local source review creates a pristine child and immutable origin atomically.
    /// Selected file capabilities are discarded by the caller; approvals never persist.
    @discardableResult public func createSourceSession(_ review: ProjectSourceReview, replacing current: RoundtableSession) async -> Bool {
        guard contextActive, !Task.isCancelled, !busy, !liveWorkPending, draft == current,
              review.origin.mode == current.mode, review.origin.team == current.teamConfiguration else {
            error = "The current Roundtable changed. Review selected sources again; existing edits were kept."; return false
        }
        dismissLiveApproval(); busy = true; defer { busy = false }
        do {
            let child = try review.origin.makeSession()
            let saved = try await store.save(child, matchingSourceReview: review)
            draft = saved; baseline = saved; liveProgress = nil; followUpOrigin = nil; followUpWarning = ""
            sourceContextOrigin = review.origin; sourceContextWarning = ""; error = ""
            do { history = try await store.list() } catch { self.error = "Source review saved. History refresh failed: \(error.localizedDescription)" }
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
    /// Read the chosen decision from storage while keeping current unsaved edits intact.
    public func followUpSource(decisionID: UUID, replacing reviewed: RoundtableSession) async -> RoundtableSession? {
        guard contextActive, !Task.isCancelled, !busy, !liveWorkPending, isSaved, draft == reviewed else {
            error = "Save the decision, then reopen its follow-up review when the current session is ready."; return nil
        }
        dismissLiveApproval(); busy = true; defer { busy = false }
        do {
            let saved = try await store.load(reviewed.id)
            _ = try ProjectDecisionReference(session: saved, decisionID: decisionID)
            try Task.checkCancellation()
            guard draft == reviewed else { throw SessionStoreError.invalid("The current draft changed. Reopen the follow-up review.") }
            error = ""
            return saved
        } catch { if !Task.isCancelled { self.error = error.localizedDescription }; return nil }
    }
    /// The local creation review is consumed by the caller before dispatch. The frozen
    /// child UUID plus atomic insert prevent duplicate creation; no run approval carries.
    @discardableResult public func createFollowUp(_ followUp: RoundtableFollowUp, replacing reviewed: RoundtableSession) async -> Bool {
        guard contextActive, !Task.isCancelled, !busy, !liveWorkPending, draft == reviewed else {
            error = "The current draft changed. Review the follow-up again; existing edits were kept."; return false
        }
        dismissLiveApproval(); busy = true; defer { busy = false }
        do {
            let child = try followUp.makeSession()
            let saved = try await store.save(child, matchingFollowUp: followUp)
            draft = saved; baseline = saved; liveProgress = nil; sourceContextOrigin = nil; sourceContextWarning = ""; followUpOrigin = followUp; followUpWarning = ""; error = ""
            do { history = try await store.list() }
            catch { self.error = "Follow-up saved. History refresh failed: \(error.localizedDescription)" }
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
    @discardableResult public func openFollowUpSource(_ origin: RoundtableFollowUp, replacing reviewed: RoundtableSession) async -> Bool {
        guard contextActive, !Task.isCancelled, !busy, !liveWorkPending, draft == reviewed, followUpOrigin == origin else {
            error = "The current follow-up changed. Review source navigation again; current edits were kept."; return false
        }
        dismissLiveApproval()
        await open(origin.source.sessionID)
        return draft.id == origin.source.sessionID && error.isEmpty
    }
    /// Explicitly save this reviewed brief and the entire frozen draft together.
    /// Saving context never grants permission to send it to a model.
    public func saveLocalBrief(_ brief: String, for reviewed: RoundtableSession) async -> RoundtableSession? {
        guard contextActive, !busy, !liveRunning, draft == reviewed else {
            error = "The session changed. Reopen the local brief before saving."
            return nil
        }
        pendingLivePlan = nil
        busy = true; defer { busy = false }
        do {
            var submitted = reviewed
            submitted.payloadVersion = submitted.requiredPayloadVersion
            submitted.localPlanningBrief = brief.isEmpty ? nil : brief
            let saved = try await store.save(submitted)
            draft = saved; baseline = saved; error = ""
            do { history = try await store.list() }
            catch { self.error = "Brief and session saved. History refresh failed: \(error.localizedDescription)" }
            return saved
        } catch { self.error = error.localizedDescription; return nil }
    }
    /// Explicitly save an immutable completed reply and the reviewed whole draft atomically.
    public func saveLocalReply(_ reply: SavedLocalReply, for reviewed: RoundtableSession) async -> RoundtableSession? {
        guard contextActive, !busy, !liveRunning, draft == reviewed, reply.sourceSessionID == reviewed.id else {
            error = "The session changed or this reply belongs to another session. Existing records were kept."
            return nil
        }
        pendingLivePlan = nil
        busy = true; defer { busy = false }
        do {
            try reply.validate()
            guard !(reviewed.localReplies ?? []).contains(where: { $0.id == reply.id }) else {
                throw SessionStoreError.invalid("This local reply is already saved. It was not added twice.")
            }
            var submitted = reviewed
            submitted.payloadVersion = submitted.requiredPayloadVersion
            submitted.localReplies = (submitted.localReplies ?? []) + [reply]
            let saved = try await store.save(submitted)
            draft = saved; baseline = saved; error = ""
            do { history = try await store.list() }
            catch { self.error = "Reply and session saved. History refresh failed: \(error.localizedDescription)" }
            return saved
        } catch { self.error = error.localizedDescription; return nil }
    }
    /// Read saved local history without saving/replacing unsaved draft edits or granting approval.
    public func localReplySnapshot() async -> RoundtableSession? {
        guard contextActive, !busy, !liveRunning else { return nil }
        pendingLivePlan = nil
        guard isSaved else { var empty = draft; empty.localReplies = nil; return empty }
        busy = true; defer { busy = false }
        do { return try await store.load(draft.id) }
        catch { self.error = "Could not open saved local replies: \(error.localizedDescription)"; return nil }
    }
    /// Read persisted replies without saving edits or presenting unsaved run results as saved.
    public func comparisonSnapshot() async -> RoundtableSession? {
        guard contextActive, !busy, !liveRunning else { return nil }
        pendingLivePlan = nil
        guard isSaved else {
            var empty = draft; empty.liveRuns = nil
            return empty
        }
        busy = true; defer { busy = false }
        do { return try await store.load(draft.id) }
        catch { self.error = "Could not open saved proposals: \(error.localizedDescription)"; return nil }
    }
    /// Save the exact reviewed draft and decision together. A failed save confirms nothing.
    @discardableResult public func confirmDecision(_ decision: RoundtableDecision, for reviewed: RoundtableSession) async -> Bool {
        guard contextActive, !busy, !liveRunning, draft == reviewed else {
            error = "The session changed. Review the decision again before confirming."
            return false
        }
        pendingLivePlan = nil
        busy = true; defer { busy = false }
        do {
            guard decision.sourceRunID != nil || decision.question == reviewed.prompt else {
                throw SessionStoreError.invalid("The decision belongs to a different question. Review it again.")
            }
            var submitted = reviewed
            submitted.payloadVersion = submitted.requiredPayloadVersion
            submitted.decisions = (submitted.decisions ?? []) + [decision]
            let saved = try await store.save(submitted)
            draft = saved; baseline = saved; error = ""
            do { history = try await store.list() }
            catch { self.error = "Decision saved. History refresh failed: \(error.localizedDescription)" }
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
}

@MainActor
extension RoundtableLibrary {
    /// The workspace folder this library was opened for (the engine checkout).
    public var workspaceRootURL: URL { workspaceRoot }

    /// A table service over this workspace's store. Pass `TableNoCallClient()` to read runs and save setups only.
    public func makeTableService(registry: ModelRegistry?, client: any TableCalling,
                                 costEstimate: @escaping @Sendable (TableSeat, Int, Int) -> Double? = { _, _, _ in nil }) -> TableRoundtableService {
        TableRoundtableService(store: store, registry: registry, client: client, costEstimate: costEstimate)
    }

    /// Records a finished table run on this session and confirms a decision on it, saved together at payload v8.
    /// Mirrors `confirmDecision`; the Classic path is unchanged. A failed save confirms nothing.
    @discardableResult public func confirmTableDecision(run: TableRun) async -> Bool {
        guard contextActive, !busy, !liveRunning, !tableRunning, isSaved, run.sessionID == draft.id, run.state == .complete,
              let edit = run.edit else {
            error = "Save the session and finish the table run before confirming its decision."
            return false
        }
        // Like Classic: the decision is saved with exactly what the owner reviewed, never with unsaved edits riding along.
        guard !hasUnsavedChanges else {
            error = "The session has unsaved changes. Save or discard them, then confirm the decision. Nothing was saved."
            return false
        }
        guard draft.prompt == run.question else {
            error = "The planning question changed since this run, so its answer cannot be confirmed for the new question."
            return false
        }
        pendingLivePlan = nil
        busy = true; defer { busy = false }
        do {
            var submitted = draft
            try submitted.recordTableRunRef(TableRunRef(id: run.runID, question: run.question))
            submitted.payloadVersion = submitted.requiredPayloadVersion
            func clip(_ text: String, _ limit: Int) -> String {
                var out = text
                while out.utf8.count > limit { out = String(out.dropLast()) }
                return out
            }
            let rationale = clip(edit.sections.map { "\($0.heading): \($0.body)" }.joined(separator: "\n\n"), 16_000)
            let dissent = clip(edit.marginNotes.map { note in
                "\(note.claim): \(note.dissent)" + (note.by.isEmpty ? "" : " (\(note.by))") + (note.ruling.map { " Ruling: \($0)" } ?? "")
            }.joined(separator: "\n"), 16_000)
            let decision = try RoundtableDecision(session: submitted, sourceRunID: run.runID, choice: clip(edit.answer, 8000),
                                                  rationale: rationale, dissent: dissent, nextSteps: "",
                                                  sharedCode: run.codeContext?.recordLines)
            submitted.decisions = (submitted.decisions ?? []) + [decision]
            let saved = try await store.save(submitted)
            draft = saved; baseline = saved; self.error = ""
            do { history = try await store.list() }
            catch { self.error = "Decision saved. History refresh failed: \(error.localizedDescription)" }
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
}

@MainActor
extension RoundtableLibrary {
    public func prepareLive(claude: String, codex: String, limits: LiveLimits) async {
        guard contextActive, !busy, !liveRunning, !tableRunning else { return }
        pendingLivePlan = nil
        let generation = approvalGeneration
        do {
            guard (draft.liveRuns?.count ?? 0) < 10 else {
                throw SessionStoreError.invalid("This session has ten runs. Start a new session to keep history bounded.")
            }
            // Reserve more than the bridge's maximum encoded checkpoint size before spending any allowance.
            guard try JSONEncoder().encode(draft).count <= 900_000 else {
                throw SessionStoreError.invalid("This session has insufficient room for live results. Start a new session for this run.")
            }
            let plan = try LivePlan(session: draft, claude: claude, codex: codex, limits: limits)
            await save()
            guard generation == approvalGeneration, error.isEmpty, isSaved, !hasUnsavedChanges, plan.matches(draft) else { return }
            pendingLivePlan = plan
        } catch { self.error = error.localizedDescription }
    }
    public func dismissLiveApproval() { pendingLivePlan = nil; approvalGeneration += 1 }
    @discardableResult public func saveTeam(_ team: TeamConfiguration, for reviewed: RoundtableSession) async -> RoundtableSession? {
        dismissLiveApproval()
        return await persistTeam(team, for: reviewed)
    }
    private func persistTeam(_ team: TeamConfiguration, for reviewed: RoundtableSession) async -> RoundtableSession? {
        guard contextActive, !busy, !liveRunning, draft == reviewed else { error = "The session changed. Review the team again."; return nil }
        busy = true; defer { busy = false }
        do {
            try team.validate()
            var submitted = reviewed; submitted.payloadVersion = submitted.requiredPayloadVersion; submitted.teamConfiguration = team
            let saved = try await store.save(submitted); draft = saved; baseline = saved; error = ""
            do { history = try await store.list() } catch { self.error = "Team saved. History refresh failed: \(error.localizedDescription)" }
            return saved
        } catch { self.error = error.localizedDescription; return nil }
    }
    public func prepareTeam(_ team: TeamConfiguration, catalog: [TeamModel], claude: String, codex: String, limits: LiveLimits) async {
        guard contextActive, !Task.isCancelled, !busy, !liveRunning else { return }; dismissLiveApproval()
        do {
            try team.validate()
            guard team.members.allSatisfy({ member in catalog.contains { $0.sameSelection(as: member.model) } }), (draft.liveRuns?.count ?? 0) < 10,
                  try JSONEncoder().encode(draft).count <= 900_000 else {
                throw SessionStoreError.invalid("Check model choices and leave room in session history before review.")
            }
            try team.validateInitialContext(question:draft.prompt,objective:draft.objective)
            let generation = approvalGeneration
            guard let saved = await persistTeam(team, for: draft) else { return }
            let plan = try LivePlan(session: saved, claude: claude, codex: codex, limits: limits, team: team)
            guard !Task.isCancelled, generation == approvalGeneration, !hasUnsavedChanges, plan.matches(draft) else { return }
            pendingLivePlan = plan
        } catch { self.error = error.localizedDescription }
    }
    /// Consume before any await: cancelling, failing, editing or reopening never restores approval.
    public func approveLive(_ reviewed: LivePlan) {
        guard contextActive, !busy, !liveRunning, !tableRunning, pendingLivePlan == reviewed, reviewed.matches(draft) else { return }
        pendingLivePlan = nil; liveRunning = true; liveProgress = LiveRunResult(plan: reviewed); error = ""
        liveTask = Task {
            let poll = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { break }
                    if let progress = await liveService.progress(plan: reviewed) {
                        guard !Task.isCancelled, liveRunning, draft.id == reviewed.sessionID,
                              liveProgress?.runID == reviewed.id, progress.runID == reviewed.id,
                              progress.sessionID == reviewed.sessionID else { return }
                        liveProgress = progress
                    }
                }
            }
            let result = await liveService.execute(plan: reviewed)
            poll.cancel()
            liveProgress = result
            draft.payloadVersion = draft.requiredPayloadVersion
            if draft.liveRuns == nil { draft.liveRuns = [] }
            draft.liveRuns?.append(result)
            liveRunning = false
            // Persist terminal results, even on cancellation. The service also keeps checkpoints.
            await save()
            liveTask = nil
        }
    }
    public func cancelLive() { liveTask?.cancel(); if tableRunning { table.cancel() } }
    public func waitForLive() async { await liveTask?.value; if tableRunning { await table.waitForRun() } }
}
