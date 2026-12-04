import SwiftUI
import BeanieKitCore

// Pixel art for the table and its props only. Everything is drawn with Canvas on a small grid, so no image
// assets are needed. All text in the table interface stays in system fonts.

enum TablePalette {
    static let charcoal = WorkshopTheme.canvas
    static let panel = WorkshopTheme.surface
    static let raised = WorkshopTheme.raised
    static let cream = WorkshopTheme.ink
    static let teal = WorkshopTheme.teal
    static let brass = WorkshopTheme.brass
    static let wood = WorkshopTheme.color("8C7440")
    static let woodDark = WorkshopTheme.color("5E4D2A")
    static let woodLight = WorkshopTheme.color("A98B50")
    static let red = WorkshopTheme.color("D9605A")
    static let ok = WorkshopTheme.color("7FD6A0")
}

struct PixelSprite {
    let rows: [String]
    let palette: [Character: Color]
    var width: Int { rows.map(\.count).max() ?? 0 }
    var height: Int { rows.count }

    func recolored(_ changes: [Character: Color]) -> PixelSprite {
        PixelSprite(rows: rows, palette: palette.merging(changes) { $1 })
    }
}

struct PixelSpriteView: View {
    let sprite: PixelSprite
    var cell: CGFloat = 3
    var body: some View {
        Canvas { context, _ in
            for (y, row) in sprite.rows.enumerated() {
                for (x, character) in row.enumerated() {
                    guard let color = sprite.palette[character] else { continue }
                    context.fill(Path(CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell, height: cell)), with: .color(color))
                }
            }
        }
        .frame(width: CGFloat(sprite.width) * cell, height: CGFloat(sprite.height) * cell)
        .accessibilityHidden(true)
    }
}

enum TableSprites {
    static let chair = PixelSprite(rows: [
        "..XXXXXXXXXX..",
        ".XaaaaaaaaaaX.",
        ".XaaaaaaaaaaX.",
        ".XaaaaaaaaaaX.",
        ".XaaaaaaaaaaX.",
        ".XXXXXXXXXXXX.",
        ".XbbbbbbbbbbX.",
        ".XbbbbbbbbbbX.",
        ".XXXXXXXXXXXX.",
        "..X........X..",
        "..X........X..",
        "..X........X..",
    ], palette: ["X": TablePalette.charcoal, "a": TablePalette.raised, "b": TablePalette.panel])

    /// A seated chair: a solid role colour behind the seat letter (dark ground text), a darker seat below.
    static func chair(accent: Color) -> PixelSprite { chair.recolored(["a": accent, "b": accent.opacity(0.6)]) }
    /// An empty chair: a light outline so it reads against the board, not only its plus.
    static let emptyChair = chair.recolored(["X": TablePalette.secondary.opacity(0.7)])

    static let plus = PixelSprite(rows: [
        "...XX...", "...XX...", "...XX...", "XXXXXXXX", "XXXXXXXX", "...XX...", "...XX...", "...XX...",
    ], palette: ["X": TablePalette.secondary])

    static let cross = PixelSprite(rows: [
        "XX....XX", "XXX..XXX", ".XXXXXX.", "..XXXX..", "..XXXX..", ".XXXXXX.", "XXX..XXX", "XX....XX",
    ], palette: ["X": TablePalette.red])

    static let lock = PixelSprite(rows: [
        "..XXX..", ".X...X.", ".X...X.", "XXXXXXX", "XXXkXXX", "XXXkXXX", "XXXXXXX",
    ], palette: ["X": TablePalette.cream, "k": TablePalette.charcoal])

    static let cloud = PixelSprite(rows: [
        "..XXX....", ".XXXXX.X.", "XXXXXXXXX", "XXXXXXXXX", ".XXXXXXX.",
    ], palette: ["X": TablePalette.teal])

    static let coin = PixelSprite(rows: [
        "..XXX..", ".XYYYX.", "XYYXYYX", "XYXXXYX", "XYYXYYX", ".XYYYX.", "..XXX..",
    ], palette: ["X": TablePalette.woodDark, "Y": TablePalette.brass])

    static let flag = PixelSprite(rows: [
        "X......", "XRRRRR.", "XRYRRR.", "XRRRRR.", "X......", "X......", "X......",
    ], palette: ["X": TablePalette.cream, "R": TablePalette.red, "Y": TablePalette.brass])

