import SwiftUI
import BeanieKitCore

// The Roundtable "Table" view's stage bar, seat tiles and table (bk2 S5, design spec sections 3, 5, 6).
// Everything shown comes from `TableController` and the derivations in `RoundtableBoard.swift`.

// MARK: - Stage bar: the engine's nine stages

/// One segment per real engine stage. Only a stage that is working right now marches (4 steps, only while
/// Screen effects allow it); a skipped stage says so in words and is drawn as an open outline.
struct BKRoundtableStageBar: View {
    let rows: [RoundtableStageRow]
    @Environment(\.bkScreenEffects) private var effects
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Clear space after each label, on top of the bar's own column spacing (DEFERRED 23, 980 pt wide).
    static let labelGap = BKSpace.s6

    var body: some View {
        // Full names when they fit; four-letter labels in a narrow window; then tail truncation. Every label keeps a
        // spacing step of clear space before the next stage's column, so labels never sit flush or overlap.
        ViewThatFits(in: .horizontal) {
            bar(short: false, fixed: true)
            bar(short: true, fixed: true)
            bar(short: true, fixed: false)
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Run stages, nine in the engine's order")
        .accessibilityIdentifier("table.stages")
    }

    private func bar(short: Bool, fixed: Bool) -> some View {
        HStack(alignment: .top, spacing: BKSpace.s4) {
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 5) {
                    segment(row.status).frame(height: 6)
                    label(row, short: short, fixed: fixed)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(helpText(row))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(row.title): \(words(row.status))")
                .accessibilityIdentifier("table.stage.\(row.stage.rawValue)")
            }
        }
    }

    @ViewBuilder private func label(_ row: RoundtableStageRow, short: Bool, fixed: Bool) -> some View {
        let text = Text(prefix(row.status) + " " + (short ? RoundtableStageRow.shortTitle(row.stage) : row.title.uppercased()))
            .font(BKType.mono(BKSize.label)).tracking(0).foregroundStyle(textColor(row.status)).lineLimit(1)
        if fixed { text.fixedSize(horizontal: true, vertical: false).padding(.trailing, Self.labelGap) }
        else { text.truncationMode(.tail).padding(.trailing, Self.labelGap).frame(minWidth: 0, maxWidth: .infinity, alignment: .leading) }
    }

    @ViewBuilder private func segment(_ status: TableStageStatus) -> some View {
        switch status {
        case .active:
            if effects.effective(reduceMotion: reduceMotion).calmEffects {
                TimelineView(.periodic(from: .now, by: 0.2)) { context in
                    BKRoundtableMarch(phase: Int(context.date.timeIntervalSinceReferenceDate / 0.2) % 4)
                }
            } else {
                Rectangle().fill(BKColor.state(.roundtable))
            }
        case .done: Rectangle().fill(BKColor.state(.done))
        case .failed: Rectangle().fill(BKColor.state(.failed))
        case .skipped: Rectangle().strokeBorder(BKColor.line, lineWidth: 1)
        case .pending: Rectangle().fill(BKColor.line)
        }
    }
    private func prefix(_ status: TableStageStatus) -> String {
        switch status {
        case .done: return "✓"; case .active: return "■"; case .failed: return "×"; case .skipped: return "–"; case .pending: return "·"
        }
    }
    private func words(_ status: TableStageStatus) -> String {
        switch status {
        case .done: return "done"; case .active: return "working now"; case .failed: return "stopped"; case .pending: return "not started"
        case .skipped(let why): return "skipped, " + why
        }
    }
    private func helpText(_ row: RoundtableStageRow) -> String { row.title + ": " + words(row.status) }
    private func textColor(_ status: TableStageStatus) -> Color {
        switch status {
        case .done: return BKColor.ink2
        case .active: return BKColor.state(.roundtable)
        case .failed: return BKColor.state(.failed)
        case .skipped, .pending: return BKColor.mute
        }
    }
}

/// The marching checker of a working stage, in Roundtable coral, drawn in whole points.
private struct BKRoundtableMarch: View {
    let phase: Int
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(BKColor.state(.roundtable)))
            var x = CGFloat(phase) - 4
            while x < size.width {
                for row in 0..<Int(size.height / 2) {
                    let offset: CGFloat = row % 2 == 0 ? 0 : 2
                    context.fill(Path(CGRect(x: x + offset, y: CGFloat(row) * 2, width: 2, height: 2)), with: .color(.white.opacity(0.33)), style: FillStyle(antialiased: false))
                }
                x += 4
            }
        }.accessibilityHidden(true)
    }
}

// MARK: - Seat tile

private extension RoundtableSeatReadout.State {
    var signal: WorkbenchSignal {
        switch self {
        case .empty: return .off
        case .ready: return .ok
        case .waiting: return .queued
        case .working: return .running
        case .failed: return .failed
        case .done: return .done
        case .notReached, .stopped: return .off
        case .notYet: return .queued
        }
    }
}

