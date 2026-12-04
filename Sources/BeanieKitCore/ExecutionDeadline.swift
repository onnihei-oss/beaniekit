import Foundation
import Darwin

/// Runtime only: boot-continuous time includes sleep and is shared with the Python helper.
/// Neither this value nor its boot identity grants permission or restores an approval.
public enum ExecutionClock {
    public static func seconds() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000 }
    static func bootSession() throws -> String {
        var bytes = [CChar](repeating: 0, count: 128), size = 128
        let status = bytes.withUnsafeMutableBytes { sysctlbyname("kern.bootsessionuuid", $0.baseAddress, &size, nil, 0) }
        guard status == 0, size == 37 else { throw SessionStoreError.invalid("Could not verify the execution clock; no model request was sent.") }
        let value = String(cString: bytes)
        guard UUID(uuidString: value) != nil else { throw SessionStoreError.invalid("Invalid execution clock identity.") }
        return value.lowercased()
    }
}
public struct ExecutionDeadline: Sendable {
    public let expiresAt: Double
    public let bootSessionID: String
    private let startedAt: Double
    private let now: @Sendable () -> Double
    public init(seconds: Double, now: @escaping @Sendable () -> Double = ExecutionClock.seconds) throws {
        try self.init(seconds: seconds, start: now(), now: now)
    }
    /// Table calls (Roundtable v2) may run up to 600 s. Classic callers keep the 300 s cap.
    public init(tableCallSeconds seconds: Double, now: @escaping @Sendable () -> Double = ExecutionClock.seconds) throws {
        try self.init(seconds: seconds, start: now(), now: now, maximum: 600)
    }
    init(seconds: Double, start: Double, now: @escaping @Sendable () -> Double, maximum: Double = 300) throws {
        guard start.isFinite, start >= 0, seconds.isFinite, seconds > 0, seconds <= maximum else {
            throw SessionStoreError.invalid("Invalid execution deadline; no model request was sent.")
        }
        startedAt = start; expiresAt = start + seconds; self.now = now
        bootSessionID = try ExecutionClock.bootSession()
    }
    private init(parent: ExecutionDeadline, expiresAt: Double) {
        self.expiresAt = expiresAt; startedAt = parent.startedAt; now = parent.now; bootSessionID = parent.bootSessionID
    }
    private func allowance(at current: Double, cappedBy cap: Double) throws -> Double {
        try Task.checkCancellation()
        guard current.isFinite, current >= startedAt, expiresAt.isFinite, cap > 0,
              expiresAt - current > 0 else { throw SessionStoreError.invalid("Execution deadline reached; no further model request or retry.") }
        return min(cap, expiresAt - current)
    }
    public func remaining(cappedBy cap: Double = .infinity) throws -> Double {
        try allowance(at: now(), cappedBy: cap)
    }
    public func bounded(to seconds: Double) throws -> ExecutionDeadline {
        let current = now(), allowance = try allowance(at: current, cappedBy: seconds)
        return ExecutionDeadline(parent: self, expiresAt: min(expiresAt, current + allowance))
    }
    public var requestFields: [String: Any] {
        get throws {
            _ = try remaining()
            guard expiresAt < Double(UInt64.max) / 1_000_000_000 else { throw SessionStoreError.invalid("Execution deadline overflow.") }
            return ["deadlineNanoseconds": UInt64((expiresAt * 1_000_000_000).rounded(.down)), "bootSessionID": bootSessionID]
        }
    }
}
