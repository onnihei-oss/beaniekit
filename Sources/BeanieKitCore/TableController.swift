import Foundation
import Combine

// State and actions behind the table interface (PLAN_V3 "Interface"). The controller never calls a model by
// itself: a run starts only from `approve()` on a plan that `convene(library:)` built and the owner reviewed,
// and the real provider client is constructed at that moment, never before.

public enum TableTierChoice: Equatable, Hashable, Sendable {
    case auto
    case tier(TableTier)
}

public enum TableChairRole: Equatable, Sendable {
    case drafter(Int), editor, auditor
    public var title: String {
        switch self { case .drafter: return "Drafter"; case .editor: return "Editor"; case .auditor: return "Auditor" }
    }
}

@MainActor
public final class TableController: ObservableObject {
    public static let chairCount = 6

    // MARK: Published state

    @Published public var mode: TableMode = .plan { didSet { if mode != oldValue { modeOrStakesChanged() } } }
    @Published public var tierChoice: TableTierChoice = .auto { didSet { if tierChoice != oldValue { tierChanged() } } }
    @Published public var highStakes = false { didSet { if highStakes != oldValue { modeOrStakesChanged() } } }
    /// Off by default. On: drafters may share a model family (even one model), each drafter gets a different lens and
    /// a fixed editor writes the answer, like the benchmark's "three lenses" arm.
    @Published public var sameFamily = false { didSet { if sameFamily != oldValue { sameFamilyChanged() } } }
    @Published public var project: ProjectKind = .general { didSet { if project != oldValue { projectChanged() } } }
    @Published public var privateProject = false { didSet { if privateProject != oldValue { privateChanged() } } }
    @Published public private(set) var setup: TableSetup?
    @Published public private(set) var preflight: PreflightEstimate?
    @Published public private(set) var pendingPlan: TablePlan?
    @Published public private(set) var run: TableRun?
    @Published public private(set) var runs: [TableRun] = []
    /// Saved run rows of this session that could not be read; the readable runs still show.
    @Published public private(set) var unreadableRuns = 0
    /// The code the owner chose for the next run (not saved with the session; a run stores its own copy).
    @Published public private(set) var codeContext: TableCodeContext?
    public var unreadableRunsText: String? { TableRoundtableService.unreadableText(unreadableRuns) }
    @Published public private(set) var busy = false
    @Published public private(set) var suggesting = false
    @Published public private(set) var error: String?
    @Published public private(set) var logLines: [String] = []
    @Published public private(set) var savedTables: [String: TableSetup] = [:]
    /// Name of the starting table whose lenses are applied ("" for none).
    @Published public private(set) var tableChoice = ""
    @Published public private(set) var environmentLoaded = false
    @Published public private(set) var localStatus: LocalStatus = .checking
    @Published public private(set) var memoryFit: LocalMemoryFit
    /// Which Claude CLI is signed in, for the seat picker.
    @Published public private(set) var claudeDiscovery = ClaudeDiscovery(chosen: nil, candidates: [])
    /// Seats the last suggestion replaced because the tier's default was unavailable, one sentence each.
    @Published public private(set) var tierSwaps: [String] = []
    /// Bumped when a subscription limit is recorded or cleared, so views re-read the model choices.
    @Published public private(set) var quotaRevision = 0

    // MARK: Private state

    private let environment: TableEnvironment
    private var registry: ModelRegistry?
    private var registryModels: [RegistryModel] = []
    private var localModels: [LocalModel] = []
    private var claudePath = ""
    private var codexPath = ""
    private var monthSpent = 0.0
    /// Display-only euro rate; all caps and sums stay in USD.
    @Published public private(set) var euroRate: EuroRate?
    private var keyLimitRemaining: Double?
    private weak var library: RoundtableLibrary?
    private var readService: TableRoundtableService?
    private var runService: TableRoundtableService?
    private var runTask: Task<Void, Never>?
    private var generation = 0
    private var customized = false
    private var tierBeforePrivate: TableTierChoice = .auto
    private var applyingInternalChange = false
    private var loggedCalls: [Int: TableCall.State] = [:]
    private var registryFailure: String?
    private var loadedSessionID: UUID?

    private var localRetryTask: Task<Void, Never>?
    /// The files behind `codeContext`, read once when added and checked again before a new run starts.
    private var codeSources: [SelectedProjectSource] = []

    public init(environment: TableEnvironment = .current()) {
        self.environment = environment
        memoryFit = environment.memoryFit()
    }

    public var isFixture: Bool { environment.isFixture }
    /// True while this process is driving a run. A run stored as `running` with nobody driving it was interrupted.
    public var isRunning: Bool { runTask != nil }
    /// What the run in front is doing now: live runs are running, stored ones use `shownState`.
    public var displayState: TableRunState? { run.map { isRunning ? .running : $0.shownState } }
    public func waitForRun() async { await runTask?.value }

    // MARK: Resolved settings

    /// The tier the next suggestion uses: Private whenever the project is private.
    public var resolvedTier: TableTier {
        if privateProject { return .private }
        switch tierChoice {
        case .tier(let tier): return tier
        case .auto: return TablePresets.autoTier(mode: mode, privateProject: privateProject, highStakes: highStakes)
        }
    }

    /// True when cloud seats must stay locked.
    public var cloudLocked: Bool { privateProject || setup?.tier == .private }

    // MARK: Chairs

    public func chairRole(_ chair: Int) -> TableChairRole {
        chair < 4 ? .drafter(chair) : (chair == 4 ? .editor : .auditor)
    }

    public func seat(chair: Int) -> TableSeat? {
        guard let setup, (0..<Self.chairCount).contains(chair) else { return nil }
        switch chairRole(chair) {
        case .drafter(let i): return setup.drafters.indices.contains(i) ? setup.drafters[i] : nil
        case .editor: return setup.editorPool.first
        case .auditor: return setup.auditorPool.first
        }
    }

    /// The seat a chair shows. While a run is going, chairs 5 and 6 show the seat that actually holds the role once the
    /// engine has chosen it (the editor can be a different pool entry than the first one).
    public func displaySeat(chair: Int) -> TableSeat? {
        guard isRunning, let run else { return seat(chair: chair) }
        func find(_ id: UUID?) -> TableSeat? { id.flatMap { id in run.setup.allSeats.first { $0.id == id } } }
        switch chairRole(chair) {
        case .drafter: return seat(chair: chair)
        case .editor:
            return find(run.editor) ?? find(run.calls.last { $0.state == .running && ($0.stage == .edit || $0.stage == .fix) }?.seat)
                ?? seat(chair: chair)
        case .auditor:
            return find(run.auditor) ?? find(run.calls.last { $0.state == .running && $0.stage == .audit }?.seat) ?? seat(chair: chair)
        }
    }

