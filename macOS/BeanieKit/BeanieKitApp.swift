import SwiftUI
import AppKit
import BeanieKitCore

@main
struct BeanieKitApp: App {
    @StateObject private var settings = WorkspaceSettings()
    @NSApplicationDelegateAdaptor(BeanieKitLifecycle.self) private var lifecycle
    var body: some Scene {
        WindowGroup("BeanieKit") {
            RootView().environmentObject(settings).disabled(settings.terminating)
                .frame(minWidth: 980, minHeight: 700)
                .preferredColorScheme(.dark)
                .groupBoxStyle(WorkshopPanelStyle()).font(WorkshopType.body).buttonBorderShape(.roundedRectangle(radius: 3))
                .onAppear {
                    lifecycle.settings = settings
                    BKNoticeDelegate.install()
                    settings.checkEngineDrift()
                    NSApplication.shared.setActivationPolicy(.regular)
                    NSApplication.shared.activate(ignoringOtherApps: true)
                }
        }
        .windowToolbarStyle(.unifiedCompact)
        .windowStyle(.hiddenTitleBar)
        .commands { WorkshopCommands(settings: settings) }
        Settings {
            SettingsRoot().environmentObject(settings).preferredColorScheme(.dark).modifier(SettingsLook())
        }
        Window("Component gallery", id: BKGalleryWindow.id) { BKGalleryView() }.defaultSize(width: 1100, height: 860)
    }
}