    static let gavel = PixelSprite(rows: [
        "....XXXX....",
        "...XhhhhX...",
        "...XhhhhXs..",
        "....XXXXXs..",
        ".......Xs...",
        "......Xs....",
        ".....Xs.....",
        "....Xs......",
        "...Xs.......",
    ], palette: ["X": TablePalette.woodDark, "h": TablePalette.brass, "s": TablePalette.woodLight])

    static func badge(_ badge: TableBadge) -> PixelSprite {
        switch badge { case .lock: return lock; case .cloud: return cloud; case .coin: return coin; case .flag: return flag }
    }
    static func badgeName(_ badge: TableBadge) -> String {
        switch badge { case .lock: return "local, stays on this Mac"; case .cloud: return "subscription"; case .coin: return "OpenRouter, paid per token"; case .flag: return "hosted in China" }
    }
}

extension TablePalette {
    static let secondary = WorkshopTheme.secondary
}

/// The table top: a chunky pixel slab with a lighter rim and wood grain.
struct PixelTableSurface: View {
    var cell: CGFloat = 4
    var body: some View {
        Canvas { context, size in
            let cols = Int(size.width / cell), rows = Int(size.height / cell)
            func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: Color) {
                context.fill(Path(CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: CGFloat(w) * cell, height: CGFloat(h) * cell)), with: .color(color))
            }
            guard cols > 8, rows > 8 else { return }
            rect(2, 1, cols - 4, rows - 2, TablePalette.woodDark)
            rect(1, 2, cols - 2, rows - 4, TablePalette.woodDark)
            rect(3, 2, cols - 6, rows - 4, TablePalette.woodLight)
            rect(2, 3, cols - 4, rows - 6, TablePalette.woodLight)
            rect(4, 3, cols - 8, rows - 6, TablePalette.wood)
            rect(3, 4, cols - 6, rows - 8, TablePalette.wood)
            var y = 5
            while y < rows - 5 {
                rect(6, y, max(0, cols - 12), 1, TablePalette.woodDark.opacity(0.35))
                y += 3
            }
        }
        .accessibilityHidden(true)
    }
}

/// A seat's pixel placard (lens name plate), drawn as a small plaque.
struct PixelPlacard: Shape {
    func path(in rect: CGRect) -> Path {
        let c: CGFloat = 3
        var path = Path()
        path.addRect(CGRect(x: c, y: 0, width: rect.width - 2 * c, height: rect.height))
        path.addRect(CGRect(x: 0, y: c, width: rect.width, height: rect.height - 2 * c))
        return path
    }
}

/// Zigzag-edged paper strip, for the receipt.
struct TillSlipShape: Shape {
    func path(in rect: CGRect) -> Path {
        let tooth: CGFloat = 6
        var path = Path()
        var x = rect.minX
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + tooth))
        var up = false
        while x < rect.maxX {
            let nextX = min(rect.maxX, x + tooth)
            path.addLine(to: CGPoint(x: nextX, y: rect.minY + (up ? tooth : 0)))
            up.toggle(); x = nextX
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - tooth))
        x = rect.maxX; up = false
        while x > rect.minX {
            let nextX = max(rect.minX, x - tooth)
            path.addLine(to: CGPoint(x: nextX, y: rect.maxY - (up ? tooth : 0)))
            up.toggle(); x = nextX
        }
        path.closeSubpath()
        return path
    }
}

/// Highlight around a seat that is working. A slow blink normally; a still ring under Reduce Motion.
struct SeatGlow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.workshopMotion) private var motion
    var body: some View {
        if reduceMotion || !motion {
            Rectangle().stroke(TablePalette.brass, lineWidth: 3).accessibilityHidden(true)
        } else {
            TimelineView(.periodic(from: .now, by: 0.6)) { timeline in
                let on = Int(timeline.date.timeIntervalSinceReferenceDate / 0.6) % 2 == 0
                Rectangle().stroke(TablePalette.brass.opacity(on ? 1 : 0.4), lineWidth: 3)
            }.accessibilityHidden(true)
        }
    }
}

struct BadgeRow: View {
    let badges: [TableBadge]
    var body: some View {
        HStack(spacing: 3) {
            ForEach(badges, id: \.self) { badge in
                PixelSpriteView(sprite: TableSprites.badge(badge), cell: 2).help(TableSprites.badgeName(badge))
            }
        }
    }
}