/// How big the board draws: `.large` in regular and narrow windows, `.compact` under 1000 pt.
enum BKBoardScale {
    case compact, large
    /// Pixel size of the chair sprite (14 × 12 cells).
    var chairCell: CGFloat { self == .large ? 6 : 4 }
    var tableWidth: CGFloat { self == .large ? 540 : 400 }
    var headline: Font { self == .large ? BKType.pixelLarge : BKType.pixelSmall }
}

/// A seat: a pixel chair (a plus when empty, a glow while working, a cross when failed, provider badges), the model,
/// role, state and the cost of its own calls. Click opens the same model and lens list as before (`TableSeatPopover`);
/// the gavel sits on its drafter's chair and can be dragged to another drafter.
struct BKSeatTile: View {
    @ObservedObject var table: TableController
    let chair: Int
    let above: Bool
    var scale: BKBoardScale = .compact
    @State private var open = false
    @State private var hover = false
    @FocusState private var focused: Bool

    private var role: TableChairRole { table.chairRole(chair) }
    /// The run these tiles describe: the live run, an older run being read, or the newest run while the table is still
    /// the one it ran with. Once a seat is changed after a run, the tile describes the table being edited, so a new
    /// model never inherits the old model's "done" or cost (a drafter swap keeps the seat id).
    private var run: TableRun? {
        guard let run = table.run else { return nil }
        if table.isRunning || table.viewingOlderRun { return run }
        guard let setup = table.setup else { return run }
        return setup == run.setup ? run : nil
    }
    /// The editor and auditor the shown run used, also after it ended; `displaySeat` resolves them only while running.
    private var stored: TableSeat? { RoundtableSeatResolver.storedSeat(role: role, run: run) }
    private var seat: TableSeat? { stored ?? table.displaySeat(chair: chair) }
    private var activity: (working: Bool, failed: Bool) {
        if let stored, !table.isRunning, let run = run {
            return (false, RoundtableSeatResolver.failed(role: role, seat: stored.id, run: run))
        }
        return table.chairActivity(chair)
    }
    private var state: RoundtableSeatReadout.State {
        RoundtableSeatReadout.state(seat: seat?.id, run: run, working: activity.working, failed: activity.failed, live: table.isRunning)
    }
    private var letter: String { String(UnicodeScalar(UInt8(65 + chair))) }
    private var roleLine: String {
        guard let seat else { return "Chair \(chair + 1)" }
        var parts: [String] = []
        switch role {
        case .drafter: parts.append("Drafter \(letter)")
        case .editor: parts.append("Editor"); case .auditor: parts.append("Auditor")
        }
        parts.append(TableNames.kind(seat.provider))
        if let lens = seat.lens { parts.append(lens.title) }
        return parts.joined(separator: " · ")
    }
    private var modelName: String {
        guard let seat else { return "Add a seat" }
        if case .editor = role, stored == nil, table.editorRuleText != nil, !table.isRunning, let pool = table.setup?.editorPool, pool.count > 1 {
            // The engine picks the editor from this pool after the drafts; naming all of them read as three editors.
            return "Chosen after the drafts"
        }
        return TableNames.display(seat.model)
    }
    private var stateLine: String {
        var line = RoundtableSeatReadout.words(state)
        if run != nil, let cost = RoundtableSeatReadout.costUSD(seat: seat?.id, run: run), cost > 0 {
            line += " · " + TableMoney.text(usd: cost, rate: table.euroRate)
        }
        return line
    }
    private var holdsGavel: Bool {
        if case .drafter = role, let seat { return table.gavelSeat == seat.id }
        return false
    }
    private var label: String {
        var text: String
        if let stored {
            var parts = ["Chair \(chair + 1)", TableNames.display(stored.model), role.title, TableNames.kind(stored.provider)]
            if let lens = stored.lens { parts.insert("\(lens.title) lens", at: 2) }
            text = parts.joined(separator: ", ")
        } else { text = table.chairLabel(chair) }
        // The label says what the tile says: a call cut off by the owner's Cancel is "stopped by you", not "failed".
        if state == .stopped { text = text.replacingOccurrences(of: ", failed", with: "") + ", stopped by you" }
        else if stored != nil, state == .failed { text += ", failed" }
        if [.done, .notReached, .notYet, .waiting].contains(state) { text += ", " + RoundtableSeatReadout.words(state) }
        if let cost = RoundtableSeatReadout.costUSD(seat: seat?.id, run: run), cost > 0 { text += ", cost " + TableMoney.text(usd: cost, rate: table.euroRate) }
        return text
    }