@MainActor
final class WorkspaceSettings: ObservableObject {
    @Published private(set) var root: String
    @Published var error = ""
    /// Checked once per change of folder (launch, retry, choose), not on every render.
    @Published private(set) var workspaceFolderFound = false
    /// True when this folder was picked by hand with "Choose folder…" (nothing else found one), not found automatically.
    @Published private(set) var chosenByHand = false
    @Published var terminating = false
    /// Set at launch when the checkout's HEAD differs from the commit this app was built from; dismissible.
    @Published var driftNotice = ""
    /// Compares the build commit in Info.plist with the checkout's HEAD, off the main thread. A build without the key shows nothing.
    func checkEngineDrift() {
        guard let built = Bundle.main.object(forInfoDictionaryKey: EngineDrift.commitKey) as? String, !root.isEmpty else { return }
        let folder = URL(fileURLWithPath: root)
        Task.detached(priority: .utility) {
            let notice = EngineDrift.notice(builtCommit: built, root: folder)
            await MainActor.run { if let notice { self.driftNotice = notice } }
        }
    }
    @Published private(set) var projectCatalog=WorkspaceProjectCatalog()
    @Published private(set) var projectContextReady=false
    @Published private(set) var projectCatalogLoaded=false
    @Published var projectTaskDrafts:[String:String]=[:]
    @Published private(set) var switchingProject=false
    var currentProject: WorkspaceProject? {projectCatalog.selected}
    var currentProjectTitle: String {currentProject.map {projectCatalog.displayName(for:$0)} ?? "Earlier workspace"}
    var projectScopeKey: String {root+"/"+(projectCatalog.selectedID?.uuidString ?? "earlier-workspace")}
    var hasUnsavedTaskEdits: Bool {multiLibraries.values.contains {$0.hasEdits}}
    private var unresolvedProjectWork: Bool {hasPendingLive || hasUnsavedTaskEdits || libraries.values.contains {$0.busy || $0.hasUnsavedChanges}}
    func loadProjectContext() async {
        let expectedRoot=root
        do {
            let loaded=try await RoundtableStore(root:URL(fileURLWithPath:expectedRoot)).projectCatalog()
            try Task.checkCancellation()
            guard root==expectedRoot else {return}
            projectCatalog=loaded;projectCatalogLoaded=true
            if let id=loaded.selectedID {_ = try await RoundtableStore(root:URL(fileURLWithPath:expectedRoot),projectID:id).list()}
            try Task.checkCancellation()
            guard root==expectedRoot else {return}
            projectCatalog=loaded;projectContextReady=true
            sourcePatchWorker().activateContext();multiFileWorker()?.activateContext();roundtableLibrary().resumeProjectContext();error=""
        } catch {if !Task.isCancelled,root==expectedRoot {projectContextReady=false;self.error=error.localizedDescription}}
    }
    func switchProject(_ id: UUID?, adding project: WorkspaceProject? = nil) async {
        guard projectCatalogLoaded,!switchingProject,!terminating else {return}
        guard !unresolvedProjectWork else {error="Save your Roundtable edits and Work task and Toolbox edits, then finish or save current work before switching projects. Unrun source task text stays in memory for its project.";return}
        guard !NSApp.windows.contains(where: {$0.attachedSheet != nil}) else {error="Close the current review or editor before switching projects.";return}
        if project == nil, id==projectCatalog.selectedID, projectContextReady {return}
        let original=projectCatalog,expectedRoot=root
        let sourceContexts=sourceLibraries.values.filter { $0.contextActive }
        let multiContexts=multiLibraries.values.filter {$0.contextActive}
        let roundtableContexts=libraries.values.filter { $0.contextActive }
        switchingProject=true
        for worker in sourceContexts {worker.suspendContext()}
        for worker in multiContexts {worker.suspendContext()}
        for library in roundtableContexts {library.suspendProjectContext()}
        var committed=false
        defer {
            if !committed {for worker in sourceContexts {worker.resumeContext()};for worker in multiContexts {worker.resumeContext()};for library in roundtableContexts {library.resumeProjectContext()}}
            switchingProject=false
        }
        do {
            var next=original
            if let project {try project.validate();next.projects.append(project)}
            next.selectedID=id;try next.validate()
            if let id {_ = try await RoundtableStore(root:URL(fileURLWithPath:expectedRoot),projectID:id,createProjectStorage:project != nil).list()}
            try Task.checkCancellation()
            guard root==expectedRoot,projectCatalog==original,!terminating,!unresolvedProjectWork else {throw SessionStoreError.invalid("The current project changed or has unsaved work. Nothing was switched.")}
            let saved=try await RoundtableStore(root:URL(fileURLWithPath:expectedRoot)).saveProjectCatalog(next)
            // Commit succeeded: finish revocation/adoption even if cancellation
            // arrives now. No model/file action can start while presentation is disabled.
            committed=true
            for library in libraries.values {library.retireProjectContext()}
            for worker in implementationLibraries.values {worker.invalidate()}
            for kits in creativeLibraries.values {kits.dismissReview()}
            for worker in sourceLibraries.values {await worker.retireContext()}
            for worker in multiLibraries.values {await worker.retireContext()}
            guard root==expectedRoot else {projectContextReady=false;throw SessionStoreError.invalid("The engine context changed. Reload projects before continuing.")}
            projectCatalog=saved;projectContextReady=true
            sourcePatchWorker().activateContext();multiFileWorker()?.activateContext();roundtableLibrary().resumeProjectContext()
            error=""
        } catch {self.error=error.localizedDescription}
    }
    var hasPendingLive: Bool { multiLibraries.values.contains {$0.workPending} || sourceLibraries.values.contains { $0.workPending } || implementationLibraries.values.contains { $0.workPending } || creativeLibraries.values.contains { $0.busy } || libraries.values.contains { $0.liveWorkPending || $0.tableRunning } || guardianLabs.values.contains { $0.workPending } || planLibraries.values.contains { $0.workPending } }
    /// SwiftUI's busy sheet can suppress the standard terminate: action before
    /// the app delegate sees it. Queue the menu/keyboard intent here instead.
    func requestQuit() {
        guard !terminating else { return }
        guard !hasUnsavedTaskEdits else {error="Save or discard task and Toolbox edits before quitting.";return}
        guard !switchingProject else {error="Wait for the project switch to finish before quitting.";return}
        guard confirmQuitDuringRun() else { return }
        let saveFirst: Bool
        switch askSaveBeforeQuit() {
        case .cancel: return
        case .save: saveFirst = true
        case .dontSave, nil: saveFirst = false
        }
        guard hasPendingLive || saveFirst else { NSApplication.shared.terminate(nil); return }
        terminating = true
        Task {
            let saved = await finishWorkBeforeQuit(save: saveFirst)
            terminating = false
            if saved { NSApplication.shared.terminate(nil) }
            else { quitDuringRunConfirmed = false; quitUnsavedAnswered = false; if error.isEmpty { error = "Current work could not be saved. Retry saving or explicitly discard unsaved local work before quitting." } }
        }
    }
    /// Some Roundtable session has edits that were never saved.
    var hasUnsavedRoundtableEdits: Bool { libraries.values.contains { $0.hasUnsavedChanges } }
    /// Set once the owner answered the unsaved-edits question in this quit attempt, so the terminate that follows doesn't ask again.
    var quitUnsavedAnswered = false
    /// Asks "Save changes to the Roundtable session before quitting?" when a session is dirty. Nil means nothing to ask
    /// (or already answered); Cancel and Don't Save are final here, Save is carried out by `finishWorkBeforeQuit`.
    func askSaveBeforeQuit() -> QuitSaveChoice? {
        guard RoundtableQuitPolicy.step(hasUnsavedEdits: hasUnsavedRoundtableEdits, alreadyAnswered: quitUnsavedAnswered) == .ask else { return nil }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Save changes to the Roundtable session before quitting?"
        alert.informativeText = "Your edits to the session have not been saved. Don't Save quits and drops them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].setAccessibilityIdentifier("quit.save")
        alert.buttons[1].setAccessibilityIdentifier("quit.dontSave")
        alert.buttons[2].setAccessibilityIdentifier("quit.cancel")
        let choice: QuitSaveChoice
        switch alert.runModal() {
        case .alertFirstButtonReturn: choice = .save
        case .alertSecondButtonReturn: choice = .dontSave
        default: choice = .cancel
        }
        if choice == .cancel { quitDuringRunConfirmed = false }
        quitUnsavedAnswered = choice != .cancel
        return choice
    }
    /// Stops any run, then (for Save) saves every dirty Roundtable session. A failed save cancels the quit and shows the error.
    func finishWorkBeforeQuit(save: Bool) async -> Bool {
        error = ""
        if hasPendingLive, await !stopLiveBeforeQuit() { return false }
        guard save else { return true }
        for library in libraries.values where library.hasUnsavedChanges {
            await library.save()
            if library.hasUnsavedChanges {
                error = library.error.isEmpty ? "The Roundtable session could not be saved." : library.error
                return false
            }
        }
        return RoundtableQuitPolicy.continuesQuit(after: .save, saved: true)
    }
    /// A Roundtable or Table run is going (fixture runs included).
    var hasRoundtableRun: Bool { libraries.values.contains { $0.liveWorkPending || $0.tableRunning } }
    /// Set once the owner chose to stop the run, so the terminate that follows doesn't ask again.
    var quitDuringRunConfirmed = false
    /// Owner decision, 2026-12-01: quitting during a run asks first. Keep running is the default (Return).
    func confirmQuitDuringRun() -> Bool {
        guard hasRoundtableRun, !quitDuringRunConfirmed else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Quit while a run is going?"
        alert.informativeText = "Quitting stops the run for good. Calls already sent may still count against your subscription. To finish it later, press Pause, wait until the run has paused, then quit."
        alert.addButton(withTitle: "Keep running")
        alert.addButton(withTitle: "Stop run and quit")
        alert.buttons[0].setAccessibilityIdentifier("quit.keepRunning")
        alert.buttons[1].setAccessibilityIdentifier("quit.stopRun")
        quitDuringRunConfirmed = alert.runModal() == .alertSecondButtonReturn
        return quitDuringRunConfirmed
    }
    func stopLiveBeforeQuit() async -> Bool {
        let sourceActive = sourceLibraries.values.filter { $0.workPending }
        let multiActive = multiLibraries.values.filter {$0.workPending}
        let workerActive = implementationLibraries.values.filter { $0.workPending }
        let creativeActive = creativeLibraries.values.filter { $0.busy }
        let planActive = planLibraries.values.filter { $0.workPending }
        let guardianActive = guardianLabs.values.filter { $0.workPending }
        // Includes a running table: cancelLive and waitForLive cancel it and wait for its last checkpoint.
        let active = libraries.values.filter { $0.liveWorkPending || $0.tableRunning }
        // Revoke every active run before awaiting any checkpoint.
        for worker in sourceActive { worker.cancel() }
        for worker in multiActive {worker.cancel()}
        for worker in workerActive { worker.cancel() }
        for library in active { library.cancelLive() }
        for lab in guardianActive { lab.cancel() }
        for library in planActive { library.cancel() }
        for library in active { await library.waitForLive() }
        for lab in guardianActive { await lab.wait() }
        for library in planActive { await library.wait() }
        for library in creativeActive { await library.wait() }
        for worker in sourceActive { await worker.wait() }
        for worker in multiActive {await worker.wait()}
        for worker in workerActive { await worker.wait() }
        return multiActive.allSatisfy {!$0.unsaved && !$0.hasEdits} && sourceActive.allSatisfy { !$0.hasUnsavedResults } && workerActive.allSatisfy { !$0.hasUnsavedResults } && active.allSatisfy { !$0.hasUnsavedChanges || quitUnsavedAnswered } && guardianActive.allSatisfy { !$0.unsaved } && planActive.allSatisfy { !$0.saveFailed }
    }
    private var launchRoot: URL?
    private var libraries: [String: RoundtableLibrary] = [:]
    private var creativeLibraries: [String: CreativeKitLibrary] = [:]
    private var sourceLibraries: [String: SourcePatchLibrary] = [:]
    private var multiLibraries:[String:MultiFileLibrary]=[:]
    func multiFileWorker()->MultiFileLibrary? {
        guard let project=currentProject else {return nil}
        if let worker=multiLibraries[projectScopeKey] {return worker}
        let worker=MultiFileLibrary(root:URL(fileURLWithPath:root),project:project)
        multiLibraries[projectScopeKey]=worker;return worker
    }
    func sourcePatchWorker() -> SourcePatchLibrary {
        if let worker = sourceLibraries[projectScopeKey] { return worker }
        let worker = SourcePatchLibrary(root: URL(fileURLWithPath: root.isEmpty ? "/invalid-workspace" : root), project: currentProject)
        sourceLibraries[projectScopeKey] = worker; return worker
    }
    private var implementationLibraries: [String: UIImplementationLibrary] = [:]
    func implementationWorker() -> UIImplementationLibrary {
        if let worker = implementationLibraries[root] { return worker }
        let worker = UIImplementationLibrary(root: URL(fileURLWithPath: root.isEmpty ? "/invalid-workspace" : root))
        implementationLibraries[root] = worker; return worker
    }
    func creativeKits() -> CreativeKitLibrary {
        if let library = creativeLibraries[root] { return library }
        let library = CreativeKitLibrary(root: URL(fileURLWithPath: root.isEmpty ? "/invalid-workspace" : root))
        creativeLibraries[root] = library; return library
    }
    private var planLibraries: [String: GuardianPlanLibrary] = [:]
    func guardianPlans() -> GuardianPlanLibrary {
        if let library = planLibraries[root] { return library }
        let library = GuardianPlanLibrary(root: URL(fileURLWithPath: root.isEmpty ? "/invalid-workspace" : root))
        planLibraries[root] = library; return library
    }
    private var guardianLabs: [String: GuardianLab] = [:]
    func guardianLab() -> GuardianLab {
        if let lab = guardianLabs[root] { return lab }
        let lab = GuardianLab(root: URL(fileURLWithPath: root.isEmpty ? "/invalid-workspace" : root))
        guardianLabs[root] = lab; return lab
    }
    func roundtableLibrary() -> RoundtableLibrary {
        if let library = libraries[projectScopeKey] { return library }
        let library = RoundtableLibrary(root: URL(fileURLWithPath: root.isEmpty ? "/invalid-workspace" : root), project: currentProject)
        libraries[projectScopeKey] = library
        return library
    }
    init() {
        LegacyPreferences.copyIfNeeded()
        // A remembered choice that no longer validates (folder moved or incomplete) is forgotten, so it cannot hide a real problem.
        if let remembered = UserDefaults.standard.string(forKey: Workspace.chosenRootKey), (try? Workspace.validate(remembered)) == nil {
            UserDefaults.standard.removeObject(forKey: Workspace.chosenRootKey)
        }
        let found = Workspace.locate()
        chosenByHand = found.source == .chosenFolder
        BKLog.workspace.notice("BeanieKit folder found by \(found.source.rawValue, privacy: .public)")
        let detected = found.path
        let valid = try? Workspace.validate(detected)
        launchRoot = valid
        root = detected
        if let valid {
            do { root = try WorkspaceConfiguration.load(from: valid).root }
            catch {
                self.error = "Saved settings could not be loaded: \(error.localizedDescription)"
                BKLog.workspace.error("Saved settings could not be loaded")
            }
        }
        refreshFolderFound()
    }
    /// False when the BeanieKit folder (the engine and its saved data) cannot be found or is incomplete.
    private func refreshFolderFound() { workspaceFolderFound = (try? Workspace.validate(root)) != nil }
    /// Looks for the BeanieKit folder again (it may have been moved back or an external drive mounted).
    func retryLocate() async {
        let found = Workspace.locate()
        if let valid = try? Workspace.validate(found.path) {
            launchRoot = valid
            root = (try? WorkspaceConfiguration.load(from: valid).root) ?? valid.path
            error = ""
        } else {
            error = "BeanieKit still could not find its folder. Choose it yourself with Choose folder."
        }
        refreshFolderFound()
        await loadProjectContext()
    }
    func save(_ path: String) async {
        guard !switchingProject,!terminating,!unresolvedProjectWork else {error="Wait for current work to finish and save before changing workspace.";return}
        do {
            let selected = try Workspace.validate(path)
            guard selected.path != root else {error="";return}
            switchingProject=true;defer {switchingProject=false}
            let sources=sourceLibraries.values.filter {$0.contextActive},roundtables=libraries.values.filter {$0.contextActive},multi=multiLibraries.values.filter {$0.contextActive}
            for source in sources {source.suspendContext()};for library in roundtables {library.suspendProjectContext()};for worker in multi {worker.suspendContext()}
            var committed=false
            defer {if !committed {for source in sources {source.resumeContext()};for library in roundtables {library.resumeProjectContext()};for worker in multi {worker.resumeContext()}}}
            try WorkspaceConfiguration(root: selected.path).save(in: launchRoot ?? selected)
            // No folder was found at launch: remember this one for the next launch (`Workspace.locate` reads it last).
            if launchRoot == nil { launchRoot = selected; UserDefaults.standard.set(selected.path, forKey: Workspace.chosenRootKey); chosenByHand = true }
            committed=true
            for library in libraries.values {library.retireProjectContext()}
            for worker in implementationLibraries.values {worker.invalidate()}
            for kits in creativeLibraries.values {kits.dismissReview()}
            for worker in sourceLibraries.values {await worker.retireContext()}
            for worker in multiLibraries.values {await worker.retireContext()}
            projectContextReady=false;projectCatalogLoaded=false;projectCatalog=WorkspaceProjectCatalog();root = selected.path; error = ""; refreshFolderFound()
        } catch { self.error = error.localizedDescription }
    }
}

