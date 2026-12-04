import Foundation

/// Presentation only: no approval tickets, executors, persistence or user content.
public enum ButlerPhase: String, Equatable, Sendable {
    case idle, checking, waiting, working, success, error, cancelled
    public var terminal: Bool { self == .success || self == .error || self == .cancelled }
    fileprivate var priority: Int {
        switch self { case .waiting: return 6; case .working: return 5; case .checking: return 4
        case .error: return 3; case .cancelled: return 2; case .success: return 1; case .idle: return 0 }
    }
    public var title: String {
        switch self { case .idle: return "Ready when you are"; case .checking: return "Checking locally"
        case .waiting: return "Waiting for your approval"; case .working: return "Working on your approved action"
        case .success: return "Action completed"; case .error: return "Needs your attention"; case .cancelled: return "Stopped · no automatic retry" }
    }
}
public struct ButlerSignal: Equatable, Sendable {
    public let phase: ButlerPhase
    public let task: String
    public let event: String
    public init(_ phase: ButlerPhase, _ task: String, event: String = "") { self.phase = phase; self.task = task; self.event = event }
    public static let idle = ButlerSignal(.idle, "")
    public static func runOutcome(_ state: String, task: String, event: String) -> Self {
        // Unknown/limited/partial outcomes must never become success.
        Self(state == "complete" || state == "awaitingBuild" || state == "built" ? .success : state == "cancelled" ? .cancelled : .error, task, event: event)
    }
}
/// Ephemeral reducer. A loaded success is history, not a new accomplishment.
/// Active reviews take precedence; terminal reactions expire and never authorize work.
public struct ButlerReactionLedger: Sendable {
    private struct Entry: Sendable { let signal: ButlerSignal; let changed: Date; let order: Int }
    private var observed: [String: ButlerSignal] = [:]
    private var entries: [String: Entry] = [:]
    private var order = 0
    private var lastSuccess: [String: String] = [:]
    private var approvedWorkSeen: Set<String> = []
    public static let terminalSeconds: TimeInterval = 8
    public init() {}
    public mutating func update(source: String, signal: ButlerSignal, now: Date) {
        guard observed[source] != signal else { return }
        observed[source] = signal
        let canComplete = approvedWorkSeen.contains(source)
        if signal.phase == .working { approvedWorkSeen.insert(source) }
        if signal.phase == .idle || signal.phase == .waiting || signal.phase.terminal { approvedWorkSeen.remove(source) }
        entries[source] = nil
        guard signal.phase != .idle else { return }
        if signal.phase == .success {
            let alreadySeen = lastSuccess[source] == signal.event
            lastSuccess[source] = signal.event
            guard canComplete,
                  !signal.event.isEmpty, !alreadySeen else { return }
        }
        order += 1; entries[source] = Entry(signal: signal, changed: now, order: order)
    }
    public mutating func remove(source: String) { observed[source] = nil; entries[source] = nil; approvedWorkSeen.remove(source) }
    public func current(at now: Date) -> ButlerSignal {
        entries.values.filter { !$0.signal.phase.terminal || now.timeIntervalSince($0.changed) < Self.terminalSeconds }
            .max { a, b in a.signal.phase.priority == b.signal.phase.priority ? a.order < b.order : a.signal.phase.priority < b.signal.phase.priority }?.signal ?? .idle
    }
    public func nextExpiry(after now: Date) -> Date? {
        entries.values.filter { $0.signal.phase.terminal }.map { $0.changed.addingTimeInterval(Self.terminalSeconds) }.filter { $0 > now }.min()
    }
}
