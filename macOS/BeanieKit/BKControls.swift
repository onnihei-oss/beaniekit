import SwiftUI
import BeanieKitCore

/// Workbench keys (design spec sections 3 and 5): square corners, 1 pt border, 3 pt bottom edge.
/// Pressed moves the face down 2 pt and thins the edge to 1 pt, in one step (no easing).
/// Every key has hover, pressed, focus and disabled states; focus is a 2 pt ink outline with a 2 pt offset.
struct BKKeyStyle: ButtonStyle {
    enum Kind { case primary, secondary, stop, small, stopSmall }
    /// Only for the component gallery's pinned specimens; real keys follow the pointer and keyboard.
    enum Forced { case hover, pressed, focus }
    var kind: Kind = .secondary
    var forced: Forced? = nil

    func makeBody(configuration: Configuration) -> some View {
        BKKeyFace(kind: kind, label: configuration.label, pressed: configuration.isPressed || forced == .pressed,
                  forcedHover: forced == .hover, forcedFocus: forced == .focus)
    }
}

private struct BKKeyFace<Label: View>: View {
    let kind: BKKeyStyle.Kind
    let label: Label
    let pressed: Bool
    var forcedHover = false
    var forcedFocus = false
    @State private var pointerHover = false
    private var hover: Bool { pointerHover || forcedHover }
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused

    private var fill: Color {
        switch kind {
        case .primary: return BKColor.ink
        case .stop, .stopSmall, .secondary, .small: return hover && enabled ? BKColor.raised : BKColor.surface
        }
    }
    private var text: Color {
        if !enabled { return BKColor.mute }
        switch kind {
        case .primary: return BKColor.ground
        case .stop, .stopSmall: return BKColor.state(.failed)
        case .secondary, .small: return BKColor.ink
        }
    }
    private var border: Color {
        if !enabled { return BKColor.line }
        switch kind {
        case .primary: return BKColor.ink
        case .stop, .stopSmall: return BKColor.state(.failed)
        case .secondary, .small: return BKColor.control
        }
    }
    private var edgeColor: Color { kind == .primary && enabled ? BKColor.primaryKeyEdge : BKColor.deep }
    private var down: Bool { pressed && enabled }
    private var isSmall: Bool { kind == .small || kind == .stopSmall }

    var body: some View {
        let edge = down ? BKLayout.keyEdgePressed : BKLayout.keyEdge
        label
            .font(kind == .primary ? BKType.bold(isSmall ? BKSize.small : BKSize.body) : BKType.body(isSmall ? BKSize.small : BKSize.body))
            .foregroundStyle(text)
            .lineLimit(1)
            .padding(.horizontal, isSmall ? BKSpace.s8 : BKSpace.s12)
            .padding(.vertical, isSmall ? BKSpace.s4 : BKSpace.s6)
            .background(kind == .primary && enabled && hover ? BKColor.ink.opacity(0.92) : (enabled || kind != .primary ? fill : BKColor.surface))
            .overlay { Rectangle().strokeBorder(border, lineWidth: BKLayout.keyBorder) }
            .overlay(alignment: .bottom) { Rectangle().fill(edgeColor).frame(height: edge) }
            .offset(y: down ? BKLayout.keyTravel : 0)
            .padding(.bottom, down ? 0 : BKLayout.keyTravel)
            .padding(.top, down ? BKLayout.keyTravel : 0)
            .contentShape(Rectangle())
            .onHover { pointerHover = $0 }
            .bkFocusRing(focused || forcedFocus)
            .transaction { $0.animation = nil }
    }
}

extension View {
    /// The Workbench focus indicator: 2 pt ink outline, 2 pt outside the control. Replaces the system ring.
    func bkFocusRing(_ focused: Bool) -> some View {
        overlay {
            if focused {
                Rectangle().strokeBorder(BKColor.ink, lineWidth: BKLayout.focusWidth)
                    .padding(-(BKLayout.focusWidth + BKLayout.focusOffset)).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
    func bkKey(_ kind: BKKeyStyle.Kind = .secondary, forced: BKKeyStyle.Forced? = nil) -> some View { buttonStyle(BKKeyStyle(kind: kind, forced: forced)).focusEffectDisabled() }
}

/// A segmented switch (for example Classic | Table): one key per option, the selected one raised.
struct BKSegmentedSwitch<Option: Hashable>: View {
    let label: String
    let options: [(Option, String)]
    @Binding var selection: Option
    /// Optional accessibility identifier per option. A segment stays a real button, so tests can query it by identifier.
    var identifiers: [Option: String] = [:]
    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { option, title in
                BKSegment(title: title, selected: option == selection, identifier: identifiers[option]) { selection = option }
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel(label)
    }
}

private struct BKSegment: View {
    let title: String
    let selected: Bool
    var identifier: String? = nil
    let action: () -> Void
    @State private var hover = false
    @FocusState private var focused: Bool
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            Text(title).font(selected ? BKType.medium(BKSize.smallLarge) : BKType.body(BKSize.smallLarge))
                .foregroundStyle(!enabled ? BKColor.mute : selected ? BKColor.ink : BKColor.ink2)
                .padding(.horizontal, BKSpace.s12).padding(.vertical, BKSpace.s4)
                .background(selected ? BKColor.raised : hover && enabled ? BKColor.surface : BKColor.rail)
                .overlay { Rectangle().strokeBorder(selected ? BKColor.control : BKColor.line, lineWidth: 1) }
                .overlay(alignment: .bottom) { if selected { Rectangle().fill(BKColor.ink).frame(height: 2) } }
                .contentShape(Rectangle())
        }
        // Not `.focusable()`: a mouse click must not leave a ring. Keyboard focus (Full Keyboard Access) still lands here,
        // and its ring is drawn inside the segment so it never overlaps the neighbour.
        .buttonStyle(.plain).focused($focused).focusEffectDisabled()
        .onHover { hover = $0 }
        .overlay { if focused { Rectangle().strokeBorder(BKColor.ink, lineWidth: BKLayout.focusWidth).allowsHitTesting(false).accessibilityHidden(true) } }
        .accessibilityLabel(title).accessibilityValue(selected ? "Selected" : "Not selected")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .modifier(BKOptionalID(identifier: identifier))
    }
}

/// A picker shown as a key with a pixel chevron. Uses the system menu, so keyboard and VoiceOver work as usual.
struct BKPickerKey<Content: View>: View {
    let title: String
    let value: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        Menu(content: content) {
            HStack(spacing: BKSpace.s8) {
                Text(value).font(BKType.body(BKSize.smallLarge)).lineLimit(1)
                BKChevron().frame(width: 10, height: 10)
            }
        }
        .menuStyle(.button).buttonStyle(BKKeyStyle(kind: .small)).menuIndicator(.hidden).focusEffectDisabled().fixedSize()
        .accessibilityLabel(title).accessibilityValue(value)
    }
}

/// The pixel chevron from the reference renders (crisp 2 pt squares).
struct BKChevron: View {
    var body: some View {
        Canvas { context, size in
            let unit: CGFloat = max(1, (size.width / 5).rounded(.down))
            let cells: [CGPoint] = [CGPoint(x: 1, y: 1), CGPoint(x: 3, y: 1), CGPoint(x: 2, y: 2)]
            for cell in cells {
                let rect = CGRect(x: unit * cell.x, y: unit * cell.y, width: unit, height: unit)
                context.fill(Path(rect), with: .foreground)
            }
        }.accessibilityHidden(true)
    }
}