    /// Whether the seat in this chair is working or failed. Drafters follow their own draft, review and challenge
    /// calls; chair 5 follows the edit and fix stages; chair 6 follows the audit stage. Nothing is "working" unless
    /// this process is driving the run.
    public func chairActivity(_ chair: Int) -> (working: Bool, failed: Bool) {
        guard let run, let seat = displaySeat(chair: chair) else { return (false, false) }
        let stages: Set<TableStage>
        switch chairRole(chair) {
        case .drafter: stages = [.draft, .review, .challenge]
        case .editor: stages = [.edit, .fix]
        case .auditor: stages = [.audit]
        }
        func mine(_ call: TableCall) -> Bool { stages.contains(call.stage) && call.seat == seat.id }
        let working = isRunning && run.calls.contains { $0.state == .running && mine($0) }
        var failed = run.calls.last(where: mine)?.state == .failed
        if let pause = run.pause, pause.seat == seat.id, stages.contains(pause.stage) { failed = true }
        return (working, failed && !working)
    }

    /// "Editor: strongest seat from a family other than the leading draft — Claude Opus or GPT-6.2 Sol", or nil when
    /// the editor is fixed (two seats, or same family allowed) and no pool rule applies.
    public var editorRuleText: String? { setup.flatMap(TableNames.editorRule) }

    /// The seat holding the gavel: the owner's pick, or the automatic rule applied to the likely spine.
    public var gavelSeat: UUID? {
        guard let setup, setup.challengeRounds > 0 else { return nil }
        if let gavel = setup.gavel { return gavel }
        guard let likelySpine = setup.drafters.max(by: { $0.strength < $1.strength }) else { return nil }
        return TableGate.gavel(setup: setup, spine: likelySpine.id).seat
    }
    public var gavelIsAutomatic: Bool { setup?.gavel == nil }

    public func isChinaHosted(_ seat: TableSeat) -> Bool {
        seat.provider == .openrouter && registryModels.first { $0.id == seat.model }?.chinaHosted == true
    }
    public func badges(_ seat: TableSeat) -> [TableBadge] {
        var list: [TableBadge] = [TableNames.badge(seat.provider)]
        if isChinaHosted(seat) { list.append(.flag) }
        return list
    }

    /// "Chair 2, GPT-6.2 Sol, Systems lens, subscription" and extras for role, gavel, China hosting and run state.
    public func chairLabel(_ chair: Int) -> String {
        let number = "Chair \(chair + 1)"
        guard let seat = displaySeat(chair: chair) else { return "\(number), empty, add a seat" }
        var parts = [number, TableNames.display(seat.model)]
        if let lens = seat.lens { parts.append("\(lens.title) lens") }
        parts.append(TableNames.kind(seat.provider))
        let role = chairRole(chair)
        if case .drafter = role {} else { parts.insert(role.title, at: 2) }
        if gavelSeat == seat.id, case .drafter = role { parts.append(gavelIsAutomatic ? "holds the gavel automatically" : "holds the gavel") }
        if isChinaHosted(seat) { parts.append("hosted in China") }
        if let rule = editorRuleText, case .editor = role { parts.append(rule) }
        let activity = chairActivity(chair)
        if activity.working { parts.append("working") }
        if activity.failed { parts.append("failed") }
        if environmentLoaded, let reason = unavailableReason(for: seat) { parts.append("unavailable: " + reason) }
        return parts.joined(separator: ", ")
    }

    // MARK: Model choices

    public var modelChoices: [TableModelChoice] {
        var list: [TableModelChoice] = []
        var seen = Set<String>()
        func lock(_ provider: TableProvider) -> String? {
            cloudLocked && provider != .ollama ? "Locked: a private project keeps every seat on this Mac." : nil
        }
        for model in registryModels where seen.insert(model.id).inserted {
            var reason: String?, note: String?
            if model.status == "retired" { reason = "Retired from the registry." }
            else if let locked = lock(model.provider) { reason = locked }
            else {
                switch model.provider {
                case .claude:
                    if claudePath.isEmpty { reason = claudeDiscovery.unavailableReason ?? "Claude CLI not found on this Mac." }
                    else { note = environment.quota.reason(.claude).map { $0 + " You can still seat it." } }
                case .codex:
                    if codexPath.isEmpty { reason = "Codex CLI not found on this Mac." }
                    else { note = environment.quota.reason(.codex).map { $0 + " You can still seat it." } }
                case .openrouter:
                    if model.status == "candidate" { reason = "Candidate: seated only after it passes the benchmark." }
                    else { note = "The OpenRouter key is checked when you approve a run." }
                case .ollama:
                    let found = localModels.first { $0.name == model.id && $0.localWeights }
                    reason = localStatus.reason(model: model.id, installed: found != nil)
                    if reason == nil, let found { (reason, note) = memoryText(model: model.id, weights: found.bytes) }
                }
            }
            let installed = localModels.first { $0.name == model.id && $0.localWeights }
            list.append(TableModelChoice(provider: model.provider, model: model.id, family: model.family, strength: model.strength,
                                         chinaHosted: model.chinaHosted, priceText: price(model), digest: installed?.digest,
                                         bytes: installed?.bytes, unavailableReason: reason, note: note))
        }
        for local in localModels where local.localWeights && seen.insert(local.name).inserted {
            var reason = localStatus.reason(model: local.name, installed: true)
            var note: String?
            if reason == nil { (reason, note) = memoryText(model: local.name, weights: local.bytes) }
            list.append(TableModelChoice(provider: .ollama, model: local.name,
                                         family: TableSeat.defaultFamily(provider: .ollama, model: local.name),
                                         strength: TableSeat.defaultStrength(model: local.name), chinaHosted: false,
                                         priceText: "Local, free", digest: local.digest, bytes: local.bytes,
                                         unavailableReason: reason, note: note))
        }
        return list
    }

    /// The approval sheet's memory lines for the local seats of this plan.
    public func approvalMemoryLines(for setup: TableSetup) -> [String] {
        TableMemoryText.approvalLines(setup: setup, fit: memoryFit)
    }

    /// Too large for this Mac blocks the seat; tight (more than is free now) only warns.
    private func memoryText(model: String, weights: Int64) -> (reason: String?, note: String?) {
        switch memoryFit.verdict(weights: weights) {
        case .fits: return (nil, nil)
        case .tight: return (nil, memoryFit.note(model: model, weights: weights))
        case .tooLarge: return (memoryFit.note(model: model, weights: weights), nil)
        }
    }

    private func price(_ model: RegistryModel) -> String {
        switch model.provider {
        case .claude, .codex: return "Subscription, no dollar cost"
        case .ollama: return "Local, free"
        case .openrouter: return TableMoney.perMillion(promptUSD: model.promptUSDPerMTok, completionUSD: model.completionUSDPerMTok, rate: euroRate)
        }
    }

    private func choice(for seat: TableSeat) -> TableModelChoice? {
        modelChoices.first { $0.provider == seat.provider && $0.model == seat.model }
    }

    /// Why a seat cannot be used now, or nil. Fails closed: with no registry, or a model the registry does not know,
    /// the seat is unavailable with the reason. Nil also while the environment is still loading (see `problem`).
    public func unavailableReason(for seat: TableSeat) -> String? {
        guard environmentLoaded else { return nil }
        if cloudLocked, seat.provider != .ollama { return "Locked: a private project keeps every seat on this Mac." }
        if registry == nil {
            return "The model registry could not be opened" + (registryFailure.map { " (\($0))" } ?? "") + ", so this model cannot be checked."
        }
        guard let found = choice(for: seat) else { return "This model is not in the registry, so it cannot be seated." }
        return found.unavailableReason
    }