@MainActor
final class ScriptJob: ObservableObject {
    @Published var running = false
    @Published var output = "No check run yet."
    @Published var status = "Idle"
    private var task: Task<Void, Never>?
    private var revision = 0

    func run(root: String, command: PreviewCommand, completion: ((ScriptResult) -> Void)? = nil) {
        guard !running else { return }
        do {
            let request = try command.request(root: root)
            running = true; status = "Running · 30 second limit"; output = "Reading local preview…"
            let submittedRevision = revision
            task = Task {
                let result = await ScriptRunner.run(request)
                running = false; task = nil
                guard submittedRevision == revision else { return }
                output = result.displayText; status = result.status.rawValue
                completion?(result)
            }
        } catch { output = error.localizedDescription; status = "Configuration error" }
    }
    func cancel() { task?.cancel() }
    func invalidate() {
        revision += 1; task?.cancel()
        output = "Inputs changed. Run a new check for the selected inputs."; status = "Idle"
    }
}

typealias Destination = WorkshopDestination
extension WorkshopDestination {
    var symbol: String {
        switch self {
        case .dashboard: return "square.grid.2x2"
        case .roundtable: return "bubble.left.and.bubble.right"
        case .table: return "person.3.sequence"
        case .projects: return "folder.badge.gearshape"
        case .creative: return "paintpalette"
        case .web: return "globe"
        case .agents: return "person.3"
        case .toolbox: return "wrench.and.screwdriver"
        case .guardian: return "externaldrive.badge.checkmark"
        case .workshop: return "stethoscope"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var settings: WorkspaceSettings
    var body: some View {
        Group {
            if settings.projectContextReady {RootWorkspaceView().id(settings.projectScopeKey).disabled(settings.switchingProject)}
            else if !settings.workspaceFolderFound {FolderNotFoundView()}
            else {VStack(spacing:16) {Text("Opening project context…");if !settings.error.isEmpty {Text(settings.error).foregroundStyle(BKColor.state(.failed));Button("Retry") {Task {await settings.loadProjectContext()}};if settings.projectCatalogLoaded {Button("Use Earlier workspace") {Task {await settings.switchProject(nil)}};ForEach(settings.projectCatalog.projects) {project in Button("Use "+settings.projectCatalog.displayName(for:project)) {Task {await settings.switchProject(project.id)}}}}};SettingsLink {Text("Engine settings")}}.padding()}
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if !settings.driftNotice.isEmpty {
                HStack(spacing: 10) {
                    Text(settings.driftNotice).font(WorkshopType.caption).foregroundStyle(BKColor.state(.needsYou)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("engine.driftNotice")
                    Spacer(minLength: 0)
                    Button("Dismiss") { settings.driftNotice = "" }.accessibilityIdentifier("engine.driftDismiss")
                }
                .padding(.horizontal, 12).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                .background(BKColor.stateTile(.needsYou))
            }
        }
        .task(id:settings.root) {await settings.loadProjectContext()}
    }
}
/// Shown instead of an endless "Opening project context…" when BeanieKit cannot find its own folder.
struct FolderNotFoundView: View {
    @EnvironmentObject private var settings: WorkspaceSettings
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("BeanieKit folder not found").font(WorkshopType.title).accessibilityIdentifier("folder.notFound")
            Text("BeanieKit keeps its engine, your sessions and your settings in one folder on this Mac. It could not find that folder, or the folder is incomplete. Nothing was changed.")
                .font(WorkshopType.body).fixedSize(horizontal: false, vertical: true)
            if !settings.error.isEmpty {
                Text(settings.error).font(WorkshopType.caption).foregroundStyle(BKColor.state(.failed)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Choose folder…") { if let path = chooseDirectory() { Task { await settings.save(path) } } }
                    .workshopPrimary().accessibilityIdentifier("folder.choose")
                Button("Retry") { Task { await settings.retryLocate() } }.accessibilityIdentifier("folder.retry")
                SettingsLink { Text("Open Settings") }
            }
        }.padding(32).frame(maxWidth: 560, maxHeight: .infinity, alignment: .center)
    }
}
struct RootWorkspaceView: View {
    @StateObject private var reactor = ButlerReactor()
    @StateObject private var navigationWindow = WorkshopNavigationWindow()
    /// Opens Roundtable on the table (its hero) unless the owner last chose the classic Roundtable view.
    @State private var selection: Destination? = !BKRoundtableMode.prefersClassic ? .table : .roundtable
    /// Counts accepted navigations, so the Workbench leaves Harri or Studio also when the target is the screen underneath.
    @State private var navigationTick = 0
    @State private var helpTarget: HelpNavigation?
    @State private var showCreativeTeam = false
    @State private var showWebsiteAudit = false
    @State private var showSingleFile = false
    @State private var showProjectDetails = false
    @State private var showNavigator = false
    @State private var navigationPresentationID = UUID()
    @State private var motionRequested = true
    @State private var expression = ButlerExpression.happy
    @State private var gesture: ButlerGesture?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var settings: WorkspaceSettings
    // Presentation guards only; navigation never grants or transfers approval.
    @ViewBuilder private var decisionWorkPresentation:some View {
        if let multi=settings.multiFileWorker() {
            DecisionWorkPresentation(worker:multi,openWork:{openDecisionWork(multi)}).id(multi.project.id)
        }
    }
    private func openDecisionWork(_ multi:MultiFileLibrary) {
        guard !settings.terminating,settings.currentProject?.id==multi.project.id,multi.contextActive else {return}
        showSingleFile=false;showWebsiteAudit=false;selection = .agents
    }
    private var navigationAvailable: Bool { !settings.terminating && !showCreativeTeam && !navigationWindow.sheetPresented }
    private func canNavigateNow() -> Bool {
        guard let window = navigationWindow.window else { return false }
        return navigationAvailable && NSApp.modalWindow == nil && window.attachedSheet == nil && window.sheetParent == nil
    }
    private func navigate(_ destination: Destination) {
        guard canNavigateNow() else { showNavigator = false; return }
        showNavigator = false
        if destination == .projects {showProjectDetails=true;return}
        navigationTick &+= 1
        if destination == .web { showWebsiteAudit = true }
        if selection != destination.canonical { selection = destination.canonical }
    }
    private func openNavigator() {
        guard canNavigateNow() else { return }
        if showNavigator { showNavigator = false }
        else { navigationPresentationID = UUID(); showNavigator = true }
    }
    private func activityChanged() {
        gesture = nil
    }
    var body: some View {
        GeometryReader { geometry in
        workspace
        .overlay(alignment: .top) {
            if showNavigator {
                ZStack(alignment: .top) {
                BKColor.deep.opacity(0.5).contentShape(Rectangle())
                    .onTapGesture { showNavigator = false }.accessibilityHidden(true)
                WorkshopNavigator(current: selection ?? .dashboard, navigate: navigate, close: { showNavigator = false })
                    .id(navigationPresentationID).environment(\.workshopMotion, motionRequested)
                    .padding(.top, 18)
                }.clipped()
            }
        }
        .navigationTitle("BeanieKit · \((selection ?? .dashboard).shownTitle)")
        .focusedSceneValue(\.workshopRoute, WorkshopRouteAction(enabled: navigationAvailable, route: navigate))
        .focusedSceneValue(\.workshopNavigator, WorkshopNavigatorAction(enabled: navigationAvailable, open: openNavigator))
        .background { WorkshopStopCommands(library:settings.roundtableLibrary(), sourceWorker:settings.sourcePatchWorker(),multi:settings.multiFileWorker()) }
        .background { WorkshopWindowReader(reference: navigationWindow).frame(width: 0, height: 0) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { notification in
            if (notification.object as? NSWindow) === navigationWindow.window { showNavigator = false }
        }
        .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
    private var workspaceContent: some View {
        BKWorkbenchShell(context: screenContext, openProjectDetails: { showProjectDetails = true })
    }
    private var screenContext: BKScreenContext {
        BKScreenContext(settings: settings, selection: $selection, helpTarget: helpTarget, showCreativeTeam: $showCreativeTeam,
                        showSingleFile: $showSingleFile, showWebsiteAudit: $showWebsiteAudit, motionRequested: $motionRequested,
                        expression: $expression, gesture: $gesture, activity: reactor.current, navigate: navigate,
                        canNavigate: canNavigateNow, navigationAvailable: navigationAvailable, openNavigator: openNavigator,
                        showNavigator: showNavigator, navigationTick: navigationTick,
                        openGuardianHelp: { action in
                            guard GuardianAction.allCases.contains(action) else { return }
                            selection = .guardian
                            helpTarget = HelpNavigation(action: action)
                        })
    }
    private var workspaceFeeds:some View {
        workspaceContent
        .tint(WorkshopTheme.teal)
        .environment(\.workshopMotion, motionRequested)
        .environment(\.butlerExpression, reactor.current.phase == .idle ? expression : reactor.current.expression)
        .environment(\.butlerGesture, reactor.current.phase == .idle ? gesture : nil)
        .environment(\.butlerBehavior, reactor.current.behavior)
        .environmentObject(reactor)
        .background { ButlerWorkspaceFeed(library: settings.roundtableLibrary(), table: settings.roundtableLibrary().table, sourceWorker: settings.sourcePatchWorker(), worker: settings.implementationWorker(), kits: settings.creativeKits(), lab: settings.guardianLab(), plans: settings.guardianPlans()).environmentObject(reactor) }
        .background {if let multi=settings.multiFileWorker() {MultiWorkFeed(worker:multi).environmentObject(reactor)}}
        .background {decisionWorkPresentation}
    }
    private var workspace:some View {
        workspaceFeeds
        .onChange(of: reactor.current) { activityChanged() }
        .onChange(of: showCreativeTeam) { if showCreativeTeam { showNavigator = false } }
        .onChange(of: selection) { showNavigator = false; if selection != .guardian { helpTarget = nil } }
        .onChange(of: navigationWindow.sheetPresented) { if navigationWindow.sheetPresented { showNavigator = false } }
        .onChange(of: motionRequested) { if !motionRequested { gesture = nil } }
        .onChange(of: reduceMotion) { if reduceMotion { gesture = nil } }
        .transaction { transaction in if !motionRequested || reduceMotion { transaction.animation = nil; transaction.disablesAnimations = true } }
        .environment(\.workspaceProjectID,settings.currentProject?.id)
        .sheet(isPresented:$showProjectDetails) {
            VStack(spacing:0) {
                HStack {Text(settings.currentProjectTitle).font(WorkshopType.heading);Spacer();Button("Close") {showProjectDetails=false}.keyboardShortcut(.cancelAction).accessibilityIdentifier("project.detailsClose")}.padding()
                if let project=settings.currentProject {Text("Folder reference: "+project.folder).font(WorkshopType.caption).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal).accessibilityIdentifier("project.detailsFolder")}
                projectDetails
            }.frame(width:850,height:700).environment(\.workspaceProjectID,settings.currentProject?.id)
        }
        .sheet(isPresented: $showCreativeTeam) {
            AutoTeamSheet(library: settings.roundtableLibrary(), initialPurpose: "creative", openSession: { selection = .roundtable })
                .environmentObject(reactor).environment(\.workshopMotion, motionRequested)
        }
    }
    private var projectDetails: some View {
        let draftScope=settings.projectScopeKey
        return ProjectsView(library:settings.roundtableLibrary(),root:URL(fileURLWithPath:settings.root),openRoundtable:{showProjectDetails=false;selection = .roundtable},openAppearance:{reference in try await settings.implementationWorker().openLinkedPreview(reference);showProjectDetails=false;selection = .workshop},currentAppearanceBrief:{settings.implementationWorker().brief},useAppearanceBrief:{brief,previous in try await settings.implementationWorker().acceptProjectBrief(brief,replacing:previous);try Task.checkCancellation();showProjectDetails=false;selection = .workshop},currentSourceDraft:{settings.sourcePatchWorker().projectBriefDestination()},useSourceBrief:{brief,previous in
                    let selectedRoot=settings.root,selectedScope=settings.projectScopeKey,worker=settings.sourcePatchWorker()
                    try await worker.acceptProjectBrief(brief,replacing:previous,isCurrentWorkspace:{settings.root==selectedRoot && settings.projectScopeKey==selectedScope && settings.sourcePatchWorker() === worker && !settings.terminating})
                    try Task.checkCancellation()
                    guard settings.root==selectedRoot,settings.projectScopeKey==selectedScope,settings.sourcePatchWorker() === worker,!settings.terminating else {throw SessionStoreError.invalid("The workspace changed. The copied text belongs to its original worker; navigation was stopped.")}
                    showProjectDetails=false;showWebsiteAudit = false;showSingleFile=true; selection = .agents
                },fixedProfile:settings.currentProject?.profile,task:Binding(get:{settings.projectTaskDrafts[draftScope] ?? ""},set:{settings.projectTaskDrafts[draftScope]=$0}))
    }
}

private struct WorkshopStopCommands:View {
    @ObservedObject var library:RoundtableLibrary
    @ObservedObject var sourceWorker:SourcePatchLibrary
    var multi:MultiFileLibrary?
    var body:some View {
        Color.clear.frame(width:0,height:0)
            .focusedSceneValue(\.roundtableStop,RoundtableStopAction(enabled:library.liveRunning,stop:{library.cancelLive()}))
            .focusedSceneValue(\.sourcePatchStop,RoundtableStopAction(enabled:sourceWorker.approvedWork || multi?.approvedWork==true,stop:{sourceWorker.cancel();multi?.cancel()}))
    }
}

struct Heading: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(WorkshopType.title).foregroundStyle(WorkshopTheme.ink)
            Text(subtitle).foregroundStyle(WorkshopTheme.secondary)
        }
    }
}


struct PlaceholderPage: View {
    let title: String, symbol: String, description: String
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Heading(title: title, subtitle: description)
            Label("Planned · no connected actions", systemImage: symbol).foregroundStyle(BKColor.ink2)
            Spacer()
        }.padding(28)
    }
}

