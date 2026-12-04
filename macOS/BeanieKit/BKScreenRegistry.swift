import SwiftUI
import BeanieKitCore

/// Workbench routes (design spec section 4). The rail shows Dashboard, Work, Roundtable and Guardian; the other
/// existing screens stay reachable through ⌘K and the Workspace menu. Studio is hidden until it is built (owner
/// decision of 2026-11-28).
extension Destination {
    /// The name a screen goes by. The Workbench calls the Workshop screen "Appearance", like Harri's Appearance key,
    /// the dock and ⌘K (owner decision, 2026-12-01). The classic shell and stored route identities keep "Workshop".
    var shownTitle: String { canonical == .workshop ? "Appearance" : title }
}

enum BKRoute: String, CaseIterable, Identifiable {
    case dashboard, work, roundtable, guardian, harri
    var id: String { rawValue }

    static let rail: [BKRoute] = [.dashboard, .work, .roundtable, .guardian]

    var title: String {
        switch self {
        case .dashboard: return "Dashboard"
        case .work: return "Work"
        case .roundtable: return "Roundtable"
        case .guardian: return "Guardian"
        case .harri: return "Harri"
        }
    }
    /// The existing screen a rail item opens; nil for Harri.
    var destination: Destination? {
        switch self {
        case .dashboard: return .dashboard
        case .work: return .agents
        case .roundtable: return .roundtable
        case .harri: return nil
        case .guardian: return .guardian
        }
    }
    var glyph: WorkshopPixelGlyph {
        switch self {
        case .dashboard: return .dashboard
        case .work: return Destination.agents.pixelGlyph
        case .roundtable: return Destination.roundtable.pixelGlyph
        case .harri: return .creative
        case .guardian: return Destination.guardian.pixelGlyph
        }
    }
    /// The rail item that owns a screen, so the rail can mark it. Table belongs to Roundtable.
    static func owner(of destination: Destination) -> BKRoute? {
        switch destination.canonical {
        case .dashboard: return .dashboard
        case .agents: return .work
        case .roundtable, .table: return .roundtable
        case .guardian: return .guardian
        default: return nil
        }
    }
}

/// Everything a hosted screen needs from the root view. The root keeps its guards (navigation, sheets,
/// project scope, feeds, Stop and Quit); the registry only decides which view fills the content area.
struct BKScreenContext {
    let settings: WorkspaceSettings
    let selection: Binding<Destination?>
    let helpTarget: HelpNavigation?
    let showCreativeTeam: Binding<Bool>
    let showSingleFile: Binding<Bool>
    let showWebsiteAudit: Binding<Bool>
    let motionRequested: Binding<Bool>
    let expression: Binding<ButlerExpression>
    let gesture: Binding<ButlerGesture?>
    let activity: ButlerSignal
    /// Guarded navigation from the root view (refuses under a sheet, during Quit, or while the finder is open).
    let navigate: (Destination) -> Void
    let canNavigate: () -> Bool
    let navigationAvailable: Bool
    let openNavigator: () -> Void
    let showNavigator: Bool
    /// Changes on every accepted navigation (⌘1/2/3, ⌘K, links), also to the screen already selected.
    let navigationTick: Int
    let openGuardianHelp: (GuardianAction) -> Void
}

/// Screen registry (speed plan, stage S3). New screens plug in here and in their own `BK*Screen.swift`;
/// `BeanieKitApp.swift` is not edited for them. In S3 every route hosts the existing screen unchanged.
enum BKScreenRegistry {
    @MainActor @ViewBuilder
    static func screen(for destination: Destination, context c: BKScreenContext) -> some View {
        let settings = c.settings
        switch destination {
        case .dashboard: BKDashboardScreen()
        case .creative, .workshop: CreativeStudioView(kits: settings.creativeKits(), worker: settings.implementationWorker(), openRoundtable: { c.showCreativeTeam.wrappedValue = true }, allowsTeam: settings.currentProject == nil, showsPageHeader: true).id(settings.root)
        case .roundtable, .table: BKRoundtableScreen(context: c, library: settings.roundtableLibrary()).id(settings.root)
        case .projects:
            VStack(alignment: .leading, spacing: 0) {
                BKPageHeader(title: "Projects", subtitle: "Open project details from the project selector above.")
                Spacer(minLength: 0)
            }
        case .web, .agents: ProjectWorkArea(worker: settings.sourcePatchWorker(), multi: settings.multiFileWorker(), showSingleFile: c.showSingleFile, showWebsiteAudit: c.showWebsiteAudit).id(settings.root)
        case .toolbox: ToolboxView()
        case .guardian: GuardianWorkspaceView(lab: settings.guardianLab(), plans: settings.guardianPlans(), target: c.helpTarget).id(settings.root)
        }
    }

    /// The Butler dock under every hosted screen, as in the classic shell (S4 moves it into the Harri card).
    @MainActor
    static func dock(destination: Destination, context c: BKScreenContext) -> some View {
        ButlerDock(lab: c.settings.guardianLab(), motionRequested: c.motionRequested, expression: c.expression, gesture: c.gesture,
                   title: "Harri", activity: c.activity, destination: destination, openCreative: { c.selection.wrappedValue = .workshop },
                   openPage: { if let page = Destination(rawValue: $0) { c.navigate(page) } }, navigate: c.openGuardianHelp)
            .id(c.settings.root).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
    }
}

/// Harri (build plan S4): the feed, and under Appearance the same Workshop view the classic shell and ⌘3 show, unchanged.
extension BKScreenRegistry {
    @MainActor @ViewBuilder
    static func harri(context c: BKScreenContext) -> some View {
        let settings = c.settings
        BKHarriScreen {
            CreativeStudioView(kits: settings.creativeKits(), worker: settings.implementationWorker(), openRoundtable: { c.showCreativeTeam.wrappedValue = true }, allowsTeam: settings.currentProject == nil, showsPageHeader: false).id(settings.root)
        }
    }
}

