import SwiftUI
import BeanieKitCore

/// A rectangle with 4 pt notched corners. Reserved for decision surfaces only (spec section 3):
/// approval, disputed claim, expired request, the "needs you" card.
struct BKNotchedShape: Shape {
    var notch: CGFloat = BKLayout.notch
    func path(in rect: CGRect) -> Path {
        let n = notch
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + n, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - n, y: rect.minY)); p.addLine(to: CGPoint(x: rect.maxX - n, y: rect.minY + n))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + n)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - n))
        p.addLine(to: CGPoint(x: rect.maxX - n, y: rect.maxY - n)); p.addLine(to: CGPoint(x: rect.maxX - n, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + n, y: rect.maxY)); p.addLine(to: CGPoint(x: rect.minX + n, y: rect.maxY - n))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - n)); p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + n))
        p.addLine(to: CGPoint(x: rect.minX + n, y: rect.minY + n)); p.closeSubpath()
        return p
    }
}

/// A decision surface: notched panel with a state-coloured border and LED heading.
struct BKNotchedPanel<Content: View>: View {
    let signal: WorkbenchSignal
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: BKSpace.s10) {
            HStack(spacing: BKSpace.s8) {
                BKLED(signal: signal)
                Text(title).font(BKType.bold(BKSize.body)).foregroundStyle(BKColor.ink)
            }
            content()
        }
        .padding(BKSpace.s14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BKNotchedShape().fill(BKColor.surface))
        .overlay(BKNotchedShape().stroke(BKColor.state(signal), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(signal.words): \(title)")
    }
}

/// Inset field (composer, command, log, segment display): top and left edge deep, bottom and right edge line.
struct BKInset<Content: View>: View {
    var fill: Color = BKColor.terminal
    @ViewBuilder var content: () -> Content
    var body: some View {
        content()
            .background(fill)
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(BKColor.deep).frame(height: 1).frame(maxWidth: .infinity, alignment: .top)
                    Rectangle().fill(BKColor.deep).frame(width: 1).frame(maxHeight: .infinity, alignment: .leading)
                }.allowsHitTesting(false)
            }
            .overlay(alignment: .bottomTrailing) {
                ZStack(alignment: .bottomTrailing) {
                    Rectangle().fill(BKColor.line).frame(height: 1).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    Rectangle().fill(BKColor.line).frame(width: 1).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                }.allowsHitTesting(false)
            }
    }
}

/// A plain Workbench panel: surface fill and a hairline, square corners, no shadow.
struct BKPanel<Content: View>: View {
    var title: String? = nil
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: BKSpace.s10) {
            if let title { BKSectionLabel(text: title) }
            content()
        }
        .padding(BKSpace.s14).frame(maxWidth: .infinity, alignment: .leading)
        .background(BKColor.surface).overlay(Rectangle().strokeBorder(BKColor.line, lineWidth: 1))
    }
}

/// 16 pt dot grid for main panes. Hidden when Increase Contrast is on.
struct BKDotGrid: View {
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        if WorkbenchScreenEffects.showsTexture(increaseContrast: contrast == .increased) {
            Canvas { context, size in
                let step = BKLayout.dotGrid
                var y = step / 2
                while y < size.height {
                    var x = step / 2
                    while x < size.width {
                        context.fill(Path(CGRect(x: x.rounded(), y: y.rounded(), width: 1, height: 1)), with: .color(BKColor.dotGrid))
                        x += step
                    }
                    y += step
                }
            }.accessibilityHidden(true).allowsHitTesting(false)
        }
    }
}

/// Static scanlines for the terminal and the table screen. Off with Increase Contrast or Screen effects Off.
struct BKScanlines: View {
    var opacity: Double = 0.24
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.bkScreenEffects) private var effects
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        if WorkbenchScreenEffects.showsTexture(increaseContrast: contrast == .increased), effects.effective(reduceMotion: reduceMotion).calmEffects {
            Canvas { context, size in
                var y: CGFloat = 0
                while y < size.height {
                    context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(.black.opacity(opacity)))
                    y += 4
                }
            }.accessibilityHidden(true).allowsHitTesting(false)
        }
    }
}

