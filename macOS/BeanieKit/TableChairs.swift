import SwiftUI
import BeanieKitCore

/// The table with six chairs. Chairs one to four are drafters, chair five is the editor, chair six the auditor.
struct PixelTableView: View {
    @ObservedObject var table: TableController
    @State private var popoverChair: Int?

    private var title: String {
        guard let setup = table.setup else { return "No table yet" }
        return "\(setup.tier.rawValue.capitalized) table · \(setup.mode.rawValue.capitalized)"
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 14) { ForEach(0..<3, id: \.self) { chair($0) } }
            ZStack {
                PixelTableSurface().frame(height: 54)
                Text(title).font(WorkshopType.caption).foregroundStyle(TablePalette.charcoal)
            }.frame(maxWidth: 520)
            HStack(alignment: .top, spacing: 14) { ForEach(3..<6, id: \.self) { chair($0) } }
            if let rule = table.editorRuleText {
                Text(rule).font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
                    .frame(maxWidth: 520).multilineTextAlignment(.center).accessibilityIdentifier("table.editorRule")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("The table, six chairs")
    }

    @ViewBuilder private func chair(_ index: Int) -> some View {
        // Chairs 5 and 6 follow the stage the engine is in, and show the seat that actually holds the role once known.
        let activity = table.chairActivity(index)
        ChairCell(table: table, index: index, seat: table.displaySeat(chair: index),
                  working: activity.working, failed: activity.failed, popoverChair: $popoverChair)
    }
}

private struct ChairCell: View {
    @ObservedObject var table: TableController
    let index: Int
    let seat: TableSeat?
    let working: Bool
    let failed: Bool
    @Binding var popoverChair: Int?