    /// Why this model cannot take this chair even though it is installed and ready, or nil.
    public func blockedReason(_ choice: TableModelChoice, chair: Int) -> String? {
        if let reason = choice.unavailableReason { return reason }
        guard let setup, case .drafter(let index) = chairRole(chair) else { return nil }
        for (i, other) in setup.drafters.enumerated() where i != index && other.family == choice.family && !setup.allowSameFamily {
            return "Chair \(i + 1) already seats the \(choice.family) family. Turn on Same family to seat it anyway."
        }
        return nil
    }

    /// Two or three picks for this chair: the strongest ready models, from families not yet seated for drafters.
    public func recommended(chair: Int) -> [TableModelChoice] {
        let ready = modelChoices.filter { blockedReason($0, chair: chair) == nil && $0.model != seat(chair: chair)?.model }
        var picks: [TableModelChoice] = []
        var families = Set<String>()
        // Families no other drafter holds come first, so a mixed table stays the suggestion even with Same family on.
        let seated: Set<String> = {
            guard let setup, case .drafter(let index) = chairRole(chair) else { return [] }
            return Set(setup.drafters.enumerated().filter { $0.offset != index }.map(\.element.family))
        }()
        let ranked = ready.sorted { (seated.contains($0.family) ? 1 : 0, -$0.strength) < (seated.contains($1.family) ? 1 : 0, -$1.strength) }
        for choice in ranked where families.insert(choice.family).inserted {
            picks.append(choice); if picks.count == 3 { break }
        }
        return picks
    }

    /// Models the owner may swap in for a paused seat: available ones other than the paused model, and only local
    /// ones when the run is private or the private project chip is on.
    public func swapChoices(for run: TableRun) -> [TableModelChoice] {
        guard let pause = run.pause else { return [] }
        let paused = run.setup.allSeats.first { $0.id == pause.seat }
        let locked = cloudLocked || run.setup.tier == .private || run.setup.privateProject == true
        return modelChoices.filter { $0.isAvailable && $0.model != paused?.model && (!locked || $0.provider == .ollama) }
    }

    // MARK: Environment

    /// Opens the registry and looks for local models and CLIs. Read-only; never reads the Keychain or calls a model.
    public func refreshEnvironment() async {
        do {
            if registry == nil { registry = try environment.registry() }
            if let registry {
                registryModels = try await registry.snapshot()
                euroRate = await environment.cachedEuroRate(registry)
                let refresh = environment.refreshEuroRate
                Task { [weak self] in
                    let fresh = await refresh(registry)
                    guard let self, let fresh, fresh != self.euroRate else { return }
                    self.euroRate = fresh
                    self.updatePreflight()
                }
                monthSpent = (try? await registry.monthToDateOpenRouterUSD()) ?? 0
                // The last key status a call reported, if it is fresh enough to trust.
                if let status = try? await registry.lastKeyStatus(), Date().timeIntervalSince(status.at) < 86_400 {
                    keyLimitRemaining = status.limitRemainingUSD
                } else { keyLimitRemaining = nil }
            }
            registryFailure = nil
        } catch {
            registryFailure = error.localizedDescription
            self.error = "The model registry could not be opened: \(error.localizedDescription)"
        }
        memoryFit = environment.memoryFit()
        localRetryTask?.cancel()
        let first = await environment.localReadiness()
        applyLocal(first)
        claudeDiscovery = await environment.claudeDiscovery(library?.workspaceRootURL)
        claudePath = claudeDiscovery.chosen ?? ""
        codexPath = environment.executables().codex
        codexVersion = codexPath.isEmpty ? nil : await environment.codexVersion(codexPath)
        environmentLoaded = true
        updatePreflight()
        // Ollama may still be starting: keep asking in the background without holding the picker.
        if localStatus == .unreachable, !environment.localBackoff.isEmpty {
            localRetryTask = Task { [weak self] in await self?.retryLocal(startingAfter: first) }
        }
    }

    /// Asks Ollama again now, retrying with backoff while it does not answer. Backs the "Check again" button.
    public func recheckLocal() async {
        localRetryTask?.cancel()
        memoryFit = environment.memoryFit()
        localStatus = .checking
        await retryLocal(startingAfter: nil)
        updatePreflight()
    }

    /// Probes the Claude CLIs again (after `claude auth login`, or a probe that was too slow at launch).
    public func recheckClaude() async {
        guard !checkingClaude else { return }
        checkingClaude = true; defer { checkingClaude = false }
        claudeDiscovery = await environment.claudeDiscovery(library?.workspaceRootURL)
        claudePath = claudeDiscovery.chosen ?? ""
        codexPath = environment.executables().codex
        codexVersion = codexPath.isEmpty ? nil : await environment.codexVersion(codexPath)
        updatePreflight()
    }
    @Published public private(set) var checkingClaude = false
    @Published public private(set) var codexVersion: String?
    /// Notices for provider CLIs whose version differs from the tested one (M8), one per line; nil when none.
    public var cliNotice: String? {
        let notices = [claudeDiscovery.versionNotice,
                       CLIVersions.notice(tool: "Codex CLI", version: codexVersion, tested: CLIVersions.testedCodex)].compactMap { $0 }
        return notices.isEmpty ? nil : notices.joined(separator: "\n")
    }

    /// Waits for a running background retry (tests and the Check again button use it).
    public func waitForLocal() async { await localRetryTask?.value }

    private func applyLocal(_ readiness: LocalReadiness) {
        localModels = readiness.models
        localStatus = LocalStatus.from(readiness)
    }

    private func retryLocal(startingAfter first: LocalReadiness?) async {
        var latest = first
        var delays = environment.localBackoff[...]
        while true {
            if let latest, LocalStatus.from(latest) != .unreachable { break }
            if latest != nil {
                guard let delay = delays.popFirst() else { break }
                localStatus = .checking
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                if Task.isCancelled { return }
            }
            latest = await environment.localReadiness()
            if Task.isCancelled { return }
        }
        if let latest { applyLocal(latest) }
    }

    // MARK: Suggest and edit

    public func suggestTable() async {
        guard !suggesting else { return }
        suggesting = true; defer { suggesting = false }
        error = nil
        if !environmentLoaded { await refreshEnvironment() }
        let tier = resolvedTier
        do {
            var next = try TablePresets.setup(tier: tier, mode: mode, project: project, registry: registryModels, local: localModels,
                                              highStakes: highStakes, seed: environment.seed, fit: memoryFit)
            if let table = TableLensCatalog.table(named: tableChoice) {
                next.drafters = TableLensCatalog.apply(table: table, to: next.drafters)
                next = Self.sharingDefinitions(next)
            }
            if sameFamily || next.allowSameFamily {
                // A preset may need one family (Private on a small Mac): the switch shows it, and lenses give the variety.
                next.allowSameFamily = true; next = Self.rebuiltRoles(next, lensPool: lensPool)
                if !sameFamily { applyingInternalChange = true; sameFamily = true; applyingInternalChange = false }
            }
            (next, tierSwaps) = substitutingUnavailable(next)
            customized = false
            commit(next)
        } catch {
            self.error = error.localizedDescription
        }
    }

