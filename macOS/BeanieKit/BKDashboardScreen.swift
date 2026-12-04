import SwiftUI
import BeanieKitCore

/// Workbench Dashboard (build plan S4, truth map "Dashboard"): counters, a queue of feed rows, an hour chart from saved
/// timestamps only, provider rows with stored facts only, and a log of saved failures and limits. Everything comes from
/// `BKActivityModel`; nothing is measured live and nothing absent is drawn. Opening a row only navigates.
struct BKDashboardScreen: View {
    @EnvironmentObject private var activity: BKActivityModel
    @Environment(\.bkOpenScreen) private var openScreen
    @Environment(\.bkOpenRoute) private var openRoute
    private var open: (ActivityRow.Target) -> Void { { openScreen($0.destination) } }
    @Environment(\.bkSizeClass) private var sizeClass
    private var openHarri: () -> Void { { openRoute(.harri) } }

    private var now: Date { Date() }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
            VStack(alignment: .leading, spacing: BKSpace.s20) {
                if activity.phase == .loading && activity.rows.isEmpty {
                    BKLoadingLine(text: "Reading saved work…").accessibilityIdentifier("bk.dashboard.loading")
                } else {
                    if !activity.snapshot.unreadable.isEmpty { unreadablePanel }
                    counters
                    HStack(alignment: .top, spacing: BKSpace.s20) {
                        VStack(alignment: .leading, spacing: BKSpace.s20) { queue; chart }
                            .frame(minWidth: 380, maxWidth: .infinity, alignment: .topLeading)
                        VStack(alignment: .leading, spacing: BKSpace.s20) { providers; worthKnowing }
                            .frame(width: sizeClass == .compact ? 280 : 340, alignment: .topLeading)
                    }
                }
            }
            .bkPageContent()
            .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("bk.dashboard")
    }

    // MARK: Header and counters

    private var header: some View {
        BKPageHeader(title: "Dashboard", subtitle: activity.readAt.map { "Saved records read \(BKFeedTime.text($0))" }) {
            Button("Refresh") { activity.reload() }.bkKey(.small).fixedSize()
                .accessibilityLabel("Refresh from saved records").accessibilityIdentifier("bk.dashboard.refresh")
        }
    }

    private var summary: ActivityFeed.Summary { ActivityFeed.summary(activity.rows, now: now) }

    private var counters: some View {
        let s = summary
        return HStack(alignment: .top, spacing: BKSpace.s26) {
            counter(value: s.needsYou, label: "Needs you", color: s.needsYou > 0 ? BKColor.state(.needsYou) : BKColor.mute,
                    note: s.needsYou > 0 ? "paused or waiting for your approval" : "nothing is waiting for you", id: "needs")
            counter(value: s.running, label: "Running", color: s.running > 0 ? BKColor.state(.running) : BKColor.mute,
                    note: runningNote, id: "running")
            counter(value: s.doneToday, label: "Done today", color: s.doneToday > 0 ? BKColor.state(.done) : BKColor.mute,
                    note: doneNote(s), short: doneShort(s), id: "done")
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Counters")
    }

    /// `short` is the visible note; the full `note` is the hover text and the accessibility label.
    private func counter(value: Int, label: String, color: Color, note: String, short: String? = nil, id: String) -> some View {
        VStack(alignment: .leading, spacing: BKSpace.s6) {
            BKSegmentCounter(value: value, label: label, color: color)
            Text(short ?? note).font(BKType.small).foregroundStyle(BKColor.ink2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 190, alignment: .leading)
        }
        .help(note)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(label): \(value). \(note).")
        .accessibilityIdentifier("bk.dashboard.counter.\(id)")
    }

    private var runningNote: String {
        let areas = Dictionary(grouping: activity.rows.filter { $0.status == .running }, by: { ActivityFeed.area($0.kind) })
        if areas.isEmpty { return "nothing is running" }
        return ["Roundtable", "Work", "Guardian"].compactMap { key in areas[key].map { "\($0.count) \(key)" } }.joined(separator: ", ")
    }
    private func doneShort(_ s: ActivityFeed.Summary) -> String {
        var parts: [String] = []
        parts.append(s.doneToday > 0 ? s.doneWords : "nothing finished yet")
        if s.failedToday > 0 { parts.append("\(s.failedToday) failed") }
        return parts.joined(separator: ", ")
    }
    private func doneNote(_ s: ActivityFeed.Summary) -> String {
        var parts: [String] = []
        parts.append(s.doneToday > 0 ? s.doneWords : "nothing finished yet")
        if s.failedToday > 0 { parts.append("\(s.failedToday) failed") }
        // Table runs record no finish time; they count by their session's last save today (owner's choice, 2026-11-30).
        if s.sessionSavedToday > 0 { parts.append("\(s.sessionSavedToday) Table \(s.sessionSavedToday == 1 ? "run is" : "runs are") counted by the session's last save") }
        return parts.joined(separator: ", ")
    }

    // MARK: Queue

    /// Needs you, running, today's failures, then a few waiting and finished rows. The full list is in Harri.
    private var queueRows: [ActivityRow] {
        let cal = Calendar.current
        let all = activity.rows
        let needs = all.filter { $0.status == .needsYou }, running = all.filter { $0.status == .running }
        // "Today" uses only a record's own time, like the counters: a Table run timed by its session's last save is listed in Harri.
        let today: (ActivityRow) -> Bool = { row in row.timeBasis != .sessionUpdated && (row.time.map { cal.isDate($0, inSameDayAs: now) } ?? false) }
        let failed = all.filter { $0.status == .failed && today($0) }
        let queued = Array(all.filter { $0.status == .queued }.prefix(3))
        let done = Array(all.filter { $0.status == .done && today($0) }.prefix(3))
        return Array((needs + running + failed + queued + done).prefix(8))
    }

    private var queue: some View {
        VStack(alignment: .leading, spacing: BKSpace.s10) {
            BKSectionLabel(text: "Queue")
            if activity.rows.isEmpty {
                BKStatePanel(signal: nil, headline: activity.noProject ? "No saved records yet" : "Nothing has happened in this project yet",
                             happened: activity.noProject
                                 ? "This shows the records saved in Earlier workspace, the one the project picker shows. There are none yet. Project tasks appear when you choose a project in the picker."
                                 : "Saved Roundtable runs, Work steps and Guardian copies show here once they exist.",
                             kept: "Nothing was changed and nothing is hidden.", next: "Start with a question in Roundtable.",
                             actionTitle: "Open Roundtable", action: { openScreen(.roundtable) })
                    .accessibilityIdentifier("bk.dashboard.empty")
            } else {
                let rows = queueRows
                VStack(spacing: BKSpace.s8) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if row.status == .needsYou { needsYouCard(row, primary: index == 0) } else {
                            BKFeedRow(row: row, open: open)
                            if index < rows.count - 1 && rows[index + 1].status != .needsYou { Rectangle().fill(BKColor.line).frame(height: 1) }
                        }
                    }
                }
                .accessibilityIdentifier("bk.dashboard.queue")
                if rows.isEmpty {
                    BKStatePanel(signal: nil, headline: "Nothing needs you or is running",
                                 happened: "Finished runs and earlier records are in the Harri feed.")
                }
                if activity.rows.count > rows.count {
                    HStack {
                        Text(rows.isEmpty ? "\(activity.rows.count) earlier saved records are in the Harri feed"
                                          : "Showing \(rows.count) of \(activity.rows.count) saved records").font(BKType.small).foregroundStyle(BKColor.mute)
                        Spacer()
                        Button("Open Harri feed", action: openHarri).bkKey(.small).fixedSize().accessibilityIdentifier("bk.dashboard.openFeed")
                    }
                }
            }
        }
    }

    /// The needs-you card is a decision surface, so it is notched (spec section 3).
    private func needsYouCard(_ row: ActivityRow, primary: Bool) -> some View { BKNeedsYouCard(row: row, primary: primary, open: open) }

    // MARK: Hour chart

    private var chart: some View {
        let result = ActivityFeed.hourBuckets(activity.rows, now: now)
        return BKHourChart(buckets: result.buckets, hasSessionTimes: result.hasSessionTimes, now: now)
    }

    // MARK: Providers and log

    private var providers: some View {
        VStack(alignment: .leading, spacing: BKSpace.s10) {
            BKSectionLabel(text: "Providers")
            VStack(spacing: 0) {
                ForEach(activity.providers) { item in
                    HStack(alignment: .top, spacing: BKSpace.s10) {
                        BKLED(signal: item.signal).padding(.top, 2)
                        VStack(alignment: .leading, spacing: BKSpace.s2) {
                            Text(item.name).font(BKType.medium(BKSize.body)).foregroundStyle(BKColor.ink)
                            Text(item.detail).font(BKType.small).foregroundStyle(BKColor.ink2).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: BKSpace.s8)
                        Text(item.limitReached ? "remembered limit" : "no live gauge").font(BKType.small).foregroundStyle(BKColor.mute).multilineTextAlignment(.trailing)
                    }
                    .padding(.vertical, BKSpace.s8)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(item.name): \(item.detail). \(item.words ?? item.signal.words). No live gauge.")
                    if item.id != activity.providers.last?.id { Rectangle().fill(BKColor.line).frame(height: 1) }
                }
                if activity.providers.isEmpty { Text("No provider has been checked yet.").font(BKType.small).foregroundStyle(BKColor.ink2) }
            }
            Text("Found on this Mac, remembered from a saved limit, or a call in a run this app is driving. No provider is probed.").font(BKType.small).foregroundStyle(BKColor.mute).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Providers: found on this Mac, remembered limits and live runs").accessibilityIdentifier("bk.dashboard.providers")
    }

    private var worthKnowing: some View {
        let entries = Array(activity.snapshot.log.prefix(6))
        return VStack(alignment: .leading, spacing: BKSpace.s10) {
            BKSectionLabel(text: "Worth knowing")
            BKInset {
                VStack(alignment: .leading, spacing: BKSpace.s8) {
                    if entries.isEmpty {
                        Text("No saved failures or limits.").font(BKType.small).foregroundStyle(BKColor.ink2)
                    }
                    ForEach(entries) { entry in
                        HStack(alignment: .top, spacing: BKSpace.s8) {
                            Text(BKFeedTime.text(entry.time)).font(BKType.mono(BKSize.label)).foregroundStyle(BKColor.mute).fixedSize()
                            BKLED(signal: entry.signal).padding(.top, 1)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(entry.text).font(BKType.mono(BKSize.label)).foregroundStyle(BKColor.ink).fixedSize(horizontal: false, vertical: true)
                                if entry.basis == .sessionUpdated { Text("session last saved").font(BKType.small).foregroundStyle(BKColor.mute) }
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(entry.signal.words), \(BKFeedTime.text(entry.time))\(entry.basis == .sessionUpdated ? ", session last saved" : ""): \(entry.text)")
                    }
                    if activity.snapshot.log.count > entries.count {
                        Text("\(activity.snapshot.log.count - entries.count) more are in the Harri feed.").font(BKType.small).foregroundStyle(BKColor.mute)
                    }
                }
                .padding(BKSpace.s12).frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityIdentifier("bk.dashboard.log")
        }
    }

    // MARK: States

    private var unreadablePanel: some View {
        BKStatePanel(signal: .failed, headline: "Some saved records could not be read",
                     happened: activity.snapshot.unreadable.joined(separator: " "),
                     kept: "Nothing was changed or deleted.", next: activity.unreadableNext)
            .accessibilityIdentifier("bk.dashboard.unreadable")
    }
}

/// Hour chart (spec section 5): one block per saved record placed at its saved time today. Records without a saved time are left out.
struct BKHourChart: View {
    let buckets: [ActivityFeed.HourBucket]
    let hasSessionTimes: Bool
    let now: Date
    private static let maxBlocks = 5

    private var range: ClosedRange<Int> {
        let current = Calendar.current.component(.hour, from: now)
        let first = buckets.first { $0.total > 0 }?.hour ?? current
        return min(first, max(0, current - 5))...current
    }

    var body: some View {
        VStack(alignment: .leading, spacing: BKSpace.s10) {
            BKSectionLabel(text: "Today by hour")
            HStack(alignment: .bottom, spacing: BKSpace.s4) {
                ForEach(Array(range), id: \.self) { hour in column(buckets[hour], current: hour == Calendar.current.component(.hour, from: now)) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if buckets.allSatisfy({ $0.total == 0 }) {
                Text("No saved record has a time today.").font(BKType.small).foregroundStyle(BKColor.ink2)
            } else {
                Text(legend).font(BKType.small).foregroundStyle(BKColor.mute)
            }
            if hasSessionTimes {
                Text("Table runs have no saved time of their own: they sit at the hour their session was last saved.").font(BKType.small).foregroundStyle(BKColor.mute).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(summary).accessibilityIdentifier("bk.dashboard.hourChart")
    }

    /// Only the kinds that have a drawn block in the visible hours.
    private var legend: String {
        let drawn = range.map { buckets[$0] }
        var kinds = ["✓ finished", "× failed"]
        if drawn.contains(where: { $0.running > 0 }) { kinds.append("■ running") }
        kinds.append("! needs you")
        return "One block per record: " + kinds.joined(separator: ", ") + "."
    }

    private func blocks(_ b: ActivityFeed.HourBucket) -> [(WorkbenchSignal, String)] {
        var out: [(WorkbenchSignal, String)] = []
        out += Array(repeating: (.needsYou, "!"), count: b.needsYou)
        out += Array(repeating: (.running, "■"), count: b.running)
        out += Array(repeating: (.failed, "×"), count: b.failed)
        out += Array(repeating: (.done, "✓"), count: b.done)
        return out
    }

    private func column(_ b: ActivityFeed.HourBucket, current: Bool) -> some View {
        let all = blocks(b), shown = Array(all.prefix(Self.maxBlocks))
        return VStack(spacing: BKSpace.s2) {
            Spacer(minLength: 0)
            // Faint empty slots, so a quiet hour still reads as part of the chart.
            ForEach(0..<(Self.maxBlocks - shown.count), id: \.self) { _ in
                Rectangle().strokeBorder(BKColor.line, lineWidth: 1).frame(height: 16)
            }
            if all.count > shown.count { Text("+\(all.count - shown.count)").font(BKType.mono(BKSize.label)).foregroundStyle(BKColor.ink2) }
            ForEach(Array(shown.enumerated()), id: \.offset) { _, block in
                Rectangle().fill(BKColor.state(block.0)).frame(height: 16)
                    .overlay { Text(block.1).font(BKType.monoMedium(BKSize.label)).foregroundStyle(BKColor.ground) }
            }
            Rectangle().fill(current ? BKColor.ink : BKColor.line).frame(height: 2)
            Text(String(format: "%02d", b.hour)).font(BKType.mono(BKSize.label)).foregroundStyle(current ? BKColor.ink : BKColor.mute)
        }
        .frame(maxWidth: 40).frame(minHeight: 100, alignment: .bottom)
    }

    private var summary: String {
        let parts = buckets.filter { $0.total > 0 }.map { b -> String in
            var items: [String] = []
            if b.needsYou > 0 { items.append("\(b.needsYou) needs you") }
            if b.running > 0 { items.append("\(b.running) running") }
            if b.failed > 0 { items.append("\(b.failed) failed") }
            if b.done > 0 { items.append("\(b.done) finished") }
            return String(format: "%02d:00, ", b.hour) + items.joined(separator: ", ")
        }
        let caveat = hasSessionTimes ? " Table runs sit at the hour their session was last saved, not when the run happened." : ""
        return "Today by hour, one block per record that finished, failed, is running or needs you." + caveat + " " + (parts.isEmpty ? "No saved record has a time today." : parts.joined(separator: ". ") + ".")
    }
}