struct AppSettingsView: View {
    @EnvironmentObject private var settings: WorkspaceSettings
    @Environment(\.bkHosted) private var hosted
    @State private var draft = ""
    var body: some View {
        Form {
            TextField("BeanieKit engine folder", text: $draft).workshopField()
                .accessibilityLabel("BeanieKit engine folder").accessibilityIdentifier("workspace.folder")
            HStack {
                Button("Select folder…") { if let path = chooseDirectory() { draft = path } }
                Button("Save engine folder") { Task {await settings.save(draft)} }.workshopPrimary()
            }
            Text(settings.error.isEmpty ? "BeanieKit keeps your sessions and settings in this folder." : settings.error)
                .font(hosted ? BKType.small : WorkshopType.caption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Text("BeanieKit checks the folder before it uses it. Only your choice of folder is saved. Your Claude and Codex settings and sign-ins are not read or changed.")
                .font(hosted ? BKType.small : WorkshopType.caption).foregroundStyle(hosted ? BKColor.ink2 : .secondary).fixedSize(horizontal: false, vertical: true)
            if settings.chosenByHand {
                Text("This folder was chosen by hand, because BeanieKit could not find its own folder on its own.")
                    .font(hosted ? BKType.small : WorkshopType.caption).foregroundStyle(hosted ? BKColor.ink2 : .secondary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("workspace.chosenByHand")
            }
        }.padding(24).frame(width: 620).frame(minHeight: 230, alignment: .top).disabled(settings.switchingProject || settings.terminating).onAppear { draft = settings.root }
    }
}

@MainActor
func chooseDirectory() -> String? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false
    return panel.runModal() == .OK ? panel.url?.path : nil
}

struct JobOutput: View {
    @ObservedObject var job: ScriptJob
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(job.status).font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                Spacer()
                if job.running {
                    WorkshopSpinner()
                    Button("Cancel") { job.cancel() }.keyboardShortcut(".", modifiers: .command)
                }
            }
            ScrollView {
                Text(job.output).font(WorkshopType.mono).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

struct RoundtableView: View {
    @EnvironmentObject private var settings: WorkspaceSettings
    @ObservedObject var library: RoundtableLibrary
    var openTable: () -> Void = {}
    @Environment(\.bkHosted) private var hosted
    @StateObject private var job = ScriptJob()
    @State private var showHistory = false
    @State private var showLocalCheck = false
    @State private var pendingID: UUID?
    @State private var pendingNew = false
    @State private var confirmDiscard = false

    private func requestOpen(_ id: UUID? = nil) {
        pendingID = id; pendingNew = id == nil
        if library.hasUnsavedChanges { confirmDiscard = true }
        else { finishOpen() }
    }
    private func finishOpen() {
        job.invalidate()
        if pendingNew { library.newSession() }
        else if let pendingID { Task { await library.open(pendingID) } }
        showHistory = false
    }
    private func editInputs(prompt: String? = nil, mode: String? = nil, objective: String? = nil) {
        job.invalidate()
        library.editInputs(prompt: prompt ?? library.draft.prompt, mode: mode ?? library.draft.mode,
                           objective: objective ?? library.draft.objective)
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !hosted { Heading(title: "The Roundtable", subtitle: "Plan and review work in a project. Compare ideas, keep decisions and agree on the next step.") }
                HStack {
                    Button("New session") { requestOpen() }
                    Button("Open saved…") { showHistory = true }
                    Button("Save session") { Task { await library.save() } }
                    if library.isSaved {
                        Button("Save as new") { Task { await library.save(asNew: true) } }
                    }
                    Spacer()
                    Text(library.hasUnsavedChanges ? "Unsaved changes" : (library.isSaved ? "Saved locally" : "New draft"))
                        .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                    if library.busy { WorkshopSpinner() }
                }.disabled(library.busy || job.running || library.liveRunning || library.tableRunning)
                if !library.error.isEmpty {
                    Text(library.error).foregroundStyle(BKColor.state(.failed)).textSelection(.enabled)
                }
                BKInset {
                    TextField("Session title", text: Binding(get: { library.draft.title }, set: library.editTitle))
                        .textFieldStyle(.plain).font(WorkshopType.body).foregroundStyle(WorkshopTheme.ink)
                        .padding(.horizontal, 10).padding(.vertical, 8).accessibilityLabel("Session title")
                }.disabled(library.busy || job.running || library.liveRunning || library.tableRunning)
                HStack {
                    if hosted {
                        BKPickerKey(title: "Mode", value: "Mode: " + library.draft.mode.capitalized) {
                            Button("Quick") { editInputs(mode: "quick") }; Button("Deep") { editInputs(mode: "deep") }
                        }
                        BKPickerKey(title: "Objective", value: "Objective: " + library.draft.objective.capitalized) {
                            Button("Brainstorm") { editInputs(objective: "brainstorm") }
                            Button("Plan") { editInputs(objective: "plan") }
                            Button("Review") { editInputs(objective: "review") }
                        }
                        Spacer()
                    } else {
                    Picker("Mode", selection: Binding(get: { library.draft.mode }, set: { editInputs(mode: $0) })) {
                        Text("Quick").tag("quick"); Text("Deep").tag("deep")
                    }
                    Picker("Objective", selection: Binding(get: { library.draft.objective }, set: { editInputs(objective: $0) })) {
                        Text("Brainstorm").tag("brainstorm"); Text("Plan").tag("plan"); Text("Review").tag("review")
                    }
                    }
                }
                .disabled(library.busy || job.running || library.liveRunning || library.tableRunning)
                Text("Planning question").font(WorkshopType.heading)
                BKInset {
                    TextEditor(text: Binding(get: { library.draft.prompt }, set: { editInputs(prompt: $0) }))
                        .font(WorkshopType.body).foregroundStyle(WorkshopTheme.ink).scrollContentBackground(.hidden)
                        .frame(height: 70).padding(6).accessibilityLabel("Planning question")
                }.disabled(library.busy || job.running || library.liveRunning || library.tableRunning)
                Text("Your notes").font(WorkshopType.heading)
                BKInset {
                    TextEditor(text: Binding(get: { library.draft.notes }, set: library.editNotes))
                        .font(WorkshopType.body).foregroundStyle(WorkshopTheme.ink).scrollContentBackground(.hidden)
                        .frame(height: 70).padding(6).accessibilityLabel("Session notes")
                }.disabled(library.busy || job.running || library.liveRunning || library.tableRunning)
                HStack {
                    Button("Preview team") {
                        let submitted = library.draft
                        job.run(root: settings.root, command: .roundtable(topic: submitted.prompt, mode: submitted.mode,
                                                                        objective: submitted.objective, web: false)) { result in
                            if result.status == .succeeded { library.recordPreview(result.output, for: submitted) }
                        }
                    }.workshopPrimary()
                        .disabled(library.draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Text("Live runs need a fresh approval").font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                    Spacer()
                    Text("Preview: no model calls").font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                }
                .disabled(library.busy || job.running || library.liveRunning)
                RoundtableDecisionControls(library: library, previewRunning: job.running,work:settings.multiFileWorker())
                LocalAIControls(library: library, previewRunning: job.running)
                AutoTeamControls(library: library, previewRunning: job.running)
                LiveRoundtableControls(library: library)
                if let runs = library.draft.liveRuns {
                    ForEach(runs.reversed()) { run in LiveRunResultsView(run: run) }
                }
                if let preview = library.preview {
                    GroupBox("Roster snapshot · \(preview.mode.capitalized) · up to \(preview.calls) future calls · cost unknown") {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Saved previews do not verify current availability or authentication.")
                                .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                            ForEach(preview.roles) { role in
                                Text("\(role.role) · \(role.provider) · \(role.phase)").font(WorkshopType.caption)
                                Text("Model: \(role.model)").font(WorkshopType.micro).foregroundStyle(BKColor.ink2)
                            }
                        }.padding(7).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Button(showLocalCheck ? "Hide latest local check" : "Show latest local check") { showLocalCheck.toggle() }
                if showLocalCheck {
                    JobOutput(job: job).frame(minHeight: 150)
                }
                HStack {
                    Text("The table has its own screen now.").font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                    Button("Open the table") { openTable() }.accessibilityIdentifier("roundtable.openTable")
                        .accessibilityHint("Goes to the Table screen")
                }
                Text("Stored in this workspace: local-data/roundtable/sessions.sqlite. Save before quitting. Reopening never starts agents; each live run needs fresh approval.")
                    .font(WorkshopType.caption).foregroundStyle(BKColor.ink2).textSelection(.enabled)
            }.padding(BKLayout.pageInset)
        }
        .accessibilityIdentifier("roundtable.contents")
        .onChange(of: library.draft.id) { job.invalidate(); showLocalCheck = false }
        .focusedSceneValue(\.roundtableCommands,RoundtableCommandActions(canEdit:!library.busy && !job.running && !library.liveWorkPending,canCancel:library.liveRunning,new:{requestOpen()},open:{showHistory=true},save:{Task {await library.save()}},cancel:{library.cancelLive()}))
        .overlay(alignment: .bottomTrailing) {
            if job.running { Button("Cancel preview") { job.cancel() }.padding() }
        }
        .task { await library.refresh() }
        .onDisappear { job.cancel() }
        .sheet(isPresented: $showHistory) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Saved Roundtables").font(WorkshopType.title)
                Text("Local drafts and live results. Opening makes no model calls.").foregroundStyle(BKColor.ink2)
                if !library.error.isEmpty { Text(library.error).foregroundStyle(BKColor.state(.failed)) }
                if library.hasUnsavedChanges {
                    Text("Your current draft has unsaved edits. Close this list and save first to keep them.")
                        .foregroundStyle(BKColor.state(.needsYou))
                }
                if library.history.isEmpty { Text("No saved sessions in this workspace.").padding(.vertical) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(library.history) { session in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(session.title).font(WorkshopType.heading)
                                    Text("\(session.updatedAt.formatted()) · \(session.hasPreview ? "Draft + roster snapshot" : "Draft")")
                                        .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
                                }
                                Spacer()
                                Button(library.hasUnsavedChanges ? "Open & discard edits" : "Open") {
                                    pendingID = session.id; pendingNew = false; finishOpen()
                                }.buttonStyle(.bordered)
                                    .accessibilityLabel("Open \(session.title)" + (library.hasUnsavedChanges ? " and discard edits" : ""))
                            }.padding(.vertical, 4)
                        }
                    }.padding(8)
                }.frame(maxHeight: .infinity).accessibilityIdentifier("session.history")
                HStack {
                    Button("Refresh") { Task { await library.refresh() } }
                    Spacer(); Button("Close") { showHistory = false }.keyboardShortcut(.cancelAction)
                }
            }.padding(24).frame(width: 660, height: 430).disabled(library.busy)
        }
        .confirmationDialog("Discard unsaved changes?", isPresented: $confirmDiscard) {
            Button("Discard changes", role: .destructive) { finishOpen() }
            Button("Keep editing", role: .cancel) {}
        } message: { Text("Save your current session first if you want to keep these edits.") }
    }
}