    public func setSeat(chair: Int, seat: TableSeat) {
        guard !isRunning else { return }   // seats are fixed while a run is going (keyboard and accessibility paths included)
        guard (0..<Self.chairCount).contains(chair) else { return }
        tierSwaps = []
        if cloudLocked, seat.provider != .ollama { error = "Locked: a private project keeps every seat on this Mac."; return }
        error = nil
        var next = setup ?? TableSetup(mode: mode, tier: resolvedTier, drafters: [], editorPool: [], highStakes: highStakes)
        switch chairRole(chair) {
        case .drafter(let index):
            if next.drafters.indices.contains(index) {
                var replacement = seat
                let old = next.drafters[index]
                replacement.id = old.id; replacement.lens = seat.lens ?? old.lens; replacement.perspective = seat.perspective ?? old.perspective
                next = Self.replacing(old.id, with: replacement, in: next)
                next = Self.followingSwap(from: old, to: replacement, in: next)
            } else if next.drafters.count < 4 {
                next.drafters.append(seat)
            } else { return }
        case .editor:
            if next.editorPool.isEmpty { next.editorPool = [seat] }
            else { var replacement = seat; replacement.id = next.editorPool[0].id; next = Self.replacing(replacement.id, with: replacement, in: next) }
        case .auditor:
            if next.auditorPool.isEmpty { next.auditorPool = [seat] }
            else { var replacement = seat; replacement.id = next.auditorPool[0].id; next = Self.replacing(replacement.id, with: replacement, in: next) }
        }
        customized = true
        commit(Self.rebuiltRoles(next, lensPool: lensPool))
    }

    public func clearSeat(chair: Int) {
        guard !isRunning else { return }   // seats are fixed while a run is going (keyboard and accessibility paths included)
        guard var next = setup, seat(chair: chair) != nil else { return }
        switch chairRole(chair) {
        case .drafter(let index):
            let removed = next.drafters.remove(at: index)
            if next.gavel == removed.id { next.gavel = nil }
        case .editor: next.editorPool.removeFirst()
        case .auditor: next.auditorPool = []
        }
        customized = true
        commit(Self.rebuiltRoles(next, lensPool: lensPool))
    }

    public func setLens(chair: Int, lens: TableLens?) {
        guard !isRunning else { return }   // seats are fixed while a run is going (keyboard and accessibility paths included)
        guard var next = setup, var seat = seat(chair: chair) else { return }
        seat.lens = lens
        next = Self.replacing(seat.id, with: seat, in: next)
        tableChoice = ""
        customized = true
        commit(next)
    }

    public func moveGavel(to seatID: UUID) {
        guard !isRunning else { return }   // seats are fixed while a run is going (keyboard and accessibility paths included)
        guard var next = setup, next.drafters.contains(where: { $0.id == seatID }) else { return }
        guard next.challengeRounds > 0 else { error = "This table has no challenge stage, so the gavel stays on the shelf."; return }
        error = nil
        next.gavel = seatID
        commit(next)
    }

    public func resetGavelToAutomatic() {
        guard !isRunning else { return }   // seats are fixed while a run is going (keyboard and accessibility paths included)
        guard var next = setup else { return }
        next.gavel = nil; commit(next)
    }

    public func applyStartingTable(_ name: String) {
        guard !isRunning else { return }   // seats are fixed while a run is going (keyboard and accessibility paths included)
        guard let table = TableLensCatalog.table(named: name) else { return }
        tableChoice = name
        guard var next = setup else { invalidate(); return }
        next.drafters = TableLensCatalog.apply(table: table, to: next.drafters)
        commit(Self.sharingDefinitions(next))
    }

    public func clearStartingTable() { guard !isRunning else { return }; tableChoice = ""; invalidate() }

    // MARK: Saved tables

    public func saveTable(_ name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 60 else { error = "Give the table a name of up to 60 characters."; return }
        guard let setup else { error = "Suggest a table first."; return }
        do { try setup.validate() } catch { self.error = error.localizedDescription; return }
        guard let root = library?.workspaceRootURL else { error = "Open a session first, so the table can be saved in this workspace."; return }
        var next = savedTables
        guard next[trimmed] != nil || next.count < TableSavedTables.maxTables else {
            error = "Keep at most \(TableSavedTables.maxTables) saved tables."; return
        }
        next[trimmed] = setup
        do { try TableSavedTables.save(next, root: root) } catch { self.error = "The table was not saved: \(error.localizedDescription)"; return }
        savedTables = next
        error = nil
    }

    /// Reads the workspace's saved tables. A damaged file is reported, never silently replaced.
    func loadSavedTables(library: RoundtableLibrary) {
        do { savedTables = try TableSavedTables.load(root: library.workspaceRootURL) }
        catch { self.error = "Saved tables could not be read: \(error.localizedDescription)" }
    }

    public func loadTable(_ name: String) {
        guard !isRunning else { return }   // seats are fixed while a run is going (keyboard and accessibility paths included)
        guard let saved = savedTables[name] else { return }
        applyingInternalChange = true
        mode = saved.mode; highStakes = saved.highStakes; sameFamily = saved.allowSameFamily
        privateProject = saved.privateProject ?? false
        tierChoice = .tier(saved.tier)
        applyingInternalChange = false
        tableChoice = ""
        customized = true
        commit(saved)
    }

    // MARK: Session

    /// Called when the session in front changes (or first appears): drops the previous session's table and run, then
    /// loads this session's saved setup (with its Private chip) and finished runs. Read errors are shown, not swallowed.
    public func sessionChanged(library: RoundtableLibrary) async {
        self.library = library
        guard !isRunning else { return }
        let sessionID = library.draft.id
        invalidate()
        if loadedSessionID != sessionID { forgetSessionSetup() }
        loadedSessionID = sessionID
        run = nil; logLines = []; loggedCalls = [:]; runs = []; unreadableRuns = 0
        loadSavedTables(library: library)
        guard library.isSaved else { return }
        let service = reader(library)
        do {
            let report = try await service.runsReport(sessionID: sessionID)
            let loaded = report.runs
            guard library.draft.id == sessionID else { return }
            runs = loaded; unreadableRuns = report.unreadable
            if let last = loaded.last { run = last }
        } catch { self.error = "The saved table runs could not be read: \(error.localizedDescription)" }
        do {
            if setup == nil, let saved = try await service.setup(sessionID: sessionID), library.draft.id == sessionID {
                await refreshEnvironment()
                guard library.draft.id == sessionID else { return }
                applyingInternalChange = true
                mode = saved.mode; highStakes = saved.highStakes; sameFamily = saved.allowSameFamily
                privateProject = saved.privateProject ?? false
                tierChoice = .tier(saved.tier)
                applyingInternalChange = false
                commit(saved)
            }
        } catch { self.error = "The saved table could not be read: \(error.localizedDescription)" }
        if run != nil, !environmentLoaded { await refreshEnvironment() }
    }