    private var role: TableChairRole { table.chairRole(index) }
    private var isDrafter: Bool { if case .drafter = role { return true }; return false }
    private var holdsGavel: Bool { isDrafter && seat != nil && table.gavelSeat == seat?.id }
    private var accent: Color {
        guard let seat else { return TablePalette.raised }
        switch seat.provider { case .ollama: return TablePalette.cream; case .claude, .codex: return TablePalette.teal; case .openrouter: return TablePalette.brass }
    }
    private var placardText: String {
        guard let seat else { return "Empty" }
        if let lens = seat.lens { return lens.title }
        if !isDrafter { return role.title }
        return "No lens"
    }
    /// Chair 5 shows its pool (not one name) until a run has picked the editor, because the engine chooses from the pool.
    private var showsEditorPool: Bool {
        if case .editor = role, table.editorRuleText != nil, !table.isRunning { return true }
        return false
    }
    private var modelLine: String {
        guard let seat else { return "Chair \(index + 1)" }
        guard showsEditorPool, let pool = table.setup?.editorPool, pool.count > 1 else { return TableNames.display(seat.model) }
        return pool.map { TableNames.display($0.model) }.joined(separator: " / ")
    }
    private var locked: Bool { table.isRunning }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Button { popoverChair = index } label: {
                VStack(spacing: 4) {
                    ZStack {
                        PixelSpriteView(sprite: seat == nil ? TableSprites.chair : TableSprites.chair(accent: accent), cell: 4)
                        if seat == nil { PixelSpriteView(sprite: TableSprites.plus, cell: 3).offset(y: -3) }
                        if working { SeatGlow() }
                        if failed { PixelSpriteView(sprite: TableSprites.cross, cell: 4) }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if let seat { BadgeRow(badges: table.badges(seat)).offset(x: 2, y: 4) }
                    }
                    VStack(spacing: 1) {
                        Text(placardText).font(WorkshopType.caption).foregroundStyle(TablePalette.charcoal).lineLimit(1)
                        Text(modelLine).font(WorkshopType.micro)
                            .foregroundStyle(TablePalette.charcoal.opacity(0.8)).lineLimit(1).minimumScaleFactor(0.7)
                        if working { Text("Working").font(WorkshopType.captionStrong).foregroundStyle(TablePalette.charcoal) }
                        if failed { Text("Failed").font(WorkshopType.captionStrong).foregroundStyle(TablePalette.red) }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 3).frame(minWidth: 104, maxWidth: 140)
                    .background(PixelPlacard().fill(seat == nil ? TablePalette.secondary.opacity(0.5) : TablePalette.cream))
                }
                .padding(4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(locked)
            .accessibilityLabel(table.chairLabel(index))
            .accessibilityHint(seat == nil ? "Opens the model list" : "Opens the model and lens list")
            .help(showsEditorPool ? (table.editorRuleText ?? "") : "")
            .accessibilityIdentifier("table.chair.\(index)")
            .accessibilityAction(named: "Give gavel to this seat") { giveGavel() }
            .popover(isPresented: Binding(get: { popoverChair == index }, set: { if !$0 && popoverChair == index { popoverChair = nil } }),
                     arrowEdge: .bottom) { TableSeatPopover(table: table, chair: index, close: { popoverChair = nil }) }
            .contextMenu {
                Button("Choose model and lens…") { popoverChair = index }
                if isDrafter, seat != nil, (table.setup?.challengeRounds ?? 0) > 0 {
                    Button("Give gavel to this seat") { giveGavel() }
                }
                if seat != nil { Button("Clear this seat", role: .destructive) { table.clearSeat(chair: index) } }
            }
            .dropDestination(for: String.self) { items, _ in
                guard isDrafter, let seat, items.first.flatMap({ UUID(uuidString: $0) }) != nil else { return false }
                table.moveGavel(to: seat.id); return true
            }
            if holdsGavel, let seat {
                PixelSpriteView(sprite: TableSprites.gavel, cell: 3)
                    .padding(3)
                    .background(TablePalette.charcoal.opacity(0.6))
                    .draggable(seat.id.uuidString)
                    .help(table.gavelIsAutomatic ? "Gavel: challenge seat, chosen automatically. Drag it to another chair to move it."
                                                  : "Gavel: challenge seat. Drag it to another chair to move it.")
                    .accessibilityLabel(table.gavelIsAutomatic ? "Gavel, chosen automatically for chair \(index + 1)" : "Gavel, held by chair \(index + 1)")
                    .accessibilityIdentifier("table.gavel")
                    .offset(x: 2, y: -2)
            }
        }
    }

    private func giveGavel() { if let seat { table.moveGavel(to: seat.id) } }
}

/// Click a chair: recommended picks, every model grouped by how it is paid for, and the lens.
struct TableSeatPopover: View {
    @ObservedObject var table: TableController
    let chair: Int
    let close: () -> Void

    private var seat: TableSeat? { table.seat(chair: chair) }
    private var role: TableChairRole { table.chairRole(chair) }

