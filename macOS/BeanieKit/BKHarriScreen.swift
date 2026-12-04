import SwiftUI
import BeanieKitCore

/// Harri's placeholder portrait: the cleaned sketch, drawn without smoothing (spec section 10: final art is a separate task).
/// New Workbench views only; the Butler screens keep their own art and file names.
struct BKHarriSprite: View {
    var size: CGFloat = 32
    /// When true the sprite is an accessible image labelled "Harri"; the default stays hidden from VoiceOver.
    var accessible = false
    var body: some View {
        Group {
            if let url = WorkshopAssets.bundle?.url(forResource: "HarriSprite-v1", withExtension: "png"), let image = NSImage(contentsOf: url) {
                Image(nsImage: image).resizable().interpolation(.none).scaledToFit()
            } else {
                Rectangle().fill(BKColor.raised)
            }
        }
        .frame(width: size, height: size)
        .modifier(HarriSpriteAccessibility(accessible: accessible))
    }
}

private struct HarriSpriteAccessibility: ViewModifier {
    let accessible: Bool
    func body(content: Content) -> some View {
        if accessible {
            content.accessibilityElement(children: .ignore).accessibilityAddTraits(.isImage).accessibilityLabel("Harri")
        } else {
            content.accessibilityHidden(true)
        }
    }
}

/// The Harri card at the bottom of the rail, above Settings: placeholder portrait and a one-line status from the feed.
struct BKHarriCard: View {
    @ObservedObject var activity: BKActivityModel
    let selected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: BKSpace.s8) {
                BKHarriSprite(size: 32)
                VStack(alignment: .leading, spacing: BKSpace.s2) {
                    Text("Harri").font(BKType.medium(BKSize.body)).foregroundStyle(BKColor.ink)
                    HStack(spacing: BKSpace.s4) {
                        if let signal = activity.cardSignal { BKLED(signal: signal, size: 12) }
                        Text(activity.harriLine).font(BKType.small).foregroundStyle(BKColor.ink2).lineLimit(1).truncationMode(.tail)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(BKSpace.s8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(BKHarriCardStyle(selected: selected))
        .accessibilityLabel("Harri: \(activity.harriLine)" + (activity.cardSignal.map { ". \($0.words)" } ?? ""))
        .accessibilityValue(selected ? "Current screen" : "")
        .accessibilityHint("Opens the Harri tab")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("bk.rail.harri")
    }
}

private struct BKHarriCardStyle: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, selected: selected) }
    private struct Face: View {
        let configuration: Configuration
        let selected: Bool
        @State private var hover = false
        @Environment(\.isFocused) private var focused
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .background(selected || (hover && enabled) ? BKColor.raised : BKColor.surface)
                .overlay { Rectangle().strokeBorder(selected ? BKColor.ink2 : BKColor.control, lineWidth: 1) }
                .offset(y: configuration.isPressed ? 1 : 0)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
                .bkFocusRing(focused)
                .transaction { $0.animation = nil }
        }
    }
}

/// The Harri tab: the feed, and under Appearance the existing Workshop/Creative screen, hosted unchanged.
/// Harri reads saved records and live flags; it does not run, approve or restore anything.
struct BKHarriScreen<Appearance: View>: View {
    enum Section: String { case feed, appearance }
    @EnvironmentObject private var activity: BKActivityModel
    @Environment(\.bkOpenScreen) private var openScreen
    /// How many more rows each group shows past the first 20 (each key press adds 20).
    @State private var extraShown: [ActivityRow.Status: Int] = [:]
    private var open: (ActivityRow.Target) -> Void { { openScreen($0.destination) } }
    @ViewBuilder let appearance: () -> Appearance
    @State private var section = Section.feed

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // One header row: sprite, name and status, then the Feed | Appearance switch at the right (about 24% of
            // the window at 980 × 752 with the chrome, inside the 30% bar).
            BKPageHeader(title: "Harri", subtitle: activity.harriLine.prefix(1).uppercased() + activity.harriLine.dropFirst(), subtitleID: "bk.harri.status") {
                BKSegmentedSwitch(label: "Harri sections", options: [(Section.feed, "Feed"), (Section.appearance, "Appearance")], selection: $section)
            }
            switch section {
            case .feed: feed
            case .appearance: appearance().accessibilityIdentifier("bk.harri.appearance")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityIdentifier("bk.harri")
    }

    private static var groups: [(ActivityRow.Status, String)] { [(.needsYou, "Needs you"), (.running, "Running"), (.failed, "Failed or interrupted"), (.stopped, "Stopped by you"), (.queued, "Saved, not reviewed"), (.done, "Finished")] }
    private static var perGroup: Int { 20 }

    private var feed: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BKSpace.s20) {
                Text("Harri reads saved records and what is running now. It never starts, approves or restores anything: Open only takes you to the screen that does.")
                    .font(BKType.small).foregroundStyle(BKColor.mute).fixedSize(horizontal: false, vertical: true)
                if activity.phase == .loading && activity.rows.isEmpty {
                    BKLoadingLine(text: "Reading saved work…")
                } else if activity.rows.isEmpty {
                    BKStatePanel(signal: nil, headline: "Nothing to report yet",
                                 happened: "No saved run, Work step or Guardian copy exists in this project, and nothing is running.",
                                 kept: "Nothing was changed and nothing is hidden.", next: "Start from Roundtable or Work; Harri lists it here.",
                                 actionTitle: "Open Roundtable", action: { openScreen(.roundtable) })
                        .accessibilityIdentifier("bk.harri.empty")
                } else {
                    ForEach(Self.groups, id: \.0) { status, title in
                        let rows = activity.rows.filter { $0.status == status }
                        let shown = min(rows.count, Self.perGroup + (extraShown[status] ?? 0))
                        if !rows.isEmpty {
                            VStack(alignment: .leading, spacing: BKSpace.s6) {
                                BKSectionLabel(text: "\(title) · \(rows.count)")
                                ForEach(Array(rows.prefix(shown).enumerated()), id: \.element.id) { index, row in
                                    if row.status == .needsYou { BKNeedsYouCard(row: row, primary: index == 0, open: open) } else { BKFeedRow(row: row, open: open) }
                                    if row.status != .needsYou, index < shown - 1 { Rectangle().fill(BKColor.line).frame(height: 1) }
                                }
                                if rows.count > shown {
                                    HStack(spacing: BKSpace.s10) {
                                        Button("Show \(min(Self.perGroup, rows.count - shown)) more") { extraShown[status, default: 0] += Self.perGroup }
                                            .bkKey(.secondary).accessibilityIdentifier("bk.harri.more.\(status)")
                                        Text("\(rows.count - shown) older records are not shown.").font(BKType.small).foregroundStyle(BKColor.mute)
                                    }
                                }
                            }
                            .accessibilityElement(children: .contain).accessibilityLabel(title)
                        }
                    }
                }
                if !activity.snapshot.unreadable.isEmpty {
                    BKStatePanel(signal: .failed, headline: "Some saved records could not be read", happened: activity.snapshot.unreadable.joined(separator: " "),
                                 kept: "Nothing was changed or deleted.", next: activity.unreadableNext)
                }
            }
            .bkPageContent().frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .accessibilityIdentifier("bk.harri.feed")
    }
}
