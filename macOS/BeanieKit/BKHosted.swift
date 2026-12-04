import SwiftUI

/// True inside the Workbench shell, where the older Workshop screens are hosted. The classic shell leaves it false, so
/// its look (and the classic UI suites) stay as they are.
private struct BKHostedKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var bkHosted: Bool {
        get { self[BKHostedKey.self] }
        set { self[BKHostedKey.self] = newValue }
    }
}

/// The primary action of an older screen: a Workbench primary key when hosted, the classic prominent button otherwise.
struct WorkshopPrimaryStyle: ViewModifier {
    @Environment(\.bkHosted) private var hosted
    func body(content: Content) -> some View {
        if hosted { content.bkKey(.primary) } else { content.buttonStyle(.borderedProminent).tint(WorkshopTheme.action) }
    }
}

extension View {
    func workshopPrimary() -> ModifiedContent<Self, WorkshopPrimaryStyle> { modifier(WorkshopPrimaryStyle()) }
}

/// Type and colours for sheets shared by both shells: Workbench type when hosted, the classic Workshop type otherwise.
struct BKSheetType {
    let hosted: Bool
    var title: Font { hosted ? BKType.bold(20) : .system(size: 20, weight: .bold, design: .monospaced) }
    var heading: Font { hosted ? BKType.bold(BKSize.body) : WorkshopType.heading }
    var body: Font { hosted ? BKType.body() : WorkshopType.body }
    var caption: Font { hosted ? BKType.small : WorkshopType.caption }
    var micro: Font { hosted ? BKType.small : WorkshopType.micro }
    var secondary: Color { hosted ? BKColor.ink2 : WorkshopTheme.secondary }
    /// Cautions (cost, swaps, China hosting): the needs-you state colour when hosted, brass in the classic shell.
    var warn: Color { hosted ? BKColor.state(.needsYou) : TablePalette.brass }
}

extension View {
    /// A sheet's content in the Workbench: hosted flag, Workbench keys, ink tint, ground surface.
    @ViewBuilder func bkSheetChrome(_ hosted: Bool) -> some View {
        if hosted {
            self.environment(\.bkHosted, true).buttonStyle(BKKeyStyle()).tint(BKColor.ink)
                .foregroundStyle(BKColor.ink).background(BKColor.ground)
                .presentationCornerRadius(0)
        } else { self }
    }
}

/// A busy mark for the older screens: the Workbench loading line when hosted (spec 7: no spinners), the small system
/// spinner in the classic shell.
struct WorkshopSpinner: View {
    var text: String? = nil
    @Environment(\.bkHosted) private var hosted
    init(_ text: String? = nil) { self.text = text }
    var body: some View {
        if hosted { BKLoadingLine(text: text ?? "Working") }
        else if let text { ProgressView(text) }
        else { ProgressView().controlSize(.small) }
    }
}

/// A text field of the older screens: a square Workbench inset when hosted, the rounded system field in the classic shell.
struct WorkshopFieldStyle: ViewModifier {
    @Environment(\.bkHosted) private var hosted
    func body(content: Content) -> some View {
        if hosted {
            content.textFieldStyle(.plain).font(BKType.body()).foregroundStyle(BKColor.ink)
                .padding(.horizontal, BKSpace.s8).padding(.vertical, BKSpace.s6)
                .background(BKColor.ground)
                .overlay { Rectangle().strokeBorder(BKColor.control, lineWidth: 1).allowsHitTesting(false) }
        } else { content.textFieldStyle(.roundedBorder) }
    }
}

extension View {
    func workshopField() -> ModifiedContent<Self, WorkshopFieldStyle> { modifier(WorkshopFieldStyle()) }
}