    private func group(_ title: String, _ providers: [TableProvider]) -> [TableModelChoice] {
        table.modelChoices.filter { providers.contains($0.provider) }.sorted { ($0.isAvailable ? 0 : 1, -$0.strength) < ($1.isAvailable ? 0 : 1, -$1.strength) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Chair \(chair + 1) · \(role.title)").font(WorkshopType.heading)
            if !table.environmentLoaded {
                Text("Looking for models on this Mac…").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    let picks = table.recommended(chair: chair)
                    if !picks.isEmpty {
                        section("Recommended") { ForEach(picks) { row($0, recommended: true) } }
                    }
                    section("Available · Subscription") {
                        HStack(spacing: 6) {
                            Text(table.claudeDiscovery.line).font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary)
                                .textSelection(.enabled).accessibilityIdentifier("table.claudePath")
                            Button(table.checkingClaude ? "Checking\u{2026}" : "Check again") { Task { await table.recheckClaude() } }
                                .font(WorkshopType.micro).disabled(table.checkingClaude)
                                .accessibilityLabel("Check the Claude sign-in again")
                                .accessibilityIdentifier("table.claude.recheck")
                        }
                        if let notice = table.cliNotice {
                            Text(notice).font(WorkshopType.micro).foregroundStyle(WorkshopTheme.brass)
                                .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("table.cliNotice")
                        }
                        ForEach(group("Subscription", [.claude, .codex])) { row($0) }
                    }
                    section("Available · OpenRouter") { ForEach(group("OpenRouter", [.openrouter])) { row($0) } }
                    section("Available · Local") {
                        HStack(spacing: 8) {
                            Button(table.localStatus == .checking ? "Checking\u{2026}" : "Check again") { Task { await table.recheckLocal() } }
                                .disabled(table.localStatus == .checking)
                                .accessibilityLabel("Check again for Ollama and local models")
                                .accessibilityIdentifier("table.local.recheck")
                        }
                        ForEach(group("Local", [.ollama])) { row($0) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 300)
            Divider()
            if let seat {
                Picker("Lens", selection: Binding(get: { seat.lens?.id ?? "" }, set: { id in
                    table.setLens(chair: chair, lens: TableLensCatalog.lens(id: id))
                })) {
                    Text("No lens").tag("")
                    ForEach(TableLensCatalog.all, id: \.id) { Text($0.title).tag($0.id) }
                }.accessibilityIdentifier("table.lens")
                HStack {
                    if case .drafter = role, (table.setup?.challengeRounds ?? 0) > 0 {
                        Button("Give gavel to this seat") { table.moveGavel(to: seat.id) }.accessibilityIdentifier("table.giveGavel")
                    }
                    Button("Clear seat", role: .destructive) { table.clearSeat(chair: chair); close() }.accessibilityIdentifier("table.clearSeat")
                    Spacer()
                    Button("Done", action: close).keyboardShortcut(.defaultAction)
                }
            } else {
                HStack { Spacer(); Button("Done", action: close).keyboardShortcut(.defaultAction) }
            }
        }
        .padding(14).frame(width: 380)
        .task { if !table.environmentLoaded { await table.refreshEnvironment() } }
    }

    @ViewBuilder private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased()).font(WorkshopType.micro).foregroundStyle(TablePalette.brass)
            content()
        }
    }

    @ViewBuilder private func row(_ choice: TableModelChoice, recommended: Bool = false) -> some View {
        let blocked = table.blockedReason(choice, chair: chair)
        let current = seat?.provider == choice.provider && seat?.model == choice.model
        VStack(alignment: .leading, spacing: 2) {
            Button {
                var picked = choice.makeSeat(lens: seat?.lens)
                if let old = seat { picked.id = old.id }
                table.setSeat(chair: chair, seat: picked)
            } label: {
                HStack(spacing: 8) {
                    BadgeRow(badges: choice.badges)
                    Text(choice.displayName).font(WorkshopType.body)
                    Spacer(minLength: 6)
                    if current { Text("Seated").font(WorkshopType.micro).foregroundStyle(TablePalette.teal) }
                    Text(choice.priceText).font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary).lineLimit(1)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(blocked != nil)
            .opacity(blocked == nil ? 1 : 0.5)
            .accessibilityLabel("\(choice.displayName), \(choice.priceText), \(TableNames.kind(choice.provider))"
                                + (choice.chinaHosted ? ", hosted in China" : "") + (recommended ? ", recommended" : "")
                                + (blocked.map { ", unavailable: \($0)" } ?? ""))
            .accessibilityIdentifier((recommended ? "table.recommended." : "table.model.") + choice.model)
            if let blocked { Text(blocked).font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary).padding(.leading, 4).accessibilityIdentifier((recommended ? "table.recommended." : "table.model.") + choice.model + ".reason") }
            else if let note = choice.note, !recommended { Text(note).font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary).padding(.leading, 4) }
        }
    }
}
