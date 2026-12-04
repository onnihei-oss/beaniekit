import SwiftUI
import BeanieKitCore

extension Destination {
    var pixelGlyph: WorkshopPixelGlyph {
        switch self { case .dashboard: return .dashboard; case .roundtable: return .roundtable; case .table: return .table; case .creative: return .creative
        case .projects: return .projects; case .web: return .web; case .agents: return .agents
        case .toolbox: return .toolbox; case .guardian: return .guardian; case .workshop: return .workshop }
    }
}
struct PixelNavigationIcon: View {
    let glyph: WorkshopPixelGlyph
    var framed = true
    @Environment(\.workshopMotion) private var motion
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var hover = false
    private var ink: Color {
        switch glyph { case .dashboard, .web: return WorkshopTheme.teal
        case .roundtable, .table, .toolbox: return Color(red: 0.94, green: 0.53, blue: 0.43)
        case .creative, .agents: return Color(red: 0.73, green: 0.62, blue: 0.94)
        case .projects, .guardian, .workshop: return WorkshopTheme.brass }
    }
    var body: some View {
        Canvas { context, size in
            let dimension = Double(glyph.rows.count)
            let unit = max(1, floor(min(size.width, size.height) / dimension))
            let origin = CGPoint(x: floor((size.width - dimension*unit)/2), y: floor((size.height - dimension*unit)/2))
            for (y,row) in glyph.rows.enumerated() {
                for (x,pixel) in row.enumerated() where pixel != "." {
                    context.fill(Path(CGRect(x: origin.x + Double(x)*unit, y: origin.y + Double(y)*unit, width: unit, height: unit)), with: .color(pixel == "2" ? WorkshopTheme.ink : pixel == "3" ? Color(red:0.47,green:0.43,blue:0.33) : pixel == "0" ? Color(red:0.04,green:0.14,blue:0.16) : ink))
                }
            }
        }.padding(framed ? 2 : 0)
            .background { PixelPanelShape().fill(ink.opacity(framed ? 0.10 : 0)) }
            .overlay { PixelPanelShape().stroke(ink.opacity(framed ? (hover ? 0.8 : 0.30) : 0), lineWidth: 1).allowsHitTesting(false) }
            .offset(y: hover && motion && !reduced ? -2 : 0)
            .onHover { hover = $0 }.animation(motion && !reduced ? .easeOut(duration: 0.12) : nil, value: hover)
            .accessibilityHidden(true).allowsHitTesting(false)
    }
}
