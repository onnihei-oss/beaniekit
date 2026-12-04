import Foundation

/// Workbench design rules that are pure logic, kept here so they can be unit tested.
/// Colours and sizes live in `design/tokens.json` and the generated `BKTheme.swift`.

/// One meaning per state colour (design spec section 1). The LED shape is never the only carrier:
/// every signal has words for accessibility labels and tooltips.
public enum WorkbenchSignal: String, CaseIterable, Sendable {
    case needsYou, running, roundtable, failed, done, queued, off, ok

    public enum Shape: String, Sendable { case exclamation, square8, diamond, cross, tick, dots, ring, square6 }

    public var shape: Shape {
        switch self {
        case .needsYou: return .exclamation
        case .running: return .square8
        case .roundtable: return .diamond
        case .failed: return .cross
        case .done: return .tick
        case .queued: return .dots
        case .off: return .ring
        case .ok: return .square6
        }
    }

    /// Words for VoiceOver and tooltips; the same text as `design/tokens.json`.
    public var words: String {
        switch self {
        case .needsYou: return "Needs you"
        case .running: return "Running"
        case .roundtable: return "Roundtable"
        case .failed: return "Stopped or failed"
        case .done: return "Finished"
        case .queued: return "Waiting its turn"
        case .off: return "Not connected"
        case .ok: return "Reachable, nothing running"
        }
    }

    /// Only a running agent may loop an animation (spec section 6 budget).
    public var mayAnimate: Bool { self == .running }
}

/// Window width classes (spec section 4). One reader at the root publishes this.
public enum WorkbenchSizeClass: Int, Comparable, Sendable {
    /// Below 1000 pt: thread list collapses, pickers move into an overflow menu.
    case compact
    /// Below 1180 pt: inspector and result panel hide behind a toolbar key.
    case narrow
    case regular

    public static func forWidth(_ width: Double) -> WorkbenchSizeClass {
        if width < 1000 { return .compact }
        if width < 1180 { return .narrow }
        return .regular
    }
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// Screen effects setting (spec section 6).
public enum WorkbenchScreenEffects: String, CaseIterable, Sendable {
    case off, calm, full
    public static let defaultsKey = "bk.screenEffects"

    /// Reduce Motion forces Off.
    public func effective(reduceMotion: Bool) -> WorkbenchScreenEffects { reduceMotion ? .off : self }
    /// Effects listed as "Calm: yes" in the spec run in Calm and Full.
    public var calmEffects: Bool { self != .off }
    /// Effects listed as "Calm: no" (Harri bob, warm-up flicker, full-window scanlines) run only in Full.
    public var fullEffects: Bool { self == .full }
    /// Increase Contrast turns off scanlines and the dot grid, whatever the setting.
    public static func showsTexture(increaseContrast: Bool) -> Bool { !increaseContrast }
}

/// Stepped timing: SwiftUI has no steps curve, so views compute a frame index from elapsed time.
public enum WorkbenchSteps {
    /// The step (0 ..< steps) reached after `elapsed` seconds of an effect lasting `duration` seconds.
    /// Steps are clamped to the spec's 3 to 8. Loops when `loops` is true, otherwise holds the last step.
    public static func frame(elapsed: Double, duration: Double, steps: Int, loops: Bool) -> Int {
        let count = min(8, max(3, steps))
        guard duration > 0, elapsed > 0 else { return 0 }
        var progress = elapsed / duration
        if loops { progress -= progress.rounded(.down) } else if progress >= 1 { return count - 1 }
        return min(count - 1, Int((progress * Double(count)).rounded(.down)))
    }

    /// Phosphor decay: 1 right after a change, falling in whole steps to 0 after `duration`.
    /// Views recompute it once a minute from the saved timestamp; nothing animates in between.
    public static func decay(changedAt: Date, now: Date, duration: Double, steps: Int = 8) -> Double {
        let elapsed = now.timeIntervalSince(changedAt)
        guard elapsed >= 0 else { return 1 }
        guard elapsed < duration, duration > 0 else { return 0 }
        let count = Double(min(8, max(3, steps)))
        let remaining = 1 - elapsed / duration
        return (remaining * count).rounded(.up) / count
    }

    /// The needs-you LED blinks for a while after a request arrives, then stays steady.
    public static func blinks(arrivedAt: Date, now: Date, window: Double) -> Bool {
        let elapsed = now.timeIntervalSince(arrivedAt)
        return elapsed >= 0 && elapsed < window
    }
}

/// WCAG 2 contrast ratio between two sRGB hex colours ("RRGGBB").
public enum WorkbenchContrast {
    public static func ratio(_ a: String, _ b: String) -> Double? {
        guard let la = luminance(a), let lb = luminance(b) else { return nil }
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
    static func luminance(_ hex: String) -> Double? {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        func linear(_ c: UInt32) -> Double {
            let s = Double(c) / 255
            return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear((value >> 16) & 255) + 0.7152 * linear((value >> 8) & 255) + 0.0722 * linear(value & 255)
    }
}