struct ToolboxView: View {
    @EnvironmentObject private var settings: WorkspaceSettings
    @Environment(\.bkHosted) private var hosted
    @StateObject private var job = ScriptJob()
    var body: some View {
        VStack(spacing: 0) {
            if hosted { BKPageHeader(title: "Toolbox", subtitle: "Skills, plugins and agent behavior") }
            toolboxContents
        }
    }
    private var toolboxContents: some View {
        ScrollView {VStack(alignment: .leading, spacing: 16) {
            if !hosted { Heading(title: "Toolbox", subtitle: "Skills, plugins and agent behavior") }
            Text("Project skills, behavior and built-in local checks are available below. External plugin/MCP connections are not implemented here.").font(WorkshopType.caption).foregroundStyle(WorkshopTheme.brass).accessibilityIdentifier("toolbox.limit")
            if let multi=settings.multiFileWorker() {WorkCapabilitiesView(worker:multi)} else {Text("Select or create a named project above to configure its skills and local plugins.").foregroundStyle(WorkshopTheme.brass)}
            GroupBox("Mac workstation presence") {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Checks PATH and conventional app locations. A discovered binary does not prove a working version, authentication or connection.").foregroundStyle(BKColor.ink2)
                    HStack {
                        Button("Audit this Mac") { job.run(root: settings.root, command: .toolbox(full: false)) }.workshopPrimary()
                        Button("Full integration inventory") { job.run(root: settings.root, command: .toolbox(full: true)) }
                    }.disabled(job.running)
                }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
            }
            GroupBox("23 bundled skills · 101 catalog records") {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Bundled skills are source files. Third-party plugins and MCPs remain unverified. Installations require source review and owner approval.").foregroundStyle(BKColor.ink2)
                    Button("Preview skill links") { job.run(root: settings.root, command: .skillLinks) }.disabled(job.running)
                }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
            }
            JobOutput(job: job)
        }.padding(BKLayout.pageInset)}.accessibilityIdentifier("tools.contents").onDisappear { job.cancel() }.onChange(of: settings.root) { _, _ in job.invalidate() }
    }
}

