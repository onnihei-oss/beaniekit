import SwiftUI
import BeanieKitCore

/// Read-only presentation subscriber. It cannot call any execution or approval service.
@MainActor final class ButlerReactor: ObservableObject {
    @Published private(set) var current = ButlerSignal.idle
    private var ledger = ButlerReactionLedger()
    private var expiry: Task<Void, Never>?
    func update(source: String, signal: ButlerSignal) { ledger.update(source: source, signal: signal, now: Date()); refresh() }
    func remove(source: String) { ledger.remove(source: source); refresh() }
    private func refresh() {
        expiry?.cancel()
        let next = ledger.current(at: Date())
        if current != next { current = next }
        if let date = ledger.nextExpiry(after: Date()) {
            expiry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0.01, date.timeIntervalSinceNow)))
                guard !Task.isCancelled else { return }; self?.refresh()
            }
        }
    }
    deinit { expiry?.cancel() }
}
private struct ButlerFeed: ViewModifier {
    @EnvironmentObject private var reactor: ButlerReactor
    let source: String
    let signal: ButlerSignal
    func body(content: Content) -> some View {
        content.onChange(of: signal, initial: true) { reactor.update(source: source, signal: signal) }
            .onDisappear { reactor.remove(source: source) }
    }
}
extension View {
    func butlerSignal(_ source: String, _ signal: ButlerSignal) -> some View { modifier(ButlerFeed(source: source, signal: signal)) }
}
extension ButlerSignal {
    var expression: ButlerExpression {
        switch phase { case .idle: return .happy; case .checking: return .curious; case .waiting: return .patient
        case .working: return .thinking; case .success: return .delighted; case .error: return .concerned; case .cancelled: return .sleepy }
    }
    var behavior: ButlerBehavior {
        switch phase { case .idle: return .idle; case .checking: return .inspect; case .waiting: return .awaiting
        case .working: return .thinking; case .success: return .celebrate; case .error: return .concern; case .cancelled: return .rest }
    }
}
struct ButlerWorkspaceFeed: View {
    @EnvironmentObject private var reactor: ButlerReactor
    @ObservedObject var library: RoundtableLibrary
    /// The Table's controller (`library.table`), observed so its approval sheet reaches the dock too.
    @ObservedObject var table: TableController
    @ObservedObject var sourceWorker: SourcePatchLibrary
    @ObservedObject var worker: UIImplementationLibrary
    @ObservedObject var kits: CreativeKitLibrary
    @ObservedObject var lab: GuardianLab
    @ObservedObject var plans: GuardianPlanLibrary
    private var roundtable: ButlerSignal {
        if library.pendingLivePlan != nil { return .init(.waiting, "Roundtable run") }
        if library.liveRunning { return .init(.working, "Roundtable run") }
        if table.pendingPlan != nil { return .init(.waiting, "Table run · your approval") }
        if library.tableRunning { return .init(.working, "Table run") }
        if library.busy { return .init(.checking, "Local session storage") }
        if !library.error.isEmpty { return .init(.error, "Session storage or run setup", event: library.error) }
        if let result = library.liveProgress { return .runOutcome(result.state, task: "Roundtable run", event: result.id.uuidString) }
        return .idle
    }
    private var implementation: ButlerSignal {
        if let plan = worker.pendingLocalBuild { return .init(.waiting, plan.kind == "stage" ? "Your local appearance patch" : "Your isolated native build") }
        if let plan = worker.pending { return .init(.waiting, plan.kind == "generate" ? "UI worker call" : "Isolated preview build") }
        if worker.busy { return .init(worker.approvedWork ? .working : .checking, worker.approvedWork ? "UI worker · approved action" : "UI worker · local review/history") }
        if !worker.error.isEmpty { return .init(.error, "UI worker · inspect its result", event: worker.error) }
        return worker.butlerResult ?? .idle
    }
    private var sourcePatch: ButlerSignal {
        if sourceWorker.pending != nil || sourceWorker.pendingPreview != nil { return .init(.waiting,"Source worker · exact review") }
        if sourceWorker.busy { return .init(sourceWorker.approvedWork ? .working : .checking,"Source worker") }
        if !sourceWorker.error.isEmpty { return .init(.error,"Source worker · inspect its result",event:sourceWorker.error) }
        return sourceWorker.butlerResult ?? .idle
    }
    private var kit: ButlerSignal {
        if kits.pending != nil { return .init(.waiting,"Local design kit") }
        if kits.busy { return .init(kits.approvedWork ? .working : .checking,"Local design kit") }
        if !kits.error.isEmpty { return .init(.error,"Local design kit",event:kits.error) }
        return kits.butlerResult ?? .idle
    }
    var body: some View {
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .butlerSignal("roundtable", roundtable).butlerSignal("sourcePatch", sourcePatch).butlerSignal("implementation", implementation).butlerSignal("kit", kit)
            // Capture every approved start directly, even if SwiftUI coalesces a fast
            // working→terminal render. These publishers never fire true for history reads.
            .onReceive(library.$liveRunning) { if $0 { reactor.update(source: "roundtable", signal: .init(.working,"Roundtable run")) } }
            .onReceive(library.$tableRunning) { if $0 { reactor.update(source: "roundtable", signal: .init(.working,"Table run")) } }
            .onReceive(sourceWorker.$approvedWork) { if $0 { reactor.update(source: "sourcePatch", signal: .init(.working,"Source worker · approved action")) } }
            .onReceive(worker.$approvedWork) { if $0 { reactor.update(source: "implementation", signal: .init(.working,"UI worker · approved action")) } }
            .onReceive(kits.$approvedWork) { if $0 { reactor.update(source: "kit", signal: .init(.working,"Local design kit")) } }
            .butlerSignal("guardian.lab", lab.busy ? .init(lab.current?.execution == .running ? .working : .checking, "Guardian sample action") : lab.error.isEmpty ? .idle : .init(.error,"Guardian sample action",event:lab.error))
            .butlerSignal("guardian.plans", plans.busy ? .init(plans.copies.contains(where: { $0.state == .running }) || plans.restores.contains(where: { $0.state == .running }) ? .working : .checking,"Guardian local evidence") : plans.error.isEmpty ? .idle : .init(.error,"Guardian local evidence",event:plans.error))
    }
}

/// Keeps real activity visible when a native sheet covers the main dock.
struct ButlerActivityStrip: View {
    let context: String
    @EnvironmentObject private var reactor: ButlerReactor
    var body: some View {
        HStack(spacing: 10) {
            BKHarriSprite(size: 40).accessibilityIdentifier("butler.sheetPortrait." + context)
            VStack(alignment: .leading, spacing: 4) {
                Text(reactor.current.phase.title).font(WorkshopType.captionStrong).accessibilityIdentifier("butler.sheetReaction." + context)
                Text(reactor.current.phase == .idle ? "Harri · app activity" : reactor.current.task).font(WorkshopType.micro).foregroundStyle(WorkshopTheme.secondary).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }.padding(.horizontal,10).frame(height:56).background { PixelPanelShape().fill(WorkshopTheme.surface) }
    }
}
