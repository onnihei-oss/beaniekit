import Foundation

/// Screen identity only. This model has no storage, execution or approval capability.
public enum WorkshopDestination: String, CaseIterable, Identifiable, Sendable {
    case dashboard = "Dashboard", roundtable = "The Roundtable", table = "Table", projects = "Projects"
    case creative = "Creative Studio", web = "Web Studio", agents = "Agent Studio"
    case toolbox = "Toolbox", guardian = "Storage Guardian", workshop = "Workshop"
    public var id: String { rawValue }
    /// Keep historical route identities readable; only these seven destinations
    /// are presented. Redirects change presentation, never stored work or approval.
    public var canonical: Self { self == .creative ? .workshop : self == .web ? .agents : self == .projects ? .dashboard : self }
    public var title: String { canonical == .agents ? "Work" : canonical.rawValue }
    public static let workbench: [Self] = [.dashboard, .roundtable, .table, .agents]
    public static let studios: [Self] = []
    public static let workspaceTools: [Self] = [.toolbox, .guardian, .workshop]
    public static var navigationOrder: [Self] { workbench + studios + workspaceTools }
    public var hint: String {
        switch self {
        case .dashboard: return "Project overview and recent sessions"
        case .roundtable: return "Plan and review work in a project"
        case .table: return "Drafters, reviewers and an editor write one answer"
        case .projects: return "Goals, decisions and project memory"
        case .creative: return "UI design, Harri and appearance previews"
        case .web: return "Website tools and team planning preview"
        case .agents: return "Give an agent a task; review its proposed changes"
        case .toolbox: return "Skills, plugins and agent behavior"
        case .guardian: return "Selected-folder scans · cleanup workflow unfinished"
        case .workshop: return "Customize BeanieKit's interface and Harri"
        }
    }
    private var keywords: String {
        switch self {
        case .dashboard: return "home overview recent resume projects context brief"
        case .roundtable: return "models ai chat discussion codex claude qwen local brainstorm"
        case .table: return "chairs seats drafters editor auditor run history approval pause resume receipt"
        case .projects: return "tasks criteria follow up history"
        case .creative: return "animation expressions gestures pixel art character style font"
        case .web: return "site browser html"
        case .agents: return "agent studio creative work website web studio browser html source code swift compile implementation diff worker"
        case .toolbox: return "plugins mcp catalog behavior skills"
        case .guardian: return "archive copy restore storage scanner cleanup tidy duplicate downloads review videos images diagnostics"
        case .workshop: return "beaniekit ui butler harri design animation expressions gestures pixel art character style font creative studio health troubleshooting help"
        }
    }
    private static func normalized(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
    public static func matching(_ query: String) -> [Self] {
        let query = normalized(String(query.prefix(256))).trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = allCases.first(where: { normalized($0.rawValue) == query }) { return [exact.canonical] }
        let tokens = query.split(whereSeparator: { $0.isWhitespace })
        let matches = navigationOrder.filter { screen in
            let text = normalized(screen.title + " " + screen.hint + " " + screen.keywords)
            return tokens.allSatisfy { text.contains($0) }
        }
        // Title-prefix matches first; preserve the existing route order within each group.
        guard !query.isEmpty else { return matches }
        return matches.filter { normalized($0.title).hasPrefix(query) }
            + matches.filter { !normalized($0.title).hasPrefix(query) }
    }
}

/// Ephemeral keyboard selection, reset each time the navigator opens.
public struct WorkshopNavigation: Equatable, Sendable {
    public private(set) var query = ""
    public private(set) var selected: WorkshopDestination?
    public var results: [WorkshopDestination] { WorkshopDestination.matching(query) }
    public init(current: WorkshopDestination) { selected = current.canonical }
    public mutating func search(_ text: String) {
        query = String(text.prefix(256))
        if selected.map({ results.contains($0) }) != true { selected = results.first }
    }
    public mutating func select(_ destination: WorkshopDestination) {
        guard results.contains(destination) else { return }
        selected = destination
    }
    public mutating func move(forward: Bool) {
        let visible = results
        guard !visible.isEmpty else { selected = nil; return }
        guard let selected, let index = visible.firstIndex(of: selected) else {
            self.selected = forward ? visible.first : visible.last; return
        }
        self.selected = visible[(index + (forward ? 1 : visible.count - 1)) % visible.count]
    }
}
