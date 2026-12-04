import SwiftUI
import AppKit
import BeanieKitCore

private struct BKSizeClassKey: EnvironmentKey { static let defaultValue = WorkbenchSizeClass.regular }
extension EnvironmentValues {
    /// Published once at the shell's root from the window width (spec section 9).
    var bkSizeClass: WorkbenchSizeClass {
        get { self[BKSizeClassKey.self] }
        set { self[BKSizeClassKey.self] = newValue }
    }
}

private struct BKOpenRouteKey: EnvironmentKey { static let defaultValue: (BKRoute) -> Void = { _ in } }
private struct BKOpenScreenKey: EnvironmentKey { static let defaultValue: (Destination) -> Void = { _ in } }
extension EnvironmentValues {
    /// Lets a hosted Workbench screen open a rail route (for example Harri) without the root view knowing about it.
    var bkOpenRoute: (BKRoute) -> Void {
        get { self[BKOpenRouteKey.self] }
        set { self[BKOpenRouteKey.self] = newValue }
    }
    /// Opens an existing screen from a feed row. Same guards as the rail (`navigationAvailable`, sheets, Quit), and it leaves Harri or Studio.
    var bkOpenScreen: (Destination) -> Void {
        get { self[BKOpenScreenKey.self] }
        set { self[BKOpenScreenKey.self] = newValue }
    }
}

/// The Workbench window: 52 pt title bar under the real traffic lights, 176 pt rail, hosted screen, status line.
/// Guards stay in the root view; this view only lays out chrome around the screen the registry returns.
struct BKWorkbenchShell: View {
    let context: BKScreenContext
    let openProjectDetails: () -> Void
    @State private var harri = false
    @StateObject private var activity = BKActivityModel()
    @StateObject private var titleBar = BKTitleBarModel()
    @AppStorage(WorkbenchScreenEffects.defaultsKey) private var effects = WorkbenchScreenEffects.calm.rawValue

    private var destination: Destination { context.selection.wrappedValue ?? .dashboard }
    private var route: BKRoute? { harri ? .harri : BKRoute.owner(of: destination) }
    /// Rail screens use the rail's words ("Roundtable", "Guardian"); other screens keep their own titles.
    private var screenTitle: String {
        if harri { return BKRoute.harri.title }
        if let owner = BKRoute.owner(of: destination), owner.destination == destination.canonical { return owner.title }
        return destination.shownTitle
    }

