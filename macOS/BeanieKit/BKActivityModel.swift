import SwiftUI
import Combine
import BeanieKitCore

/// Holds the derived activity feed for the Workbench (rail card, Harri tab, Dashboard). It only reads: saved records
/// through `ActivityFeed.load`, live flags from the libraries the app already has. It never starts, approves, restores
/// or saves anything, and it makes no model call, Keychain read or network call.
@MainActor final class BKActivityModel: ObservableObject {
    enum Phase { case loading, ready }
    @Published private(set) var phase = Phase.loading
    @Published private(set) var snapshot = ActivityFeed.Snapshot()
    /// The Dashboard's provider rows: the same items as the status line (CLI found, remembered limit, live call).
    @Published private(set) var providers: [BKStatusLine.Item] = []
    /// When the saved records were last read, for the "read at" text.
    @Published private(set) var readAt: Date?
    /// True when the project selection has been loaded and there is no project (first launch, or earlier workspace only).
    @Published private(set) var noProject = false

    private weak var settings: WorkspaceSettings?
    private var scope = ""
    private var subscriptions: [AnyCancellable] = []
    private var pendingReload: Task<Void, Never>?
    private var loading: Task<Void, Never>?

    var rows: [ActivityRow] { snapshot.rows }
    /// What to do next when some saved records could not be read.
    var unreadableNext: String {
        snapshot.rows.isEmpty ? "Choose a workspace folder in Settings, then try Refresh." : "Other records still show. Try Refresh; if it stays, the file may need a look in Guardian."
    }
    var harriLine: String { phase == .loading && snapshot.rows.isEmpty ? "reading saved work" : ActivityFeed.harriLine(rows) }
    /// The LED the rail card shows: needs you, then running; nothing otherwise.
    var cardSignal: WorkbenchSignal? {
        if rows.contains(where: { $0.status == .needsYou }) { return .needsYou }
        if rows.contains(where: { $0.status == .running }) { return .running }
        return nil
    }

    /// Called whenever the project scope changes: re-points the live subscriptions and reads again.
    func configure(settings: WorkspaceSettings) {
        guard self.settings !== settings || scope != settings.projectScopeKey else { return }
        self.settings = settings; scope = settings.projectScopeKey
        phase = .loading; snapshot = ActivityFeed.Snapshot()
        subscriptions.removeAll()
        let library = settings.roundtableLibrary()
        var publishers: [ObservableObjectPublisher] = [library.objectWillChange, library.table.objectWillChange,
                                                         settings.guardianLab().objectWillChange, settings.guardianPlans().objectWillChange]
        if let multi = settings.multiFileWorker() { publishers.append(multi.objectWillChange) }
        for publisher in publishers {
            publisher.sink { [weak self] _ in Task { @MainActor in self?.scheduleReload() } }.store(in: &subscriptions)
        }
        reload()
    }

    /// Live changes are folded into one read a second later, so a running table that saves at every call does not read the disk each time.
    /// A throttle, not a debounce: the first change starts a one-second timer, later changes inside it are folded in,
    /// and the read happens when it ends. A steady stream of changes still reads once a second.
    private func scheduleReload() {
        guard pendingReload == nil else { return }
        pendingReload = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.pendingReload = nil
            self?.reload()
        }
    }

    func liveSignals() -> ActivityFeed.LiveSignals {
        guard let settings else { return ActivityFeed.LiveSignals() }
        let library = settings.roundtableLibrary(), table = library.table
        var pending: [ActivityFeed.PendingRequest] = []
        if library.pendingLivePlan != nil {
            pending.append(.init(id: "roundtable-approval", title: "Approve this Roundtable run", detail: "Roundtable · waiting for your approval of the exact team and limits", target: .roundtable))
        }
        if let plan = table.pendingPlan {
            pending.append(.init(id: "table-approval", title: plan.question, detail: "Table · waiting for your approval of the exact run", target: .table))
        }
        let multi = settings.multiFileWorker()
        if multi?.pending != nil {
            pending.append(.init(id: "work-approval", title: "Approve this Work request", detail: "Work · waiting for your approval", target: .work))
        }
        // A Classic live run's providers come from its reviewed plan, carried in `liveProgress` (Claude and Codex without a team).
        var classicProviders: Set<TableProvider> = [], classicCalling: Set<TableProvider> = []
        if library.liveRunning, let progress = library.liveProgress {
            classicProviders = progress.team.map { Set($0.members.compactMap { TableProvider(rawValue: $0.model.provider.rawValue) }) } ?? [.claude, .codex]
            classicCalling = Set(progress.turns.filter { $0.state == "running" }.compactMap { TableProvider(rawValue: $0.provider) })
        }
        return ActivityFeed.LiveSignals(classicRunning: library.liveRunning, classicTitle: library.draft.title, tableRun: table.run,
                                        tableRunning: library.tableRunning, workRunning: multi?.busy == true,
                                        guardianRunning: settings.guardianLab().workPending || settings.guardianPlans().workPending,
                                        pendingRequests: pending, classicProviders: classicProviders, classicCalling: classicCalling)
    }

    /// The status line's items: on-disk CLI checks and the stored limit, plus the live runs this app is driving.
    /// Read from the live flags each time the shell draws; nothing is probed.
    func statusItems() -> [BKStatusLine.Item] {
        BKProviderStatus.items(live: ActivityFeed.liveProviders(liveSignals()))
    }

    func reload() {
        guard let settings else { return }
        loading?.cancel()
        guard !settings.root.isEmpty else {
            providers = BKProviderStatus.items(live: ActivityFeed.liveProviders(liveSignals()))
            snapshot = ActivityFeed.Snapshot(unreadable: ["No workspace folder is set, so no saved records could be read."])
            readAt = Date(); phase = .ready
            return
        }
        let root = URL(fileURLWithPath: settings.root), project = settings.currentProject
        let live = liveSignals(), expected = scope
        providers = BKProviderStatus.items(live: ActivityFeed.liveProviders(live))
        noProject = settings.projectCatalogLoaded && project == nil
        loading = Task { [weak self] in
            let store = RoundtableStore(root: root, projectID: project?.id)
            let result = await ActivityFeed.load(store: store, guardianStore: RoundtableStore(root: root), profileID: project?.profile.id,
                                                 live: live, quota: TableQuotaStore.shared)
            guard !Task.isCancelled, let self, self.scope == expected else { return }
            // A read after a loaded one is compared for notices; the first read after a switch is only a baseline.
            let previous = self.phase == .ready ? self.snapshot.rows : nil
            BKNotices.post(ActivityNotifier.notices(previous: previous, current: result.rows, enabled: NotificationKind.enabled()))
            self.snapshot = result; self.readAt = Date(); self.phase = .ready
        }
    }
}

