import SwiftUI
import BeanieKitCore
import Combine

/// Own-window presentation state, never a permission or executor guard.
@MainActor final class WorkshopNavigationWindow: ObservableObject {
    weak var window: NSWindow?
    @Published private(set) var sheetPresented = false
    private var observers: [AnyCancellable] = []
    func attach(_ window: NSWindow?) {
        guard self.window !== window else { return }
        observers = []; self.window = window
        sheetPresented = window?.attachedSheet != nil
        guard let window else { return }
        observers = [
            NotificationCenter.default.publisher(for: NSWindow.willBeginSheetNotification, object: window)
                .sink { [weak self] _ in self?.sheetPresented = true },
            NotificationCenter.default.publisher(for: NSWindow.didEndSheetNotification, object: window)
                .sink { [weak self] _ in self?.sheetPresented = false }
        ]
    }
}
struct WorkshopWindowReader: NSViewRepresentable {
    let reference: WorkshopNavigationWindow
    func makeNSView(context: Context) -> Anchor { Anchor(reference: reference) }
    func updateNSView(_ view: Anchor, context: Context) {}
    final class Anchor: NSView {
        let reference: WorkshopNavigationWindow
        init(reference: WorkshopNavigationWindow) { self.reference = reference; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("Not used") }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Publish outside SwiftUI's current layout pass.
            DispatchQueue.main.async { [weak self] in guard let self else { return }; self.reference.attach(self.window) }
        }
    }
}

struct WorkshopTitleButton: View {
    let destination: Destination
    let expanded: Bool
    let open: () -> Void
    @Environment(\.workshopMotion) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var hover = false
    var body: some View {
        Button(action: open) {
            HStack(spacing: 9) {
                PixelNavigationIcon(glyph: .dashboard, framed: false).frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text("BEANIEKIT").font(.custom(WorkshopPixelFont.name, size: 12)).foregroundStyle(WorkshopTheme.brass)
                    Text(destination.title).font(WorkshopType.caption).lineLimit(1).accessibilityIdentifier("workshop.windowTitle")
                }
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold))
                    .rotationEffect(.degrees(expanded ? 180 : 0)).foregroundStyle(WorkshopTheme.teal)
            }.padding(.horizontal, 10).padding(.vertical, 4)
                .background(PixelPanelShape().fill(hover || expanded ? WorkshopTheme.raised : WorkshopTheme.surface))
                .overlay { PixelPanelShape().stroke(hover || expanded ? WorkshopTheme.teal : WorkshopTheme.raised, lineWidth: 1) }
        }.buttonStyle(.plain).onHover { hover = $0 }
            .animation(motion && !reduced ? .easeOut(duration: 0.15) : nil, value: hover)
            .animation(motion && !reduced ? .easeOut(duration: 0.15) : nil, value: expanded)
            .help("Go to a screen (⌘K)").accessibilityLabel("Go to a screen")
            .accessibilityValue(destination.title).accessibilityIdentifier("workshop.navigator")
    }
}

