import SwiftUI
import BeanieKitCore

// Moved unchanged from GuardianLabView.swift (bk2 S4); pre-S5 added the optional `title`. `Console` is the same three values the Guardian file keeps.
private enum Console {
    static let panel = WorkshopTheme.surface
    static let ink = WorkshopTheme.ink
    static let accent = WorkshopTheme.teal
}

struct ButlerDock: View {
    @ObservedObject var lab: GuardianLab
    @Binding var motionRequested: Bool
    @Binding var expression: ButlerExpression
    @Binding var gesture: ButlerGesture?
    /// The name in the dock's heading and guidance. Harri is the only assistant character.
    /// Identifiers (`butler.*`), the help search keyword, prompt text and asset names do not change with it.
    var title: String = "Harri"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let activity: ButlerSignal
    let destination: Destination
    let openCreative: () -> Void
    let openPage:(String)->Void
    let navigate: (GuardianAction) -> Void
    @State private var expanded = false
    @State private var avatar = true
    @State private var query = ""
    @Environment(\.bkHosted) private var hosted
    /// One short line per screen, so it fits the dock at the 980 pt minimum; the longer note is the hover text.
    private var guidance: String {
        switch destination {
        case .creative, .workshop: return "Customize the look and \(title). Tasks go in Work, plans in Roundtable."
        case .roundtable: return "Choose a team, shape the question, review the run before you approve."
        case .table: return "Seat the table, approve the exact run, then read the answer."
        case .guardian:
            return lab.busy && lab.current == nil ? "Preparing samples. No archive copy approved." : (lab.current.map { "Sample \($0.shortID): \($0.statusText)" } ?? "Review each item. Selected files go to the Trash, with Undo.")
        case .dashboard: return "Plan in Roundtable, carry out tasks in Work."
        case .projects: return "Plan from saved work or selected source. No model starts."
        case .agents: return "Save a task, review its changes, then check the candidate."
        case .web: return "Choose a website folder for a local inventory. Publishing is off."
        case .toolbox: return "Checks which local tools are present, not that they work."
        }
    }
    private var guidanceDetail: String {
        switch destination {
        case .creative, .workshop: return "Customize BeanieKit’s interface and \(title). Project tasks belong in Work; plans and reviews belong in Roundtable."
        case .roundtable: return "Choose your team, shape a question and review the exact run before approving."
        case .table: return "Seat a table of models, approve the exact run, then read the answer and its receipt."
        case .guardian:
            return lab.busy && lab.current == nil ? "Preparing generated samples. No archive copy approved." : (lab.current.map { "Sample \($0.shortID): \($0.statusText)" } ?? "Review every item first. Selected files go to the Trash with Undo; nothing is deleted permanently.")
        case .dashboard: return "Your project workbench. Plan in Roundtable, carry out tasks in Work, and customize BeanieKit in Workshop."
        case .projects: return "Plan from saved work or explicitly selected source. Creating a reviewed Roundtable starts no model."
        case .agents: return "Save a project task, review its file changes, then check the candidate. Applying changes and rollback each need separate approval; backups stay with your project."
        case .web: return "Choose a website folder for a local source inventory. Publishing is not connected."
        case .toolbox: return "Check local tool presence. Listed tools do not prove a working integration."
        }
    }
    /// Workbench type in the help panel when hosted (12 pt floor); the classic shell keeps its own.
    private var t: BKSheetType { BKSheetType(hosted: hosted) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if expanded {
                HStack {
                    TextField("Search app help", text: $query).workshopField().accessibilityIdentifier("butler.search")
                    Toggle("Avatar", isOn: $avatar).toggleStyle(.checkbox).accessibilityIdentifier("butler.avatar")
                    Toggle("Motion", isOn: $motionRequested).toggleStyle(.checkbox).disabled(reduceMotion).accessibilityIdentifier("butler.motion")
                    Text(reduceMotion ? "Reduced motion" : (motionRequested ? "Motion on" : "Motion off")).font(t.micro).foregroundStyle(t.secondary).accessibilityIdentifier("butler.motionState")
                }
                // Expression, Wave, Nod and Beard-scratch controls are hidden: Harri has no animation rig.
                Text(activity.phase == .idle ? "Play while idle · real activity takes priority" : "Following real app activity").font(t.micro).foregroundStyle(t.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("A few useful next steps").font(t.heading)
                        let topics=WorkshopHelpTopic.suggestions(screen:destination.title,query:query)
                        let matches:[GuardianAction] = query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && destination != .guardian ? [] : GuardianAction.search(query)
                        if matches.isEmpty && topics.isEmpty { Text("No matching help. Try Roundtable, Harri, projects or evidence.").font(t.caption) }
                        ForEach(topics) { topic in
                            HStack(alignment:.top) {
                                VStack(alignment:.leading) {Text(topic.title).font(t.heading);Text(topic.help).font(t.caption)}
                                Spacer()
                                Button("Show me") {expanded=false;openPage(topic.route)}.accessibilityIdentifier("butler.guide.\(topic.rawValue)")
                            }
                        }
                        ForEach(matches, id: \.rawValue) { action in
                            HStack(alignment: .top) {
                                VStack(alignment: .leading) { Text(action.title).font(t.heading); Text(action.help).font(t.caption) }
                                Spacer()
                                Button("Show me") { expanded = false; navigate(action) }.accessibilityIdentifier("butler.show.\(action.rawValue)")
                            }
                        }
                        Text("Show me opens the relevant screen or control. You approve actions yourself.").font(t.micro)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 160).accessibilityIdentifier("butler.helpContents")
            }
            if hosted { compactRow } else { classicRow }
        }
        .padding(.horizontal, hosted ? BKSpace.s20 : 20).padding(.vertical, hosted ? BKSpace.s6 : 10)
        .foregroundStyle(hosted ? BKColor.ink : Console.ink).background(hosted ? BKColor.rail : Console.panel)
        .overlay(alignment: .top) { Rectangle().fill(hosted ? BKColor.line : Console.accent.opacity(0.4)).frame(height: 1).allowsHitTesting(false) }
    }

    /// The Workbench dock: one row. Sprite, what Harri is doing (only when something is happening), the screen's
    /// guidance on one line (full text on hover), then the two keys.
    private var compactRow: some View {
        HStack(spacing: BKSpace.s10) {
            if avatar { BKHarriSprite(size: 24, accessible: true).accessibilityIdentifier("butler.portrait") }
            Text("Harri").font(BKType.bold(BKSize.body)).foregroundStyle(BKColor.ink)
            if activity.phase != .idle {
                HStack(alignment: .center, spacing: BKSpace.s6) {
                    PixelReactionBadge(behavior: activity.behavior).frame(width: 12, height: 12).padding(.top, 1)
                    Text(activity.phase.title).font(BKType.medium(BKSize.small)).accessibilityIdentifier("butler.reaction")
                }.accessibilityValue(activity.phase.rawValue)
                Text(activity.task).font(BKType.small).foregroundStyle(BKColor.ink2).lineLimit(1).truncationMode(.tail)
                    .accessibilityIdentifier("butler.task")
            } else {
                Text(guidance).font(BKType.small).foregroundStyle(BKColor.ink2).lineLimit(1).truncationMode(.tail)
                    .help(guidanceDetail).accessibilityIdentifier("butler.status")
            }
            Spacer(minLength: BKSpace.s8)
            // The rail calls this screen "Appearance". The longer accessibility label keeps it distinct from the Harri tab's own Appearance key.
            Button("Appearance") { openCreative() }.bkKey(.small).accessibilityLabel("Open Appearance").accessibilityIdentifier("butler.creative")
            Button(expanded ? "Close help" : "Help") { expanded.toggle() }.bkKey(.small).accessibilityIdentifier("butler.help")
        }
        .frame(minHeight: 28)
    }

    private var classicRow: some View {
            HStack(spacing: 12) {
                if avatar { BKHarriSprite(size: 40, accessible: true).accessibilityIdentifier("butler.portrait") }
                VStack(alignment: .leading, spacing: 5) {
                    WorkshopEyebrow(text: title.uppercased() + " / " + destination.shownTitle.uppercased())
                    if activity.phase != .idle {
                        HStack(spacing: 8) {
                            PixelReactionBadge(behavior: activity.behavior).frame(width: 16, height: 16)
                            Text(activity.phase.title).font(WorkshopType.captionStrong).accessibilityIdentifier("butler.reaction")
                        }.accessibilityValue(activity.phase.rawValue)
                        Text(activity.task).font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("butler.task")
                    } else { Text("Ready when you are").font(WorkshopType.micro).accessibilityIdentifier("butler.reaction") }
                    Text(guidanceDetail).font(WorkshopType.caption).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("butler.status")
                }
                Spacer(minLength: 12)
                Button("Workshop") { openCreative() }.accessibilityIdentifier("butler.creative")
                Button(expanded ? "Close help" : "Help") { withAnimation(motionRequested && !reduceMotion ? .easeOut(duration: 0.2) : nil) { expanded.toggle() } }.accessibilityIdentifier("butler.help")
            }
    }
}