    private func select(_ item: BKRoute) {
        guard context.canNavigate() else { return }
        if item == .harri { harri = true; return }
        harri = false
        guard let target = item.destination else { return }
        // Roundtable opens on the table, its hero, unless the owner last chose Classic.
        context.navigate(target == .roundtable && !BKRoundtableMode.prefersClassic ? .table : target)
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                // The bar's surface; its controls live in the window toolbar above it (see BKWindowChrome).
                Rectangle().fill(BKColor.rail).frame(height: BKLayout.titleBar)
                    .overlay(alignment: .bottom) { Rectangle().fill(BKColor.line).frame(height: 1) }
                    .accessibilityHidden(true)
                HStack(spacing: 0) {
                    BKRail(current: route, activity: activity, select: select)
                    VStack(spacing: 0) {
                        if !context.settings.error.isEmpty {
                            Text(context.settings.error).font(BKType.body()).foregroundStyle(BKColor.state(.failed)).padding(BKSpace.s10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if harri { BKScreenRegistry.harri(context: context).frame(minHeight: 0, maxHeight: .infinity) }
                        else { BKScreenRegistry.screen(for: destination, context: context).frame(minHeight: 0, maxHeight: .infinity) }
                        // Every dock function stays under every hosted screen, Harri included (it describes Workshop there).
                        BKScreenRegistry.dock(destination: harri ? .workshop : destination, context: context)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .modifier(BKNoScrollEdgeEffect())
                    .clipped()
                    .background { ZStack { BKColor.ground; BKDotGrid() } }
                    .foregroundStyle(BKColor.ink)
                    // Hosted older screens take Workbench keys, type and tint (Fable polish round 1); their own
                    // explicit styles still win, and the classic shell is untouched.
                    .environment(\.bkHosted, true)
                    .buttonStyle(BKKeyStyle())
                    .font(BKType.body())
                    .tint(BKColor.ink)
                    .accessibilityElement(children: .contain).accessibilityIdentifier("bk.content")
                    // Same saved-data load as the classic detail column (BeanieKitApp.swift): Guardian's jobs and plans.
                    .task(id: context.settings.root) { await context.settings.guardianLab().loadOnce(); await context.settings.guardianPlans().loadOnce() }
                }
                .disabled(context.showNavigator).allowsHitTesting(!context.showNavigator)
                .frame(minHeight: 0, maxHeight: .infinity)
                BKStatusLine(items: activity.statusItems())
            }
            .environment(\.bkSizeClass, WorkbenchSizeClass.forWidth(geometry.size.width))
            .environment(\.bkScreenEffects, WorkbenchScreenEffects(rawValue: effects) ?? .calm)
            .environment(\.bkOpenRoute, { select($0) })
            .environment(\.bkOpenScreen, { target in
                guard context.canNavigate() else { return }
                harri = false
                context.navigate(target)
            })
            .environmentObject(activity)
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(BKColor.rail)
        .background {
            BKWindowChrome(settings: context.settings, model: titleBar, screen: screenTitle, navigationAvailable: context.navigationAvailable,
                           openNavigator: context.openNavigator, openProjectDetails: openProjectDetails).frame(width: 0, height: 0)
        }
        .onChange(of: context.selection.wrappedValue) { harri = false }
        .onChange(of: context.navigationTick) { harri = false }
        .task(id: context.settings.projectScopeKey) { activity.configure(settings: context.settings) }
    }
}

/// Live values for the title bar controls, which are hosted in the window toolbar (a separate SwiftUI tree).
@MainActor final class BKTitleBarModel: ObservableObject {
    @Published var screen = ""
    @Published var navigationAvailable = true
    var openNavigator: () -> Void = {}
    var openProjectDetails: () -> Void = {}
}

/// Title bar controls (spec section 4): project picker, breadcrumb, pinstripe drag area, screen finder, Stop. Never wraps.
private struct BKTitleBarControls: View {
    @ObservedObject var model: BKTitleBarModel
    @ObservedObject var settings: WorkspaceSettings

    var body: some View {
        HStack(spacing: BKSpace.s10) {
            ProjectSelector(openDetails: { model.openProjectDetails() })
                .menuStyle(.button).buttonStyle(BKKeyStyle(kind: .small)).menuIndicator(.visible).focusEffectDisabled()
                .fixedSize() // the selector's own label caps itself at 230 pt
                .help("Project: \(settings.currentProjectTitle)")
            Text("/").font(BKType.body()).foregroundStyle(BKColor.mute).accessibilityHidden(true)
            Text(model.screen).font(BKType.body()).foregroundStyle(BKColor.ink).lineLimit(1).truncationMode(.tail)
                .frame(minWidth: 40, alignment: .leading).layoutPriority(1).help(model.screen)
                .accessibilityLabel("Current screen: \(model.screen)").accessibilityIdentifier("bk.breadcrumb")
            BKPinstripe().frame(minWidth: BKSpace.s12, maxWidth: .infinity).frame(height: 13).layoutPriority(-1)
            Button(action: { model.openNavigator() }) {
                HStack(spacing: BKSpace.s6) {
                    Text("Find screen")
                    Text("⌘K").font(BKType.shortcut).foregroundStyle(BKColor.ink2)
                }
            }
            .bkKey(.small).disabled(!model.navigationAvailable).fixedSize()
            .accessibilityLabel("Find a screen").accessibilityIdentifier("bk.findScreen")
            BKGlobalStops(settings: settings).fixedSize().padding(.trailing, BKSpace.s6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain).accessibilityLabel("Title bar")
    }
}

/// Stop keys (rule 4): exactly the existing global stops with their existing enablement, in the Workbench style.
private struct BKGlobalStops: View {
    @ObservedObject var settings: WorkspaceSettings
    var body: some View {
        HStack(spacing: BKSpace.s8) {
            BKRoundtableStopKey(library: settings.roundtableLibrary())
            SourcePatchGlobalStop(worker: settings.sourcePatchWorker()).bkKey(.stopSmall)
            if let multi = settings.multiFileWorker() { MultiWorkGlobalStop(worker: multi).bkKey(.stopSmall) }
        }
    }
}

/// The Workspace menu's "Stop Roundtable run" as a key: shown only while it is enabled (`liveRunning`).
private struct BKRoundtableStopKey: View {
    @ObservedObject var library: RoundtableLibrary
    var body: some View {
        if library.liveRunning {
            Button("Stop Roundtable run") { library.cancelLive() }.bkKey(.stopSmall)
                .help("Stops the running Roundtable, as Workspace › Stop Roundtable run does")
                .accessibilityIdentifier("bk.stopRoundtable")
        }
    }
}

/// Pinstripe filler from the reference renders; it is also the window's drag area.
private struct BKPinstripe: View {
    var body: some View {
        ZStack {
            Canvas { context, size in
                var y: CGFloat = 0
                while y < size.height {
                    context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(BKColor.line))
                    y += 3
                }
            }
            BKDragArea()
        }.accessibilityHidden(true)
    }
}

/// An empty area that moves the window when dragged (macOS 14 has no WindowDragGesture).
private struct BKDragArea: NSViewRepresentable {
    final class DragView: NSView { override var mouseDownCanMoveWindow: Bool { true } }
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}
}

/// Window chrome for the Workbench: a unified toolbar so the real traffic lights sit centred in a 52 pt bar.
/// The bar's controls are one toolbar item hosting SwiftUI, because a toolbar takes every click in its strip;
/// SwiftUI drawn underneath it would never receive them. The item stretches to the window width.
struct BKWindowChrome: NSViewRepresentable {
    let settings: WorkspaceSettings
    @ObservedObject var model: BKTitleBarModel
    let screen: String
    let navigationAvailable: Bool
    let openNavigator: () -> Void
    let openProjectDetails: () -> Void