struct WorkshopNavigator: View {
    let current: Destination
    let navigate: (Destination) -> Void
    let close: () -> Void
    @State private var navigation: WorkshopNavigation
    @State private var hovered: Destination?
    @FocusState private var searchFocused: Bool
    @Environment(\.workshopMotion) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var resultsHeight: CGFloat { CGFloat(min(320, max(88, navigation.results.count * 58 + 4))) }
    init(current: Destination, navigate: @escaping (Destination) -> Void, close: @escaping () -> Void) {
        self.current = current; self.navigate = navigate; self.close = close
        _navigation = State(initialValue: WorkshopNavigation(current: current))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                BKSectionLabel(text: "Go to a screen")
                Spacer()
                Button("Close", action: close).keyboardShortcut(.cancelAction).bkKey(.small).accessibilityIdentifier("navigation.close")
            }
            searchField
                .focused($searchFocused)
                .accessibilityLabel("Find a screen").accessibilityIdentifier("navigation.query")
                .onSubmit { openSelected() }
                .onKeyPress(.downArrow) { navigation.move(forward: true); return .handled }
                .onKeyPress(.upArrow) { navigation.move(forward: false); return .handled }
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 4) {
                        if navigation.results.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("No screens found").font(WorkshopType.heading)
                                Text("Try Harri, models, source or a screen name.").foregroundStyle(WorkshopTheme.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(16).accessibilityIdentifier("navigation.empty")
                        }
                        ForEach(navigation.results) { destination in
                            Button { navigate(destination) } label: {
                                HStack(spacing: 12) {
                                    PixelNavigationIcon(glyph: destination.pixelGlyph).frame(width: 34, height: 34)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(shownTitle(destination)).font(BKType.bold(BKSize.body))
                                        Text(destination.hint).font(BKType.small).foregroundStyle(BKColor.ink2)
                                    }
                                    Spacer(minLength: 4)
                                    if destination == current {
                                        Text("HERE").font(BKType.mono(BKSize.label))
                                            .foregroundStyle(BKColor.ink2)
                                    }
                                }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                    .background { Rectangle().fill(destination == navigation.selected || destination == hovered ? BKColor.raised : BKColor.surface) }
                                    .overlay {
                                        if destination == navigation.selected {
                                            Rectangle().strokeBorder(BKColor.control, lineWidth: 1)
                                                .overlay(alignment: .leading) { Rectangle().fill(BKColor.ink).frame(width: 3) }
                                        }
                                    }
                            }.buttonStyle(.plain).id(destination).accessibilityIdentifier("navigation.route.\(destination.id)")
                                .accessibilityLabel(shownTitle(destination)).accessibilityValue(destination == navigation.selected ? "Selected" : "")
                                .onHover { if $0 { hovered = destination } else if hovered == destination { hovered = nil } }
                        }
                    }.padding(1)
                }.frame(height: resultsHeight)
                    .onChange(of: navigation.selected) {
                        if let selected = navigation.selected { scroll.scrollTo(selected, anchor: .center) }
                    }
                    .onAppear { scroll.scrollTo(current, anchor: .center) }
            }
            Text("↑ ↓ Select     Return Open     Esc Close").font(BKType.small).foregroundStyle(BKColor.mute)
        }.padding(18).frame(width: 450)
            .background { Rectangle().fill(BKColor.surface) }
            .overlay { Rectangle().strokeBorder(BKColor.control, lineWidth: 1).allowsHitTesting(false) }
            .foregroundStyle(WorkshopTheme.ink)
            .accessibilityElement(children: .contain).accessibilityLabel("Screen finder")
            .defaultFocus($searchFocused, true)
            .task { await Task.yield(); if !Task.isCancelled { searchFocused = true } }
            .onExitCommand(perform: close)
            .animation(motion && !reduced ? .easeOut(duration: 0.12) : nil, value: navigation.selected)
            .animation(motion && !reduced ? .easeOut(duration: 0.12) : nil, value: navigation.results.count)
    }
    private var searchField: some View {
        TextField("Search screens, Harri, models, source…", text: Binding(get: { navigation.query }, set: { navigation.search($0) }))
            .textFieldStyle(.plain).font(BKType.body(BKSize.chat))
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(BKColor.ground)
            .overlay { Rectangle().strokeBorder(searchFocused ? BKColor.ink : BKColor.control, lineWidth: 1) }
            .focusEffectDisabled()
    }
    /// The Workbench lists screens by the rail's names ("Roundtable", "Guardian"); the stored raw values keep theirs.
    private func shownTitle(_ destination: Destination) -> String {
        if destination.canonical == .workshop { return destination.shownTitle }
        guard let owner = BKRoute.owner(of: destination), owner.destination == destination.canonical else { return destination.title }
        return owner.title
    }
    private func openSelected() { if let selected = navigation.selected { navigate(selected) } }
}