/// Time words for a row or log entry: "14:02" today, "24 Nov, 14:02" otherwise. Never a guess when there is no time.
enum BKFeedTime {
    static func text(_ date: Date, now: Date = Date()) -> String {
        if Calendar.current.isDate(date, inSameDayAs: now) {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm"; return f.string(from: date)
        }
        return TableFailureText.dateText(date)
    }
}

extension ActivityRow.Target {
    /// The existing screen a feed row opens.
    var destination: Destination {
        switch self {
        case .roundtable: return .roundtable
        case .table: return .table
        case .work: return .agents
        case .guardian: return .guardian
        }
    }
    var title: String {
        switch self {
        case .roundtable: return "Roundtable"
        case .table: return "Table"
        case .work: return "Work"
        case .guardian: return "Guardian"
        }
    }
}

/// One feed row, shared by the Dashboard queue and the Harri feed: LED shape and words, title, detail, time with its source,
/// and an Open key that only navigates to the existing screen.
struct BKFeedRow: View {
    let row: ActivityRow
    let open: (ActivityRow.Target) -> Void
    var showsKey = true
    @Environment(\.bkSizeClass) private var sizeClass

    var body: some View {
        HStack(alignment: .top, spacing: BKSpace.s10) {
            BKLED(signal: row.signal, since: row.status == .needsYou ? row.time : nil).padding(.top, 2)
            VStack(alignment: .leading, spacing: BKSpace.s2) {
                Text(row.title).font(BKType.medium(BKSize.body)).foregroundStyle(BKColor.ink).lineLimit(1).truncationMode(.tail).help(row.title)
                Text(row.detail).font(BKType.small).foregroundStyle(BKColor.ink2).lineLimit(2).truncationMode(.tail).help(row.detail)
                // At the narrow size the time column goes, so the time moves under the detail: rows stay distinguishable.
                if let time = row.time, sizeClass == .compact {
                    Text(BKFeedTime.text(time) + (row.timeNote.map { " · " + $0 } ?? "")).font(BKType.mono(BKSize.label)).foregroundStyle(BKColor.mute).lineLimit(1)
                }
            }
            Spacer(minLength: BKSpace.s8)
            if let time = row.time, sizeClass != .compact {
                VStack(alignment: .trailing, spacing: BKSpace.s2) {
                    Text(BKFeedTime.text(time)).font(BKType.mono(BKSize.label)).foregroundStyle(BKColor.ink2)
                    if let note = row.timeNote { Text(note).font(BKType.mono(BKSize.label)).foregroundStyle(BKColor.mute).lineLimit(1) }
                }.fixedSize()
            }
            if showsKey {
                Button("Open") { open(row.target) }.bkKey(.small).fixedSize()
                    .accessibilityLabel("Open \(row.target.title): \(row.title)").accessibilityIdentifier("bk.feed.open." + row.id)
            }
        }
        .padding(.vertical, BKSpace.s8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    /// Names the state in words, never by colour or shape alone.
    private var label: String {
        var text = "\(row.signal.words): \(row.title). \(row.detail)."
        if let time = row.time { text += " " + BKFeedTime.text(time) + (row.timeNote.map { ", " + $0 } ?? "") + "." }
        return text
    }
}

/// The needs-you card, notched because it is a decision surface (spec section 3). Used by the Dashboard queue and the
/// Harri feed. Opening only navigates; nothing is approved, resumed or restored from here.
struct BKNeedsYouCard: View {
    let row: ActivityRow
    let primary: Bool
    let open: (ActivityRow.Target) -> Void

    var body: some View {
        BKNotchedPanel(signal: .needsYou, title: row.title) {
            Text(row.detail).font(BKType.small).foregroundStyle(BKColor.ink2).fixedSize(horizontal: false, vertical: true)
            if row.kind == .tableRun, row.timeBasis == .recorded, let time = row.time {
                Text("Paused at \(BKFeedTime.text(time)) (saved with the run).").font(BKType.small).foregroundStyle(BKColor.mute)
            }
            HStack {
                Button("Open \(row.target.title)") { open(row.target) }
                    .bkKey(primary ? .primary : .secondary)
                    .accessibilityLabel("Open \(row.target.title) to answer: \(row.title)")
                    .accessibilityIdentifier("bk.feed.open." + row.id)
                Text("Opens the screen. Nothing is approved from here.").font(BKType.small).foregroundStyle(BKColor.mute)
            }
        }
        .accessibilityElement(children: .contain)
    }
}