    private var texts: some View {
        VStack(spacing: 2) {
            HStack(spacing: BKSpace.s6) {
                BKLED(signal: state.signal)
                Text(modelName).font(BKType.bold(BKSize.body)).foregroundStyle(seat == nil ? BKColor.ink2 : BKColor.ink).lineLimit(1).truncationMode(.tail)
                if let seat { BadgeRow(badges: table.badges(seat)) }
            }
            // An empty seat shows one line ("Add a seat"); its chair number and state stay in the accessibility label.
            if seat != nil {
                Text(roleLine + (holdsGavel ? " · gavel" : "")).font(BKType.small).foregroundStyle(BKColor.ink2).lineLimit(1).truncationMode(.tail)
                Text(stateLine).font(BKType.small).foregroundStyle(state == .failed ? BKColor.state(.failed) : state == .working ? BKColor.state(.running) : BKColor.ink2)
                    .lineLimit(1).truncationMode(.tail)
            }
        }.frame(maxWidth: .infinity)
    }

    private var accent: Color {
        switch role {
        case .drafter: return BKColor.state(.roundtable)
        case .editor: return BKColor.state(.done)
        case .auditor: return BKColor.state(.running)
        }
    }
    private var box: some View {
        let cell = scale.chairCell
        return ZStack {
            PixelSpriteView(sprite: seat == nil ? TableSprites.emptyChair : TableSprites.chair(accent: accent), cell: cell)
                // A working seat gets a steady outline in the running colour, hugging the chair (spec: no glow; the LED blinks).
                .overlay { if state == .working { Rectangle().strokeBorder(BKColor.state(.running), lineWidth: 2).padding(-BKSpace.s4) } }
            if seat == nil { PixelSpriteView(sprite: TableSprites.plus, cell: cell * 0.75).offset(y: -cell) }
            else { Text(letter).font(BKType.pixelSmall).foregroundStyle(BKColor.ground).offset(y: -cell * 2) }
            if state == .failed { PixelSpriteView(sprite: TableSprites.cross, cell: cell) }
        }
        .padding(.bottom, 3)
    }
    private var gavel: some View {
        PixelSpriteView(sprite: TableSprites.gavel, cell: scale == .large ? 4 : 3)
            .padding(3)
            .background(BKColor.ground.opacity(0.7))
            .draggable(seat?.id.uuidString ?? "")
            .help(table.gavelIsAutomatic ? "Gavel: challenge seat, chosen automatically. Drag it to another chair to move it."
                                          : "Gavel: challenge seat. Drag it to another chair to move it.")
            .accessibilityLabel(table.gavelIsAutomatic ? "Gavel, chosen automatically for chair \(chair + 1)" : "Gavel, held by chair \(chair + 1)")
            .accessibilityIdentifier("table.gavel")
    }

    var body: some View {
        // The gavel sits beside its drafter's chair (outside the seat button, so it stays its own draggable element).
        let cell = scale.chairCell
        ZStack(alignment: above ? .bottom : .top) {
            seatButton
            if holdsGavel { gavel.offset(x: cell * 7 + BKSpace.s16, y: above ? -BKSpace.s8 : BKSpace.s8) }
        }
        .dropDestination(for: String.self) { items, _ in
            guard case .drafter = role, let seat, !table.isRunning, items.first.flatMap({ UUID(uuidString: $0) }) != nil else { return false }
            table.moveGavel(to: seat.id); return true
        }
    }

    private var seatButton: some View {
        Button { if !table.isRunning { open = true } } label: {
            VStack(spacing: BKSpace.s6) {
                if above { texts; box } else { box; texts }
            }
            .padding(BKSpace.s4)
            .background(hover && !table.isRunning ? BKColor.surface : Color.clear)
            .contentShape(Rectangle())
            .bkFocusRing(focused)
        }
        .buttonStyle(.plain).focusEffectDisabled().focused($focused).onHover { hover = $0 }
        // Not `.disabled`: a disabled seat is drawn dimmed. While a run goes the seat keeps full contrast and only ignores clicks.
        .allowsHitTesting(!table.isRunning)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label).accessibilityAddTraits(.isButton)
        .accessibilityHint(table.isRunning ? "Seats are locked while a run is going" : (seat == nil ? "Opens the model list" : "Opens the model and lens list"))
        .accessibilityAction(named: "Give gavel to this seat") { if let seat { table.moveGavel(to: seat.id) } }
        .accessibilityIdentifier("table.chair.\(chair)")
        .help(table.editorRuleText.flatMap { role == .editor ? $0 : nil } ?? "")
        .popover(isPresented: $open, arrowEdge: above ? .bottom : .top) { TableSeatPopover(table: table, chair: chair, close: { open = false }) }
        .contextMenu {
            Button("Choose model and lens…") { if !table.isRunning { open = true } }
            if case .drafter = role, seat != nil, (table.setup?.challengeRounds ?? 0) > 0 {
                Button("Give gavel to this seat") { if let seat { table.moveGavel(to: seat.id) } }
            }
            if seat != nil { Button("Clear this seat", role: .destructive) { table.clearSeat(chair: chair) } }
        }
    }
}