    static let barItem = NSToolbarItem.Identifier("bk.titleBar")

    @MainActor final class Anchor: NSView, NSToolbarDelegate {
        var settings: WorkspaceSettings?
        var model: BKTitleBarModel?
        private var hosting: NSView?
        private var widthConstraint: NSLayoutConstraint?
        private var resizeObserver: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil, let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver); self.resizeObserver = nil }
            DispatchQueue.main.async { [weak self] in self?.configure() }
        }
        func configure() {
            guard let window else { return }
            // A project switch rebuilds the shell (`.id(projectScopeKey)`) and with it this anchor and its model, so a bar
            // left by the previous anchor would keep the old model: rebuild it whenever another anchor made it.
            if window.toolbar?.identifier != "bk.workbench" || window.toolbar?.delegate !== self {
                let toolbar = NSToolbar(identifier: "bk.workbench")
                toolbar.delegate = self
                toolbar.displayMode = .iconOnly
                toolbar.allowsUserCustomization = false
                window.toolbar = toolbar
            }
            if window.toolbarStyle != .unified { window.toolbarStyle = .unified }
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            if !window.styleMask.contains(.fullSizeContentView) { window.styleMask.insert(.fullSizeContentView) }
            if resizeObserver == nil {
                resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.updateWidth() }
                }
            }
            updateWidth()
        }
        private func updateWidth() {
            guard let window, let widthConstraint else { return }
            // Room for the traffic lights on the left and the toolbar's own margins.
            widthConstraint.constant = max(400, window.frame.width - 104)
        }
        func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [BKWindowChrome.barItem] }
        func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [BKWindowChrome.barItem] }
        func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
            guard id == BKWindowChrome.barItem, let settings, let model else { return nil }
            let item = NSToolbarItem(itemIdentifier: id)
            let view = NSHostingView(rootView: BKTitleBarControls(model: model, settings: settings).environmentObject(settings).preferredColorScheme(.dark))
            view.sizingOptions = []
            view.translatesAutoresizingMaskIntoConstraints = false
            let width = view.widthAnchor.constraint(equalToConstant: 900)
            width.isActive = true
            view.heightAnchor.constraint(equalToConstant: 36).isActive = true
            widthConstraint = width; hosting = view
            item.view = view
            item.isBordered = false
            item.visibilityPriority = .high
            item.label = "Title bar"
            updateWidth()
            return item
        }
    }

    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.settings = settings; anchor.model = model
        return anchor
    }
    func updateNSView(_ view: Anchor, context: Context) {
        let model = model, screen = screen, available = navigationAvailable, open = openNavigator, details = openProjectDetails
        model.openNavigator = open; model.openProjectDetails = details
        // Publish outside SwiftUI's update pass.
        DispatchQueue.main.async {
            if model.screen != screen { model.screen = screen }
            if model.navigationAvailable != available { model.navigationAvailable = available }
            view.configure()
        }
    }
}

