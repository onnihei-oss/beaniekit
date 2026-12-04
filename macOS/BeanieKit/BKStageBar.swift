import SwiftUI
import BeanieKitCore

/// A stage bar (spec section 5): one segment per real stage, each with its words.
/// Only a stage that is working right now marches, in 4 steps, and only while effects are on.
struct BKStageBar: View {
    struct Stage: Identifiable, Hashable {
        enum Status: String { case done, working, needsYou, todo, stopped }
        let id: String
        let title: String
        let status: Status
    }
    let label: String
    let stages: [Stage]
    @Environment(\.bkScreenEffects) private var effects
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: BKSpace.s4) {
            ForEach(stages) { stage in
                VStack(alignment: .leading, spacing: 5) {
                    segment(stage).frame(height: 6)
                    Text(prefix(stage.status) + " " + stage.title.uppercased())
                        .font(BKType.mono(BKSize.label)).tracking(0.5)
                        .foregroundStyle(textColor(stage.status)).lineLimit(1).truncationMode(.tail).help(stage.title)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(stage.title): \(words(stage.status))")
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel(label)
    }

    @ViewBuilder private func segment(_ stage: Stage) -> some View {
        switch stage.status {
        case .working:
            if effects.effective(reduceMotion: reduceMotion).calmEffects {
                TimelineView(.periodic(from: .now, by: 0.2)) { context in
                    BKMarch(phase: Int(context.date.timeIntervalSinceReferenceDate / 0.2) % 4)
                }
            } else {
                Rectangle().fill(BKColor.state(.running))
            }
        case .done: Rectangle().fill(BKColor.state(.done))
        case .needsYou: BKHatch(color: BKColor.state(.needsYou))
        case .stopped: Rectangle().fill(BKColor.state(.failed))
        case .todo: Rectangle().fill(BKColor.line)
        }
    }
    private func prefix(_ status: Stage.Status) -> String {
        switch status { case .done: return "✓"; case .working: return "■"; case .needsYou: return "!"; case .stopped: return "×"; case .todo: return "·" }
    }
    private func words(_ status: Stage.Status) -> String {
        switch status { case .done: return "done"; case .working: return "working now"; case .needsYou: return "needs you"; case .stopped: return "stopped"; case .todo: return "not started" }
    }
    private func textColor(_ status: Stage.Status) -> Color {
        switch status {
        case .done: return BKColor.ink2
        case .working: return BKColor.state(.running)
        case .needsYou: return BKColor.state(.needsYou)
        case .stopped: return BKColor.state(.failed)
        case .todo: return BKColor.mute
        }
    }
}

/// A static 4 pt hatch, so a needs-you segment differs from done by pattern as well as colour.
private struct BKHatch: View {
    let color: Color
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color))
            var x: CGFloat = 0
            while x < size.width {
                for row in 0..<Int(size.height / 2) where row % 2 == 0 {
                    context.fill(Path(CGRect(x: x + CGFloat(row % 4), y: CGFloat(row) * 2, width: 2, height: 2)), with: .color(BKColor.rail.opacity(0.55)), style: FillStyle(antialiased: false))
                }
                x += 4
            }
        }.accessibilityHidden(true)
    }
}

/// The marching checker of a working stage, drawn in whole points.
private struct BKMarch: View {
    let phase: Int
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(BKColor.state(.running)))
            var x = CGFloat(phase) - 4
            while x < size.width {
                for row in 0..<Int(size.height / 2) {
                    let offset: CGFloat = row % 2 == 0 ? 0 : 2
                    context.fill(Path(CGRect(x: x + offset, y: CGFloat(row) * 2, width: 2, height: 2)), with: .color(.white.opacity(0.33)), style: FillStyle(antialiased: false))
                }
                x += 4
            }
        }.accessibilityHidden(true)
    }
}

/// Segment-display counter (spec section 5): digits drawn as seven segments in phosphor on a terminal inset.
struct BKSegmentCounter: View {
    let value: Int
    let label: String
    var digits = 2
    var color: Color = BKColor.ink
    var body: some View {
        VStack(alignment: .leading, spacing: BKSpace.s6) {
            BKInset {
                HStack(spacing: 4) {
                    ForEach(Array(String(format: "%0\(digits)d", min(value, Int(pow(10, Double(digits))) - 1)).enumerated()), id: \.offset) { _, char in
                        BKSevenSegment(digit: Int(String(char)) ?? 0, color: color).frame(width: 14, height: 24)
                    }
                }.padding(.horizontal, BKSpace.s8).padding(.vertical, BKSpace.s6)
            }.fixedSize()
            Text(label.uppercased()).font(BKType.mono(BKSize.label)).tracking(BKSize.labelTracking).foregroundStyle(BKColor.ink2)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(label): \(value)")
    }
}

private struct BKSevenSegment: View {
    let digit: Int
    let color: Color
    private static let map: [[Bool]] = [
        [true, true, true, false, true, true, true], [false, false, true, false, false, true, false],
        [true, false, true, true, true, false, true], [true, false, true, true, false, true, true],
        [false, true, true, true, false, true, false], [true, true, false, true, false, true, true],
        [true, true, false, true, true, true, true], [true, false, true, false, false, true, false],
        [true, true, true, true, true, true, true], [true, true, true, true, false, true, true]]
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height, t: CGFloat = 2, mid = (h / 2).rounded(.down)
            // a top, b top-left, c top-right, d middle, e bottom-left, f bottom-right, g bottom
            let rects = [CGRect(x: t, y: 0, width: w - 2 * t, height: t), CGRect(x: 0, y: t, width: t, height: mid - t - 1),
                         CGRect(x: w - t, y: t, width: t, height: mid - t - 1), CGRect(x: t, y: mid - 1, width: w - 2 * t, height: t),
                         CGRect(x: 0, y: mid + 1, width: t, height: h - mid - t - 1), CGRect(x: w - t, y: mid + 1, width: t, height: h - mid - t - 1),
                         CGRect(x: t, y: h - t, width: w - 2 * t, height: t)]
            let on = Self.map[max(0, min(9, digit))]
            for (index, rect) in rects.enumerated() {
                context.fill(Path(rect), with: .color(on[index] ? color : color.opacity(0.08)), style: FillStyle(antialiased: false))
            }
        }.accessibilityHidden(true)
    }
}