struct GuardianView: View {
    @ObservedObject var library: GuardianPlanLibrary
    var body: some View { GuardianPlansView(library: library) }
}

struct WebStudioView: View {
    @EnvironmentObject private var settings: WorkspaceSettings
    @StateObject private var job = ScriptJob()
    @State private var folder = ""
    @State private var idea = "Review the selected website project and propose one useful next step, separating verified facts from assumptions."
    @State private var mode = "quick"
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Heading(title: "Website source check", subtitle: "An optional Work tool · source inventory and a planning preview")
            HStack {
                TextField("Choose a website project folder", text: $folder).workshopField()
                Button("Choose folder…") { if let path = chooseDirectory() { folder = path } }
                Button("Audit source") { job.run(root: settings.root, command: .webAudit(path: folder)) }.disabled(folder.isEmpty)
            }.disabled(job.running)
            Text("Source indicators only. Browser rendering, screenshots, accessibility testing and deployment are not connected.")
                .font(WorkshopType.caption).foregroundStyle(BKColor.ink2)
            Picker("Team", selection: $mode) { Text("Quick").tag("quick"); Text("Deep").tag("deep") }.disabled(job.running)
            TextEditor(text: $idea).frame(height: 95).padding(6)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.25)).allowsHitTesting(false)).disabled(job.running)
            HStack {
                Button("Preview Web Roundtable") {
                    job.run(root: settings.root, command: .roundtable(topic: idea, mode: mode, objective: "brainstorm", web: true))
                }.disabled(job.running || idea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            JobOutput(job: job)
        }.padding(28).onDisappear { job.cancel() }.onChange(of: settings.root) { _, _ in job.invalidate() }
            .onChange(of: folder) { _, _ in job.invalidate() }
            .onChange(of: idea) { _, _ in job.invalidate() }
            .onChange(of: mode) { _, _ in job.invalidate() }
    }
}