    /// Shows one of this session's earlier runs. Read-only: it never starts, resumes or changes anything.
    /// Ignored while a run is in progress or when the run is not in this session's list.
    public func show(runID: UUID) {
        guard !isRunning, let found = runs.first(where: { $0.runID == runID }) else { return }
        guard run?.runID != runID else { return }
        run = found
        logLines = []; loggedCalls = [:]; pausing = false
    }

    /// True when the run in front is an older run of this session, which can be read but not resumed or paused.
    public var viewingOlderRun: Bool {
        guard let id = run?.runID, let index = runs.firstIndex(where: { $0.runID == id }) else { return false }
        return index < runs.count - 1
    }

    /// A different session never inherits the last one's table, chip, starting table or error.
    private func forgetSessionSetup() {
        applyingInternalChange = true
        privateProject = false; tierChoice = .auto
        applyingInternalChange = false
        setup = nil; preflight = nil; pendingPlan = nil
        tableChoice = ""; customized = false; error = nil
        codeContext = nil; codeSources = []
    }

    // MARK: Code context

    /// Uses this context for the next run. `sources` are the files it was read from, checked again before the run.
    public func useCodeContext(_ context: TableCodeContext, sources: [SelectedProjectSource]) throws {
        guard !isRunning else { throw SessionStoreError.invalid("A run is in progress; change the code context after it.") }
        try context.validate()
        codeContext = context; codeSources = sources
        invalidate(); updatePreflight()
        log("Code context set: \(context.summary).")
    }

    public func clearCodeContext() {
        guard codeContext != nil, !isRunning else { return }
        codeContext = nil; codeSources = []
        invalidate(); updatePreflight()
        log("Code context removed.")
    }

    /// Registry context windows by model id (0 where the registry does not know).
    public var contextWindows: [String: Int] {
        Dictionary(registryModels.map { ($0.id, $0.contextTokens) }, uniquingKeysWith: { max($0, $1) })
    }

    /// Why the seated table cannot take `context` with this question, or nil: local-seat limits and the prompt estimate.
    public func codeContextProblem(_ context: TableCodeContext, question: String) -> String? {
        guard let setup else { return nil }
        do {
            let limit = try TablePlan.checkContext(context, seats: setup.allSeats, windows: contextWindows)
            let charter = TableCharter.make(question: question.isEmpty ? "?" : question, mode: setup.mode)
            _ = try TablePlan.promptEstimate(setup: setup, charter: charter, context: context, limit: limit)
            return nil
        } catch { return error.localizedDescription }
    }

    /// The per-prompt limit the seated table would get with `context` (120,000 or 200,000 bytes).
    public func promptLimit(for context: TableCodeContext) -> Int? {
        guard let setup else { return nil }
        return TablePlan.promptLimit(context: context, seats: setup.allSeats, windows: contextWindows)
    }

    /// Who receives the code: one line per model at the table, with zero-data-retention status and the China warning.
    public func contextRecipients() -> [TableContextRecipient] {
        guard let setup else { return [] }
        var seen = Set<String>(), out: [TableContextRecipient] = []
        for seat in setup.allSeats where seen.insert(seat.provider.rawValue + ":" + seat.model).inserted {
            let model = registryModels.first { $0.id == seat.model }
            out.append(TableContextRecipient(provider: seat.provider, model: seat.model, zdr: model?.zdr, chinaHosted: isChinaHosted(seat)))
        }
        return out
    }

    /// True when the open session already holds a confirmed decision on the run in front.
    public func hasDecision(in library: RoundtableLibrary) -> Bool {
        guard let id = run?.runID else { return false }
        return library.draft.decisions?.contains { $0.sourceRunID == id } == true
    }

    /// The brief changed: any reviewed approval no longer matches it.
    public func briefChanged() { invalidate() }

    // MARK: Convene, approve, cancel, resume

    public func convene(library: RoundtableLibrary) async {
        guard !busy, !isRunning else { return }
        self.library = library
        error = nil; pendingPlan = nil
        guard let setup else { error = "Suggest a table first."; return }
        if let problem { error = problem; return }
        let brief = library.draft.prompt
        guard !brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { error = "Type the planning question first."; return }
        busy = true; defer { busy = false }
        let mark = generation
        if setup.allSeats.contains(where: { $0.provider == .openrouter }), let problem = await environment.keyProblem() {
            error = problem
            return
        }
        if library.hasUnsavedChanges || !library.isSaved { await library.save() }
        guard library.isSaved, !library.hasUnsavedChanges else {
            error = library.error.isEmpty ? "The session could not be saved, so no plan was made." : library.error
            return
        }
        do {
            let plan = try TablePlan(sessionID: library.draft.id, question: brief, setup: setup,
                                     codeContext: codeContext, contextWindows: contextWindows)
            try await reader(library).saveSetup(setup, sessionID: plan.sessionID)
            guard mark == generation else { return }   // edited while saving: the review is stale
            pendingPlan = plan
            updatePreflight()
        } catch { self.error = error.localizedDescription }
    }

    public func dismissApproval() { pendingPlan = nil }

