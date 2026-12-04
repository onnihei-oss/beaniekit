import SwiftUI

struct RoundtableCommandActions {
    let canEdit:Bool, canCancel:Bool
    let new:()->Void, open:()->Void, save:()->Void, cancel:()->Void
}
struct WorkshopRouteAction { let enabled: Bool; let route: (Destination) -> Void }
struct WorkshopNavigatorAction { let enabled: Bool; let open: () -> Void }
private struct WorkshopRouteKey:FocusedValueKey { typealias Value=WorkshopRouteAction }
private struct WorkshopNavigatorKey:FocusedValueKey { typealias Value=WorkshopNavigatorAction }
private struct RoundtableCommandsKey:FocusedValueKey { typealias Value=RoundtableCommandActions }
struct RoundtableStopAction { let enabled:Bool; let stop:()->Void }
private struct SourcePatchStopKey:FocusedValueKey { typealias Value=RoundtableStopAction }
private struct RoundtableStopKey:FocusedValueKey { typealias Value=RoundtableStopAction }
extension FocusedValues {
    var workshopRoute:WorkshopRouteAction? { get { self[WorkshopRouteKey.self] } set { self[WorkshopRouteKey.self]=newValue } }
    var workshopNavigator:WorkshopNavigatorAction? { get { self[WorkshopNavigatorKey.self] } set { self[WorkshopNavigatorKey.self]=newValue } }
    var roundtableCommands:RoundtableCommandActions? { get { self[RoundtableCommandsKey.self] } set { self[RoundtableCommandsKey.self]=newValue } }
    var sourcePatchStop:RoundtableStopAction? { get { self[SourcePatchStopKey.self] } set { self[SourcePatchStopKey.self]=newValue } }
    var roundtableStop:RoundtableStopAction? { get { self[RoundtableStopKey.self] } set { self[RoundtableStopKey.self]=newValue } }
}
struct WorkshopCommands:Commands {
    @ObservedObject var settings: WorkspaceSettings
    @FocusedValue(\.workshopRoute) private var route
    @FocusedValue(\.workshopNavigator) private var navigator
    @FocusedValue(\.roundtableCommands) private var session
    @FocusedValue(\.roundtableStop) private var stop
    @FocusedValue(\.sourcePatchStop) private var sourceStop
    var body:some Commands {
        CommandGroup(replacing: .appTermination) {
            Button("Quit BeanieKit") { settings.requestQuit() }.keyboardShortcut("q").disabled(settings.terminating)
        }
        CommandGroup(replacing:.newItem) {
            Button("New Roundtable") { session?.new() }.keyboardShortcut("n").disabled(session?.canEdit != true)
            Button("Open saved Roundtables…") { session?.open() }.keyboardShortcut("o").disabled(session?.canEdit != true)
        }
        CommandGroup(after:.saveItem) {
            Button("Save Roundtable") { session?.save() }.keyboardShortcut("s").disabled(session?.canEdit != true)
        }
        CommandMenu("Workspace") {
            Button("Go to a screen…") { navigator?.open() }.keyboardShortcut("k").disabled(navigator?.enabled != true)
            Divider()
            ForEach(Destination.workbench) { destination in routeButton(destination) }
            Divider()
            ForEach(Destination.workspaceTools) { destination in routeButton(destination) }
            Divider()
            Button("Stop Roundtable run") { stop?.stop() }.disabled(stop?.enabled != true)
            Button("Stop source worker") { sourceStop?.stop() }.disabled(sourceStop?.enabled != true)
        }
    }
    private func routeButton(_ destination: Destination) -> some View {
        Button(destination.shownTitle) { route?.route(destination == .roundtable && !BKRoundtableMode.prefersClassic ? .table : destination) }
            .keyboardShortcut(shortcut(destination))
            .disabled(route?.enabled != true)
    }
    private func shortcut(_ destination: Destination) -> KeyboardShortcut? {
        switch destination { case .dashboard: return KeyboardShortcut("1"); case .roundtable: return KeyboardShortcut("2"); case .workshop: return KeyboardShortcut("3"); default: return nil }
    }
}
