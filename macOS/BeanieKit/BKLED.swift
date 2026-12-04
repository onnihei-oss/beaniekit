import SwiftUI
import BeanieKitCore

/// A state LED (design spec section 1): a 12 pt dark tile with a pixel shape in the state colour.
/// Drawn on whole points; the shape and the accessibility words carry the meaning, never colour alone.
/// A needs-you LED blinks in two steps for `BKMotionSpec.needsYouBlinkSeconds` after `since`, then holds.
struct BKLED: View {
    let signal: WorkbenchSignal
    var since: Date? = nil
    var size: CGFloat = 12
    @Environment(\.bkScreenEffects) private var effects
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if signal == .needsYou, let since, effects.effective(reduceMotion: reduceMotion).calmEffects,
               WorkbenchSteps.blinks(arrivedAt: since, now: Date(), window: Double(BKMotionSpec.needsYouBlinkSeconds)) {
                TimelineView(.periodic(from: since, by: 1.2)) { context in
                    let on = !WorkbenchSteps.blinks(arrivedAt: since, now: context.date, window: Double(BKMotionSpec.needsYouBlinkSeconds))
                        || Int(context.date.timeIntervalSince(since) / 1.2) % 2 == 0
                    BKLEDFace(signal: signal, lit: on)
                }
            } else {
                BKLEDFace(signal: signal, lit: true)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement().accessibilityLabel(signal.words).accessibilityAddTraits(.isImage)
        .help(signal.words)
    }
}

private struct BKLEDFace: View {
    let signal: WorkbenchSignal
    let lit: Bool
    var body: some View {
        Canvas { context, size in
            let unit = size.width / 12
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(BKColor.stateTile(signal)))
            guard lit else { return }
            let color = GraphicsContext.Shading.color(BKColor.state(signal))
            for rect in BKLEDPixels.rects(signal.shape) {
                let r = CGRect(x: (rect.minX * unit).rounded(), y: (rect.minY * unit).rounded(),
                               width: (rect.width * unit).rounded(), height: (rect.height * unit).rounded())
                context.fill(Path(r), with: color, style: FillStyle(antialiased: false))
            }
        }
    }
}

/// Pixel shapes on a 12 × 12 grid, copied from the reference renders (`docs/bk2/reference/v5-States.html`).
enum BKLEDPixels {
    static func rects(_ shape: WorkbenchSignal.Shape) -> [CGRect] {
        func squares(_ points: [(Int, Int)]) -> [CGRect] { points.map { CGRect(x: $0.0, y: $0.1, width: 2, height: 2) } }
        switch shape {
        case .square8: return [CGRect(x: 2, y: 2, width: 8, height: 8)]
        case .square6: return [CGRect(x: 3, y: 3, width: 6, height: 6)]
        case .exclamation: return [CGRect(x: 4, y: 1, width: 4, height: 6), CGRect(x: 4, y: 9, width: 4, height: 2)]
        case .diamond: return squares([(5, 1), (3, 3), (5, 3), (7, 3), (1, 5), (3, 5), (5, 5), (7, 5), (9, 5), (3, 7), (5, 7), (7, 7), (5, 9)])
        // A single-stroke tick (the doubled stroke read as a smear at 12 pt).
        case .tick: return [(1, 5), (3, 7), (5, 5), (7, 3), (9, 1)].map { CGRect(x: $0.0, y: $0.1, width: 2, height: 4) }
        case .cross: return squares([(1, 1), (9, 1), (3, 3), (7, 3), (5, 5), (3, 7), (7, 7), (1, 9), (9, 9)])
        case .dots: return squares([(1, 5), (5, 5), (9, 5)])
        case .ring: return [CGRect(x: 2, y: 2, width: 8, height: 2), CGRect(x: 2, y: 8, width: 8, height: 2),
                            CGRect(x: 2, y: 4, width: 2, height: 4), CGRect(x: 8, y: 4, width: 2, height: 4)]
        }
    }
}

/// Screen effects (spec section 6), read once from the owner's setting and published through the environment.
private struct BKScreenEffectsKey: EnvironmentKey { static let defaultValue = WorkbenchScreenEffects.calm }
extension EnvironmentValues {
    var bkScreenEffects: WorkbenchScreenEffects {
        get { self[BKScreenEffectsKey.self] }
        set { self[BKScreenEffectsKey.self] = newValue }
    }
}