/// One entry point for project execution. Current tools retain their own exact
/// reviews and cached services; opening the website check grants no file access.
struct ProjectWorkArea: View {
    @ObservedObject var worker: SourcePatchLibrary
    var multi:MultiFileLibrary?
    @Binding var showSingleFile:Bool
    @Binding var showWebsiteAudit: Bool
    @Environment(\.bkHosted) private var hosted
    private let limitText = "Plan a project task, review its file changes, and check an isolated candidate. Separately approve applying it with verified backups, or restoring the originals. Generated-code Run remains unavailable."
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if hosted {
                BKPageHeader(title: "Work", subtitle: "Give an agent a task in your project, then review the result.") {
                    BKSegmentedSwitch(label: "Work view", options: [(false, "Project tasks"), (true, "One-file history")], selection: $showSingleFile,
                                      identifiers: [false: "work.multi", true: "work.legacy"])
                        .fixedSize().disabled(worker.workPending || multi?.workPending == true)
                    Button("Website check…") { showWebsiteAudit = true }.bkKey(.small).fixedSize()
                        .disabled(worker.workPending || worker.pending != nil || worker.pendingPreview != nil).accessibilityIdentifier("work.website")
                }
                Text(limitText).font(BKType.small).foregroundStyle(BKColor.mute).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, BKLayout.pageInset).accessibilityIdentifier("work.limit")
            } else {
            VStack(alignment: .leading, spacing: 10) {
                Heading(title: "Work", subtitle: "Give an agent a task in your project, then review the result.")
                Text(limitText)
                    .font(WorkshopType.caption).foregroundStyle(WorkshopTheme.secondary).accessibilityIdentifier("work.limit")
                HStack {Button("Multi-file project work") {showSingleFile=false}.accessibilityIdentifier("work.multi");Button("One-file source history") {showSingleFile=true}.accessibilityIdentifier("work.legacy")
                }.disabled(worker.workPending || multi?.workPending==true)
                Button("Website source check…") { showWebsiteAudit = true }
                    .disabled(worker.workPending || worker.pending != nil || worker.pendingPreview != nil).accessibilityIdentifier("work.website")
            }.padding(.horizontal, 24).padding(.top, 20)
            }
            if showSingleFile {SourcePatchView(worker: worker)}
            else if let multi {MultiFileWorkView(worker:multi)}
            else if hosted {
                BKStatePanel(signal: nil, headline: "Multi-file work needs a project",
                             happened: "This workspace is not a project folder. Choose a project with the project selector above.",
                             kept: "Your one-file source history is still available under One-file history.")
                    .frame(maxWidth: 640, alignment: .leading).padding(BKLayout.pageInset)
                Spacer()
            }
            else {VStack(alignment:.leading,spacing:16) {Text("Choose a project above to start multi-file work.").font(WorkshopType.heading);Text("Existing one-file history is still available. Workshop changes BeanieKit itself.")}.padding(24);Spacer()}
        }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .sheet(isPresented: $showWebsiteAudit) {
                VStack {
                    HStack { Text("WORK / WEBSITE SOURCE CHECK").font(WorkshopType.caption); Spacer(); Button("Close") { showWebsiteAudit = false }.keyboardShortcut(.cancelAction) }.padding()
                    WebStudioView()
                }.frame(width: 800, height: 620)
            }
    }
}