// MARK: - The table and its screen

/// Wood colours from the reference render (`v5-Roundtable.html`): the only place they are used.
private enum BKWood {
    static let top = Color(.sRGB, red: 0x4A / 255, green: 0x3A / 255, blue: 0x2A / 255, opacity: 1)
    static let rimLight = Color(.sRGB, red: 0x5E / 255, green: 0x4A / 255, blue: 0x33 / 255, opacity: 1)
    static let rimDark = Color(.sRGB, red: 0x3E / 255, green: 0x2F / 255, blue: 0x21 / 255, opacity: 1)
    static let shadow = Color(.sRGB, red: 0x24 / 255, green: 0x1B / 255, blue: 0x13 / 255, opacity: 1)
}

/// Six seats around the table (chairs 1 to 4 are drafters, 5 the editor, 6 the auditor) and the table screen.
/// The screen names the stage that is working; a challenge round counter shows only while the run holds challenge rounds.
struct BKRoundtableBoard: View {
    @ObservedObject var table: TableController
    let rows: [RoundtableStageRow]
    var scale: BKBoardScale = .compact

    private var headline: String { RoundtableScreenText.headline(run: table.run, live: table.isRunning, rows: rows) }
    private var counter: String? { RoundtableScreenText.challengeCounter(run: table.run) }
    private var finishedCalls: Int { table.run?.calls.filter { $0.state == .succeeded }.count ?? 0 }
    private var tableTitle: String {
        guard let setup = table.setup else { return "Suggest a table to seat models" }
        return "\(setup.tier.rawValue.capitalized) table · \(setup.mode.rawValue.capitalized)"
    }

    var body: some View {
        VStack(spacing: BKSpace.s10) {
            HStack(alignment: .bottom, spacing: BKSpace.s8) { ForEach(0..<3, id: \.self) { BKSeatTile(table: table, chair: $0, above: true, scale: scale) } }
            tableTop
            HStack(alignment: .top, spacing: BKSpace.s8) { ForEach(3..<6, id: \.self) { BKSeatTile(table: table, chair: $0, above: false, scale: scale) } }
            if table.run == nil, let rule = table.editorRuleText {
                Text(rule).font(BKType.small).foregroundStyle(BKColor.ink2).multilineTextAlignment(.center)
                    .frame(maxWidth: 520).accessibilityIdentifier("table.editorRule")
            }
        }
        .padding(.vertical, scale == .large ? BKSpace.s20 : BKSpace.s12)
        .frame(maxWidth: .infinity)
        .background(BKColor.surface)
        .overlay { Rectangle().strokeBorder(BKColor.line, lineWidth: 1) }
        .accessibilityElement(children: .contain).accessibilityLabel("The table, six seats")
    }

    private var tableTop: some View {
        VStack(spacing: BKSpace.s8) {
            ZStack {
                VStack(spacing: BKSpace.s8) {
                    Text(headline).font(scale.headline).tracking(1).foregroundStyle(BKColor.state(.roundtable)).lineLimit(1).minimumScaleFactor(0.6)
                    Rectangle().fill(BKColor.state(.roundtable).opacity(0.45)).frame(height: 2).padding(.horizontal, BKSpace.s4)
                    Text(counter ?? (table.run == nil ? tableTitle : "\(finishedCalls) call\(finishedCalls == 1 ? "" : "s") finished"))
                        .font(BKType.mono(BKSize.label)).foregroundStyle(BKColor.ink2).lineLimit(1).truncationMode(.tail)
                        .accessibilityIdentifier(counter == nil ? "table.screenLine" : "table.roundCounter")
                }
                .padding(.horizontal, BKSpace.s10).padding(.top, BKSpace.s12).padding(.bottom, 14).frame(maxWidth: .infinity)
                BKScanlines()
            }
            .background(BKColor.terminal)
            .overlay { Rectangle().strokeBorder(BKWood.shadow, lineWidth: 2) }
        }
        .padding(BKSpace.s16)
        .background(BKWood.top)
        .overlay { Rectangle().strokeBorder(BKWood.rimLight, lineWidth: 4).padding(0) }
        .overlay { Rectangle().strokeBorder(BKWood.rimDark, lineWidth: 4).padding(4) }
        .padding(.bottom, 6)
        .background(alignment: .bottom) { BKWood.shadow.frame(height: 6).offset(y: 0) }
        .frame(maxWidth: scale.tableWidth)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Table screen: \(headline.capitalized)" + (counter.map { ", " + $0 } ?? ""))
        .accessibilityIdentifier("table.screenFace")
    }
}