    public func approve() {
        guard let plan = pendingPlan, let library, !isRunning, !fileChecking else { return }
        pendingPlan = nil; error = nil
        // A new run checks the shared files again, off the main thread; a changed file sent in full stops it before any
        // call. A file only in the project map does not: the run starts with a note naming up to 10 such files.
        if plan.resume == nil, let context = plan.codeContext {
            let sources = codeSources
            fileChecking = true
            log("Checking the shared files before the run.")
            let work = Task.detached(priority: .userInitiated) { try TableSourceRecheck.check(sources: sources, context: context) }
            recheckTask = Task { [weak self] in
                let outcome: TableSourceRecheck?
                do { outcome = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() } }
                catch { outcome = nil }
                guard let self else { return }
                self.fileChecking = false; self.recheckTask = nil
                guard let outcome else {
                    self.log("File check cancelled; no run was started.")
                    return
                }
                if outcome.blocksRun {
                    self.error = "A file in the code context changed since you added it, so no run was started and no model was called. Add the code context again to share the current text."
                    self.log("Run stopped before any call: a shared file changed.")
                    return
                }
                guard !self.isRunning, self.codeContext == context else { return }
                var next = plan
                if let note = outcome.note { next.startNotes = [note]; self.log(note) }
                self.begin(plan: next, library: library)
            }
            return
        }
        begin(plan: plan, library: library)
    }

    public func cancel() { runTask?.cancel(); recheckTask?.cancel() }

    /// True while a new run's shared files are being read again; no call starts during the check.
    @Published public private(set) var fileChecking = false
    private var recheckTask: Task<Void, Never>?

    /// True from the owner's Pause until the run stops; the strip shows "Pausing after the current call".
    @Published public private(set) var pausing = false
    /// Asks the running table to stop before its next call. Calls already running finish and are kept.
    public func requestPause() {
        guard isRunning, let runID = run?.runID, let service = runService else { return }
        pausing = true
        log("Pause requested: the table stops before its next call.")
        Task { await service.requestPause(runID: runID) }
    }

    /// Continues a paused or interrupted run. A choice is only valid for a paused run. The pressed button is the approval.
    public func resume(choice: TableResumeChoice? = nil) {
        guard let paused = run, let library, !isRunning, paused.state != .complete, paused.state != .cancelled else { return }
        guard !viewingOlderRun else { error = "Only the newest run can be resumed."; return }
        guard !resumeChecking else { return }
        let plan: TablePlan
        do {
            plan = try TablePlan(sessionID: paused.sessionID, question: paused.question, setup: paused.setup,
                                 resume: paused, choice: paused.pause != nil ? choice : nil,
                                 codeContext: paused.codeContext, contextWindows: contextWindows)
        } catch { self.error = error.localizedDescription; return }
        resumeChecking = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.resumeChecking = false }
            if let problem = await self.resumePreflight(plan.setup) {
                self.error = problem
                self.log("Resume stopped before any call: " + problem)
                return
            }
            guard self.run?.runID == paused.runID, !self.isRunning else { return }
            self.error = nil
            self.begin(plan: plan, library: library)
        }
    }

    /// True while Resume re-checks the seats; no call starts during the check.
    @Published public private(set) var resumeChecking = false

    /// The check before a resumed run calls anyone (M8). A paused run may be resumed hours later, after a
    /// sign-in expired or a CLI changed, so the Claude sign-in is probed again when Claude has a seat, and every
    /// drafter, plus at least one editor and one auditor when those pools are used, must still be available.
    /// Returns why the run cannot resume, or nil.
    public func resumePreflight(_ setup: TableSetup) async -> String? {
        let pools = [setup.editorPool, setup.auditorPool].filter { !$0.isEmpty }
        let seats = setup.drafters + pools.flatMap { $0 }
        if seats.contains(where: { $0.provider == .claude }) { await recheckClaude() }
        for seat in setup.drafters {
            if let reason = unavailableReason(for: seat) { return "\(seat.model) cannot take its seat again: \(reason)" }
        }
        for pool in pools where pool.allSatisfy({ unavailableReason(for: $0) != nil }) {
            let first = pool[0]
            return "No \(pool == setup.editorPool ? "editor" : "auditor") is available: \(first.model): \(unavailableReason(for: first) ?? "")"
        }
        return nil
    }

    private func begin(plan: TablePlan, library: RoundtableLibrary) {
        // Fails closed: the live client is built only with a registry that was opened and checked.
        guard let registry, environmentLoaded else {
            error = "The model registry is not open, so no run was started. No model was called."
            return
        }
        let models = registryModels
        let service = library.makeTableService(registry: registry, client: environment.client(library.workspaceRootURL, registry),
                                               costEstimate: TableCostEstimate.closure(registry: models))
        runService = service
        let runID = plan.resume?.runID ?? plan.id
        if plan.resume == nil { quotaFreshRuns.insert(runID) }
        let isResume = plan.resume != nil
        var placeholder = plan.resume ?? TableRun(runID: plan.id, sessionID: plan.sessionID, question: plan.question,
                                                 setup: plan.setup, charter: plan.charter, codeContext: plan.codeContext)
        placeholder.state = .running; placeholder.pause = nil
        let before = run
        run = placeholder
        if !isResume { logLines = []; loggedCalls = [:] }
        log(isResume ? "Resuming the run." : "Run approved. The table is convening.")
        library.setTableRunning(true)
        runTask = Task { [weak self] in
            let poll = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    if Task.isCancelled { break }
                    let progress = await service.progress(runID: runID)
                    // A reply that arrives after the run finished must not overwrite the final record.
                    if !Task.isCancelled, let progress { self?.absorb(progress) }
                }
            }
            let final = isResume ? await service.resume(plan: plan) : await service.start(plan: plan)
            poll.cancel()
            var all: [TableRun]?, readError: String?, unreadable = 0
            do { let report = try await service.runsReport(sessionID: plan.sessionID); all = report.runs; unreadable = report.unreadable }
            catch { readError = "The table runs could not be read back: \(error.localizedDescription)" }
            let spent = try? await registry.monthToDateOpenRouterUSD()
            guard let self else { library.setTableRunning(false); return }
            // No suspension from here on, so a reader never sees a finished run that still looks busy.
            if final.runID == runID { self.absorb(final) }
            else {
                // A refusal carries a fresh run id and was never saved: put back what was shown before and show why.
                self.run = before
                self.error = final.error ?? "The run was not started."
            }
            if let all { self.runs = all; self.unreadableRuns = unreadable }
            if let readError { self.error = readError }
            if let spent { self.monthSpent = spent }
            self.updatePreflight()
            self.runTask = nil; self.pausing = false
            library.setTableRunning(false)
            self.log(final.runID == runID ? "Run finished: \(final.shownState.rawValue)." : "Not started: " + (final.error ?? "refused."))
            self.objectWillChange.send()
        }
    }

    private func absorb(_ next: TableRun) {
        guard next.runID == run?.runID || run == nil else { return }
        for call in next.calls where loggedCalls[call.index] != call.state {
            loggedCalls[call.index] = call.state
            let who = TableNames.display(call.requestedModel)
            switch call.state {
            case .running: log("\(call.stage.rawValue.capitalized): \(who) is working.")
            case .succeeded: log("\(call.stage.rawValue.capitalized): \(who) replied.")
            case .failed: log("\(call.stage.rawValue.capitalized): \(who) failed" + (call.error.map { ": " + $0 } ?? "."))
            }
        }
        recordQuota(from: next)
        if next.state == .paused, run?.state != .paused, let pause = next.pause {
            log("Paused: \(TableNames.display(pause.model)) at \(pause.stage.rawValue). \(pause.message)")
        }
        run = next
    }

    private func log(_ line: String) { if logLines.count < 400 { logLines.append(line) } }

    // MARK: Result actions

    /// The document as Markdown for Copy, Export and Save. Model-written image links are removed (the viewer would fetch them).
    public func markdown() -> String? { run.map { TableSafeText.stripImages(TableRender.markdown($0)) } }

    /// Why a fixture run cannot become a decision or a project file, or nil in a real run.
    public var fixtureRefusal: String? {
        isFixture ? "Fixture mode: this output is scripted, so it cannot be confirmed as a decision or saved to the project." : nil
    }

    public func confirmDecision(library: RoundtableLibrary) async {
        if let refusal = fixtureRefusal { error = refusal; return }
        guard let run, run.state == .complete else { error = "Only a finished run can be confirmed."; return }
        if await library.confirmTableDecision(run: run) { error = nil } else { error = library.error }
    }

    /// Suggested file name for an export of the run in front.
    public func exportFileName() -> String {
        guard let run else { return "roundtable-result.md" }
        let title = run.edit?.title ?? "table result"
        let slug = String(title.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
            .reduce(into: "") { if $1 != "-" || !$0.hasSuffix("-") { $0.append($1) } }
            .trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(40))
        let day = ISO8601DateFormatter().string(from: Date()).prefix(10)
        return "\(day)-\(slug.isEmpty ? "result" : slug)-\(run.runID.uuidString.prefix(8).lowercased()).md"
    }

    /// Writes the document into `outputs/roundtable/` under the workspace (git-ignored) and returns the file.
    /// Refuses a link in place of either folder, never overwrites, and writes only Markdown text.
    @discardableResult public func saveToProject(root: URL) throws -> URL {
        if let refusal = fixtureRefusal { throw SessionStoreError.invalid(refusal) }
        guard let text = markdown(), run?.edit != nil else { throw SessionStoreError.invalid("There is no finished document to save.") }
        let fm = FileManager.default
        let outputs = root.appendingPathComponent("outputs", isDirectory: true)
        let folder = outputs.appendingPathComponent("roundtable", isDirectory: true)
        func refuseLinks() throws {
            for url in [outputs, folder] where fm.fileExists(atPath: url.path) {
                if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                    throw SessionStoreError.invalid("outputs/roundtable is a link; nothing was written.")
                }
            }
        }
        try refuseLinks()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try refuseLinks()
        let file = folder.appendingPathComponent(exportFileName())
        if fm.fileExists(atPath: file.path) { return file }
        try Data(text.utf8).write(to: file, options: [.withoutOverwriting])
        return file
    }

    // MARK: Validation

    /// Why Convene is unavailable, or nil when the table is ready.
    public var problem: String? {
        guard let setup else { return "Suggest a table first." }
        do { try setup.validate() } catch {
            if !setup.allowSameFamily, error.localizedDescription.contains("share a model family") {
                return "Two drafters share a model family. Pick another model, or turn on Same family."
            }
            return error.localizedDescription
        }
        if let reason = Self.sameFamilyLensProblem(setup) { return reason }
        guard environmentLoaded else { return "Still checking which models are installed. Try again in a moment." }
        for seat in setup.allSeats {
            if let reason = unavailableReason(for: seat) { return "\(TableNames.display(seat.model)) is unavailable. \(reason)" }
        }
        return nil
    }

    /// Balanced-style presets copy the drafters into the editor pool. When a drafter's model is swapped out and no
    /// other drafter still uses it, the pool's copies of the old model become copies of the new one, so a model the
    /// owner removed (for example one out of quota) can never come back as the editor.
    static func followingSwap(from old: TableSeat, to new: TableSeat, in setup: TableSetup) -> TableSetup {
        // A fixed editor is the owner's own choice; only the pool a preset mirrored from the drafters follows.
        guard !setup.fixedEditor, old.model != new.model || old.provider != new.provider,
              !setup.drafters.contains(where: { $0.model == old.model && $0.provider == old.provider }) else { return setup }
        var next = setup
        for i in next.editorPool.indices where next.editorPool[i].model == old.model && next.editorPool[i].provider == old.provider
            && !next.drafters.contains(where: { $0.id == next.editorPool[i].id }) {
            next.editorPool[i] = TableSeat(id: next.editorPool[i].id, provider: new.provider, model: new.model, digest: new.digest,
                                           bytes: new.bytes, family: new.family, strength: new.strength)
        }
        return next
    }

    // MARK: Subscriptions and substitutes

    /// One line per subscription for the preflight and the approval sheet.
    public var subscriptionLines: [String] {
        _ = quotaRevision
        var lines: [String] = []
        if claudePath.isEmpty { lines.append("Claude: not signed in.") }
        else if let reason = environment.quota.reason(.claude) { lines.append("Claude: " + reason) }
        else { lines.append("Claude: signed in.") }
        if codexPath.isEmpty { lines.append("ChatGPT: Codex CLI not found.") }
        else if let reason = environment.quota.reason(.codex) { lines.append("ChatGPT: " + reason) }
        else { lines.append("ChatGPT: Codex CLI found, no limit seen.") }
        return lines
    }

    /// A subscription that paused on its usage limit is remembered (with the reset time when the provider gave one),
    /// booked to the provider of the call that failed. It is cleared only by a call of that provider that succeeds
    /// later than the limit was seen: a call index after the failed one in the same run, or any success in a later
    /// live run. Called only for live progress, never for history.
    private func recordQuota(from next: TableRun) {
        var changed = false
        let limitCall = next.calls.last { $0.errorCode == "quotaOrBilling" && ($0.provider == .claude || $0.provider == .codex) }
        if let pause = next.pause, pause.code == "quotaOrBilling", let failed = limitCall, failed.seat == pause.seat,
           environment.quota.limit(failed.provider)?.at != pause.at {
            environment.quota.record(failed.provider, resetsAt: pause.resetsAt, at: pause.at); changed = true
        }
        for provider in [TableProvider.claude, .codex] where environment.quota.limit(provider) != nil {
            let lastLimit = next.calls.last { $0.provider == provider && $0.errorCode == "quotaOrBilling" }?.index
            let recovered = next.calls.contains { call in
                guard call.provider == provider, call.state == .succeeded else { return false }
                if let lastLimit { return call.index > lastLimit }
                return quotaFreshRuns.contains(next.runID)
            }
            if recovered { environment.quota.clear(provider); changed = true }
        }
        if changed { quotaRevision += 1 }
    }
    /// Runs started after this controller last recorded a limit: any success in them is a genuine recovery.
    private var quotaFreshRuns: Set<UUID> = []

    /// Replaces each seat the tier picked but this Mac cannot use now with the closest available model: same provider
    /// first, then nearest strength; never a China-hosted model for a seat that was not, never a family another
    /// drafter already holds (unless Same family is on), local only for Private. Returns the sentences to show.
    func substitutingUnavailable(_ setup: TableSetup) -> (TableSetup, [String]) {
        var next = setup, lines: [String] = []
        let localOnly = cloudLocked || setup.tier == .private
        for seat in setup.allSeats {
            guard let current = next.allSeats.first(where: { $0.id == seat.id }),
                  let reason = unavailableReason(for: current) ?? environment.quota.reason(current.provider) else { continue }
            let isDrafter = next.drafters.contains { $0.id == seat.id }
            let others = Set(next.drafters.filter { $0.id != seat.id }.map(\.family))
            let used = Set(next.allSeats.map(\.model))
            let original = choice(for: current)
            let pick = modelChoices.filter { c in
                c.isAvailable && environment.quota.reason(c.provider) == nil && !used.contains(c.model) && (!localOnly || c.provider == .ollama)
                    && (!c.chinaHosted || original?.chinaHosted == true)
                    && (!isDrafter || next.allowSameFamily || !others.contains(c.family))
            }.min { a, b in
                (a.provider == current.provider ? 0 : 1, abs(a.strength - current.strength)) < (b.provider == current.provider ? 0 : 1, abs(b.strength - current.strength))
            }
            guard let pick else { continue }
            var replacement = pick.makeSeat(lens: current.lens, perspective: current.perspective)
            replacement.id = current.id; replacement.effort = current.effort
            next = Self.replacing(current.id, with: replacement, in: next)
            if isDrafter { next = Self.followingSwap(from: current, to: replacement, in: next) }
            let why = reason.hasSuffix(".") ? String(reason.dropLast()) : reason
            lines.append("\(TableNames.display(current.model)) is unavailable (\(why)), so \(pick.displayName) takes its seat.")
        }
        return (next, lines)
    }

    // MARK: Same family

    /// The line the approval sheet shows for a same-family table.
    public static let sameFamilyApprovalLine = "Same-family table: less independent, lenses provide the variety."

    /// General lenses first (the benchmark's five), then the catalog; used when a drafter needs a lens.
    nonisolated static let defaultLensPool: [TableLens] = BenchLenses.all + TableLensCatalog.all

    /// The starting table's lenses first, then the defaults.
    var lensPool: [TableLens] {
        (TableLensCatalog.table(named: tableChoice).map { $0.lensIDs.compactMap(TableLensCatalog.lens(id:)) } ?? []) + Self.defaultLensPool
    }

    /// Keeps each drafter's lens when no earlier drafter has it; gives the others the first unused lens from `pool`.
    static func distinctLenses(_ drafters: [TableSeat], pool: [TableLens]) -> [TableSeat] {
        var used = Set<String>()
        let keep = drafters.map { seat in seat.lens.map { used.insert($0.id).inserted } ?? false }
        var out = drafters
        for i in out.indices where !keep[i] {
            guard let lens = pool.first(where: { !used.contains($0.id) }) else { continue }
            used.insert(lens.id); out[i].lens = lens
        }
        return out
    }

    /// On a same-family table every drafter needs its own lens; nil when that holds (or the switch is off).
    static func sameFamilyLensProblem(_ setup: TableSetup) -> String? {
        guard setup.allowSameFamily else { return nil }
        var seen: [String: Int] = [:]
        for (i, seat) in setup.drafters.enumerated() {
            guard let lens = seat.lens else { return "On a same-family table each drafter needs a lens. Pick one for chair \(i + 1)." }
            if let first = seen[lens.id] {
                return "Chairs \(first + 1) and \(i + 1) both use the \(lens.title) lens. On a same-family table each drafter needs a different lens."
            }
            seen[lens.id] = i
        }
        return nil
    }

    private func sameFamilyChanged() {
        guard !applyingInternalChange else { return }
        error = nil
        guard var next = setup else { invalidate(); return }
        next.allowSameFamily = sameFamily
        customized = true
        commit(Self.rebuiltRoles(next, lensPool: lensPool))
    }

    // MARK: Internals

    private func reader(_ library: RoundtableLibrary) -> TableRoundtableService {
        if let readService { return readService }
        let service = library.makeTableService(registry: nil, client: TableNoCallClient())
        readService = service
        return service
    }

    private func invalidate() { generation += 1; pendingPlan = nil }

    private func commit(_ next: TableSetup) {
        var next = next
        next.privateProject = privateProject ? true : nil
        setup = next
        invalidate()
        updatePreflight()
    }

    private func updatePreflight() {
        guard let setup, !registryModels.isEmpty else { preflight = nil; return }
        preflight = TablePreflight.estimate(setup: setup, registry: registryModels, monthSpentUSD: monthSpent, keyLimitRemainingUSD: keyLimitRemaining,
                                            euroRate: euroRate, contextBytes: codeContext?.byteCount ?? 0)
    }

    private func modeOrStakesChanged() {
        guard !applyingInternalChange else { return }
        invalidate()
        guard var next = setup else { return }
        if !customized, tierChoice == .auto, resolvedTier != next.tier { Task { await suggestTable() }; return }
        next.mode = mode; next.highStakes = highStakes
        commit(next)
    }
    private func tierChanged() {
        guard !applyingInternalChange else { return }
        if privateProject, tierChoice != .tier(.private) { tierChoice = .tier(.private); return }
        invalidate()
        if setup != nil { Task { await suggestTable() } }
    }
    private func projectChanged() {
        invalidate()
        if setup != nil, !customized, setup?.tier == .balanced { Task { await suggestTable() } }
    }
    private func privateChanged() {
        guard !applyingInternalChange else { return }
        if privateProject {
            tierBeforePrivate = tierChoice
            applyingInternalChange = true; tierChoice = .tier(.private); applyingInternalChange = false
        } else {
            applyingInternalChange = true; tierChoice = tierBeforePrivate == .tier(.private) ? .auto : tierBeforePrivate; applyingInternalChange = false
        }
        invalidate()
        if setup != nil { customized = false; Task { await suggestTable() } }
    }

    /// Replaces every definition of one seat id, so a seat that fills two roles stays a single definition.
    static func replacing(_ id: UUID, with seat: TableSeat, in setup: TableSetup) -> TableSetup {
        var next = setup
        func swap(_ list: [TableSeat]) -> [TableSeat] { list.map { $0.id == id ? seat : $0 } }
        next.drafters = swap(next.drafters); next.editorPool = swap(next.editorPool); next.auditorPool = swap(next.auditorPool)
        return next
    }

    /// After a lens pass over the drafters, copy each drafter's definition to the pool entries that share its id.
    static func sharingDefinitions(_ setup: TableSetup) -> TableSetup {
        var next = setup
        for drafter in setup.drafters { next = replacing(drafter.id, with: drafter, in: next) }
        return next
    }

    /// Keeps challenge rounds, the fixed-editor rule, the editor pool and the call limit consistent with the seats.
    static func rebuiltRoles(_ setup: TableSetup, lensPool: [TableLens] = defaultLensPool) -> TableSetup {
        var next = setup
        let n = next.drafters.count
        if next.allowSameFamily, n >= 2 {
            // As in the benchmark's three-lenses arm: distinct lenses give the variety, one fixed editor writes,
            // no challenge (the gavel needs independent families).
            next.drafters = distinctLenses(next.drafters, pool: lensPool)
            next = sharingDefinitions(next)
            next.fixedEditor = true; next.challengeRounds = 0; next.gavel = nil
            if next.editorPool.isEmpty, let strongest = next.drafters.max(by: { $0.strength < $1.strength }) {
                next.editorPool = [TableSeat(provider: strongest.provider, model: strongest.model, digest: strongest.digest,
                                             bytes: strongest.bytes, family: strongest.family, strength: strongest.strength)]
            }
        } else if n == 2 { next.fixedEditor = true; next.challengeRounds = 0; next.gavel = nil }
        else if n >= 3 {
            next.fixedEditor = false
            if next.challengeRounds == 0, next.tier == .balanced || next.tier == .deep { next.challengeRounds = next.tier == .deep ? 2 : 1 }
        }
        if let gavel = next.gavel, !next.drafters.contains(where: { $0.id == gavel }) { next.gavel = nil }
        if next.tier == .private, let first = next.drafters.first { next.editorPool = [first] }
        else if n >= 3, !next.allowSameFamily {
            // Every drafter could become the spine, so an editor from another family must exist for each.
            for drafter in next.drafters where !next.editorPool.contains(where: { $0.family != drafter.family }) {
                for candidate in next.drafters.sorted(by: { $0.strength > $1.strength }) where candidate.family != drafter.family {
                    next.editorPool.append(TableSeat(provider: candidate.provider, model: candidate.model, digest: candidate.digest,
                                                     bytes: candidate.bytes, family: candidate.family, strength: candidate.strength))
                    break
                }
            }
        }
        let worst = 2 * (n + n + next.challengeRounds * n + 1 + (next.auditorPool.isEmpty ? 0 : 1) + 1)
        if worst > next.limits.maxCalls { next.limits.maxCalls = min(48, worst) }
        return next
    }
}