/// The Settings window uses its own segmented switch (the system tab bar can't take the app's colours).
/// The section buttons keep the tab names the UI tests click.
private struct SettingsRoot: View {
    enum Section: String { case engine, notifications, developer }
    @AppStorage("bk.settings.section") private var section = Section.engine
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                BKSegmentedSwitch(label: "Settings section", options: [(Section.engine, "Engine"), (.notifications, "Notifications"), (.developer, "Developer")],
                                  selection: $section)
                Spacer()
            }
            .padding(.horizontal, BKSpace.s20).padding(.vertical, BKSpace.s12)
            .overlay(alignment: .bottom) { Rectangle().fill(BKColor.line).frame(height: 1) }
            Group {
                switch section {
                case .engine: AppSettingsView()
                case .notifications: BKNotificationSettings()
                case .developer: BKDeveloperSettings()
                }
            }
            // At least one size for every section, so the window doesn't resize when the switch changes.
            .frame(minWidth: 640, maxWidth: .infinity, minHeight: 460, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(BKColor.ground)
    }
}

private struct SettingsLook: ViewModifier {
    func body(content: Content) -> some View {
        // A plain two-column form: no rounded group cards or grey form ground. Checkboxes stay checkboxes.
        content.formStyle(.columns).toggleStyle(.checkbox).font(BKType.body()).tint(BKColor.ink).buttonStyle(BKKeyStyle()).environment(\.bkHosted, true)
    }
}