/// Rail (spec section 4): Dashboard, Work, Roundtable, Studio, Guardian; Settings at the bottom.
private struct BKRail: View {
    let current: BKRoute?
    @ObservedObject var activity: BKActivityModel
    let select: (BKRoute) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: BKSpace.s4) {
            HStack(spacing: BKSpace.s8) {
                PixelNavigationIcon(glyph: .dashboard, framed: false).frame(width: 32, height: 32).accessibilityHidden(true)
                Text("BEANIEKIT").font(BKType.pixelSmall).tracking(1).foregroundStyle(BKColor.ink).lineLimit(1).fixedSize()
            }
            .padding(.bottom, BKSpace.s16).accessibilityElement(children: .ignore).accessibilityLabel("BeanieKit")
            ForEach(BKRoute.rail) { item in
                Button { select(item) } label: {
                    HStack(spacing: BKSpace.s10) {
                        PixelNavigationIcon(glyph: item.glyph, framed: false).frame(width: 24, height: 24).accessibilityHidden(true)
                        Text(item.title).font(BKType.body(BKSize.chat)).lineLimit(1)
                    }
                }
                .buttonStyle(BKRailItemStyle(selected: current == item))
                .accessibilityLabel(item.title)
                .accessibilityValue(current == item ? "Current screen" : "")
                .accessibilityAddTraits(current == item ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("bk.rail.\(item.rawValue)")
            }
            Spacer(minLength: BKSpace.s12)
            BKHarriCard(activity: activity, selected: current == .harri) { select(.harri) }
                .padding(.bottom, BKSpace.s8)
            SettingsLink {
                HStack(spacing: BKSpace.s8) {
                    Text("Settings").font(BKType.body(BKSize.smallLarge))
                    Text("⌘,").font(BKType.shortcut).padding(.horizontal, 5)
                        .overlay(Rectangle().strokeBorder(BKColor.control, lineWidth: 1))
                }
            }
            .buttonStyle(BKRailItemStyle(selected: false, compact: true))
            .accessibilityLabel("Settings").accessibilityIdentifier("bk.rail.settings")
        }
        .padding(.vertical, BKSpace.s14).padding(.horizontal, BKSpace.s12)
        .frame(width: BKLayout.rail, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(BKColor.rail)
        .overlay(alignment: .trailing) { Rectangle().fill(BKColor.line).frame(width: 1) }
        .accessibilityElement(children: .contain).accessibilityLabel("Main")
    }
}

private struct BKRailItemStyle: ButtonStyle {
    let selected: Bool
    var compact = false
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, selected: selected, compact: compact) }
    private struct Face: View {
        let configuration: Configuration
        let selected: Bool
        let compact: Bool
        @State private var hover = false
        @Environment(\.isFocused) private var focused
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .foregroundStyle(!enabled ? BKColor.mute : selected || hover ? BKColor.ink : BKColor.ink2)
                .padding(.vertical, compact ? BKSpace.s6 : 7).padding(.horizontal, compact ? BKSpace.s8 : BKSpace.s10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(selected || (hover && enabled) ? BKColor.raised : .clear)
                .overlay { Rectangle().strokeBorder(selected ? BKColor.control : .clear, lineWidth: 1) }
                .offset(y: configuration.isPressed ? 1 : 0)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
                .bkFocusRing(focused)
                .transaction { $0.animation = nil }
        }
    }
}

/// Status line items from stored or on-disk facts only (truth map, Shell): CLI found on disk, a remembered
/// usage limit, and the live runs this app is driving (`ActivityFeed.liveProviders`). No Keychain read, no network
/// call, no live call at launch.
enum BKProviderStatus {
    static func items(now: Date = Date(), live: ActivityFeed.LiveProviders = .init()) -> [BKStatusLine.Item] {
        let found = LiveExecutables.discover()
        var items = [item(.claude, name: "Claude", path: found.claude, now: now, live: live),
                     item(.codex, name: "Codex", path: found.codex, now: now, live: live)]
        // A live run whose provider the shell cannot tell gets one neutral item instead of a provider's LED.
        if !live.unattributed.isEmpty {
            let names = live.unattributed.count == 1 ? live.unattributed[0]
                : live.unattributed.dropLast().joined(separator: ", ") + " and " + live.unattributed.last!
            items.append(.init(id: "live", signal: .running, name: names, detail: "a run is live",
                               words: "Running now in this app; which provider it uses is not shown"))
        }
        return items
    }
    private static func item(_ provider: TableProvider, name: String, path: String, now: Date, live: ActivityFeed.LiveProviders) -> BKStatusLine.Item {
        if let limit = TableQuotaStore.shared.limit(provider, now: now) {
            let detail = limit.until.map { "limit reached until \(TableFailureText.dateText($0))" } ?? "limit reached recently"
            return .init(id: provider.rawValue, signal: .off, name: name, detail: detail, words: "Usage limit reached", limitReached: true)
        }
        if path.isEmpty { return .init(id: provider.rawValue, signal: .off, name: name, detail: "CLI not found", words: "Not found on this Mac") }
        if live.running.contains(provider) {
            return .init(id: provider.rawValue, signal: .running, name: name, detail: "running now",
                         words: "Running now: a call in a run this app is driving")
        }
        // Seated in a live run but no call in flight: still "nothing running" for this provider, so the ok square.
        if live.seated.contains(provider) {
            return .init(id: provider.rawValue, signal: .ok, name: name, detail: "in a live run",
                         words: "Seated in a run this app is driving, no call right now")
        }
        return .init(id: provider.rawValue, signal: .ok, name: name, detail: "CLI found", words: "Found on this Mac, not checked live")
    }
}

/// macOS 26 extends scroll content under a toolbar with a fading edge effect; the Workbench has no blur or
/// gradients (spec section 3), so hosted scroll views stop at their pane.
struct BKNoScrollEdgeEffect: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) { content.scrollEdgeEffectHidden(true, for: .all) } else { content }
    }
}
