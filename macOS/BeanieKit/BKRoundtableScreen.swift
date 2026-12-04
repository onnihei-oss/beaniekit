import SwiftUI
import BeanieKitCore

/// The Workbench Roundtable screen (bk2 S5): one screen, a Classic | Table switch.
/// Classic hosts today's Roundtable flow unchanged; Table is the rebuilt view over the same `TableController`.
/// The mode follows the route: `.roundtable` is Classic, `.table` is Table, so the screen finder, the rail and the
/// breadcrumb keep working as they did when Table was its own screen. The table is the hero (owner, 2026-11-29): the
/// rail opens Table unless the owner last chose Classic, which `BKRoundtableMode` remembers.
enum BKRoundtableMode {
    static let defaultsKey = "bk.roundtable.mode"
    /// Classic only when the owner chose it last; Table otherwise.
    static var prefersClassic: Bool { UserDefaults.standard.string(forKey: defaultsKey) == "classic" }
}

struct BKRoundtableScreen: View {
    enum Mode: Hashable { case classic, table }
    let context: BKScreenContext
    @ObservedObject var library: RoundtableLibrary

    private var mode: Mode { context.selection.wrappedValue?.canonical == .table ? .table : .classic }

    private var modeBinding: Binding<Mode> {
        Binding(get: { mode }, set: { new in
            guard new != mode, context.canNavigate() else { return }
            UserDefaults.standard.set(new == .classic ? "classic" : "table", forKey: BKRoundtableMode.defaultsKey)
            context.navigate(new == .table ? .table : .roundtable)
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            BKPageHeader(title: "Roundtable",
                         subtitle: mode == .classic ? "Plan and review work in a project with the saved Roundtable flow." : "Several models draft, review and edit one answer.") {
                BKSegmentedSwitch(label: "Roundtable view", options: [(Mode.table, "Table"), (Mode.classic, "Classic")], selection: modeBinding)
                    .fixedSize().accessibilityIdentifier("bk.roundtable.switch")
            }
            switch mode {
            case .classic:
                RoundtableView(library: library, openTable: { context.selection.wrappedValue = .table })
            case .table:
                BKTableView(library: library)
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("bk.roundtable")
    }
}