/// Empty, error and other "bad day" states (spec section 7): what happened, what was kept, what to do next.
struct BKStatePanel: View {
    /// Nil for a plain empty state: no LED, because nothing is connected, running or failing.
    let signal: WorkbenchSignal?
    let headline: String
    let happened: String
    var kept: String? = nil
    var next: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    /// Decision surfaces (expired request, needs you) get notched corners; everything else is square.
    var decision = false
    /// Optional accessibility identifier for the `happened` line, for tests that read it as static text.
    var happenedID: String? = nil

    var body: some View {
        let content = VStack(alignment: .leading, spacing: BKSpace.s8) {
            HStack(spacing: BKSpace.s8) {
                if let signal { BKLED(signal: signal) }
                Text(headline).font(BKType.bold(BKSize.body)).foregroundStyle(BKColor.ink).fixedSize(horizontal: false, vertical: true)
            }
            Text(happened).font(BKType.body()).foregroundStyle(BKColor.ink2).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(happenedID ?? "")
            if let kept { Text(kept).font(BKType.body()).foregroundStyle(BKColor.ink2).fixedSize(horizontal: false, vertical: true) }
            if let next { Text(next).font(BKType.body()).foregroundStyle(BKColor.ink).fixedSize(horizontal: false, vertical: true) }
            if let actionTitle, let action { Button(actionTitle, action: action).bkKey(.secondary).padding(.top, BKSpace.s4) }
        }
        .padding(BKSpace.s14).frame(maxWidth: .infinity, alignment: .leading)
        Group {
            if decision {
                content.background(BKNotchedShape().fill(BKColor.surface)).overlay(BKNotchedShape().stroke(signal.map { BKColor.state($0) } ?? BKColor.control, lineWidth: 1))
            } else {
                content.background(BKColor.surface).overlay(Rectangle().strokeBorder(signal == .failed ? BKColor.state(.failed) : BKColor.line, lineWidth: 1))
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Loading: LED queued plus one line of text, no spinner (spec section 7).
struct BKLoadingLine: View {
    let text: String
    var body: some View {
        HStack(spacing: BKSpace.s8) {
            BKLED(signal: .queued)
            Text(text).font(BKType.small).foregroundStyle(BKColor.ink2).lineLimit(1).truncationMode(.tail).help(text)
        }.accessibilityElement(children: .combine)
    }
}

/// The title row of every Workbench rail screen: pixel title, one-line subtitle, then the accessory (view switch, at most
/// one or two small keys). Pinned above the scroll, `BKLayout.pageInset` from the pane edge, about 46 pt high.
struct BKPageHeader<Accessory: View>: View {
    let title: String
    var subtitle: String? = nil
    var subtitleID: String? = nil
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(alignment: .center, spacing: BKSpace.s12) {
            Text(title.uppercased()).font(BKType.pixelSmall).tracking(1).foregroundStyle(BKColor.ink)
                .lineLimit(1).fixedSize().accessibilityAddTraits(.isHeader).accessibilityIdentifier("bk.page.title")
            if let subtitle {
                Text(subtitle).font(BKType.small).foregroundStyle(BKColor.ink2).lineLimit(1).truncationMode(.tail)
                    .layoutPriority(-1).help(subtitle).modifier(BKOptionalID(identifier: subtitleID))
            }
            Spacer(minLength: BKSpace.s8)
            accessory()
        }
        .padding(.horizontal, BKLayout.pageInset).padding(.vertical, BKSpace.s10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BKColor.ground)
        .overlay(alignment: .bottom) { Rectangle().fill(BKColor.line).frame(height: 1) }
    }
}

extension BKPageHeader where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil, subtitleID: String? = nil) {
        self.init(title: title, subtitle: subtitle, subtitleID: subtitleID) { EmptyView() }
    }
}

/// Applies an accessibility identifier only when there is one.
struct BKOptionalID: ViewModifier {
    let identifier: String?
    func body(content: Content) -> some View {
        if let identifier { content.accessibilityIdentifier(identifier) } else { content }
    }
}

extension View {
    /// Scroll content of a rail screen: the page inset at the sides, 16 pt under the header, 20 pt at the bottom.
    func bkPageContent() -> some View { padding(.horizontal, BKLayout.pageInset).padding(.top, BKSpace.s16).padding(.bottom, BKLayout.pageInset) }
}
