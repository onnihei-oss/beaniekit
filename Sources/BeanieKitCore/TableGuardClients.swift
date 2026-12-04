import Foundation
import Darwin

/// Spend counters for a build-time live check, kept in a small JSON file the owner can read and edit.
public struct TableBudget: Codable, Equatable, Sendable {
    public var claudeCalls: Int
    public var codexCalls: Int
    public var openRouterUSD: Double
    public var maxClaude: Int
    public var maxCodex: Int
    public var maxOpenRouterUSD: Double
    /// The `max_tokens` a call may spend, reasoning included. One function serves both the provider request and
    /// the engine's cost reservation, so they cannot drift apart.
    /// `replyBytes` is the call's reply cap; a short-reply stage gets enough tokens for it (about 3 bytes a token),
    /// so the 12,000-byte code-context audit is not cut off at 3,000 tokens.
    public static func maxOutputTokens(stage: TableStage, effort: Effort, replyBytes: Int = 0) -> Int {
        switch stage {
        case .draft, .edit, .fix:
            switch effort { case .high: return 10_000; case .medium: return 8_000; case .low: return 6_000 }
        default: return max(3_000, replyBytes / 3)
        }
    }

    public init(claudeCalls: Int = 0, codexCalls: Int = 0, openRouterUSD: Double = 0,
                maxClaude: Int, maxCodex: Int, maxOpenRouterUSD: Double) {
        self.claudeCalls = claudeCalls; self.codexCalls = codexCalls; self.openRouterUSD = openRouterUSD
        self.maxClaude = maxClaude; self.maxCodex = maxCodex; self.maxOpenRouterUSD = maxOpenRouterUSD
    }
}

/// Counts calls before they are made and refuses the one that would pass a maximum. Claude and Codex are counted
/// per call. OpenRouter is counted in dollars: the call's worst-case cost (the engine's estimate, else a
/// conservative default) is reserved before dispatch and settled to the real cost afterwards, so parallel calls
/// cannot overshoot together. Local calls are free. The counter file is rewritten before the call (so a crash
/// cannot hide one) and every read-modify-write holds an exclusive `flock` on `<file>.lock`.
public actor BudgetGuardClient: TableCalling {
    public static let refusalCode = "buildBudget"
    /// Reserved for an OpenRouter call that carries no estimate.
    public static let defaultReserveUSD = 0.10
    private let inner: any TableCalling
    private let file: URL

    public init(wrapping inner: any TableCalling, budgetFile: URL) { self.inner = inner; file = budgetFile }

    public func budget() throws -> TableBudget {
        let data = try Data(contentsOf: file)
        return try JSONDecoder().decode(TableBudget.self, from: data)
    }
    private func write(_ budget: TableBudget) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(budget).write(to: file, options: .atomic)
    }
    private func refuse(_ message: String) -> TableCallError { TableCallError(code: Self.refusalCode, message: message) }

    /// Runs `body` holding an exclusive lock that other processes using the same budget file also take.
    private func locked<T>(_ body: () throws -> T) throws -> T {
        let descriptor = open(file.path + ".lock", O_RDWR | O_CREAT | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw refuse("The build budget file could not be locked; no call was made.") }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX) == 0 else { throw refuse("The build budget file could not be locked; no call was made.") }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }

    /// Replaces the reserved amount by what the call really cost. Never lowers the spend below what is already counted.
    private func settle(reserved: Double, actual: Double) {
        guard reserved > 0 || actual > 0 else { return }
        _ = try? locked {
            guard var latest = try? budget() else { return }
            latest.openRouterUSD = max(0, latest.openRouterUSD + actual - reserved)
            try? write(latest)
        }
    }

    public func call(_ request: TableCallRequest) async throws -> TableCallReply {
        var reserved = 0.0
        try locked {
            var b: TableBudget
            do { b = try budget() } catch { throw refuse("The build budget file could not be read; no call was made.") }
            switch request.seat.provider {
            case .claude:
                guard b.claudeCalls + 1 <= b.maxClaude else { throw refuse("Build budget: Claude call \(b.claudeCalls + 1) would pass the maximum of \(b.maxClaude).") }
                b.claudeCalls += 1
            case .codex:
                guard b.codexCalls + 1 <= b.maxCodex else { throw refuse("Build budget: Codex call \(b.codexCalls + 1) would pass the maximum of \(b.maxCodex).") }
                b.codexCalls += 1
            case .openrouter:
                reserved = request.estimatedCostUSD.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? Self.defaultReserveUSD
                guard b.openRouterUSD + reserved <= b.maxOpenRouterUSD else {
                    throw refuse(String(format: "Build budget: OpenRouter spend $%.4f plus this call's worst case $%.4f would pass the maximum of $%.2f.",
                                        b.openRouterUSD, reserved, b.maxOpenRouterUSD))
                }
                b.openRouterUSD += reserved
            case .ollama: break
            }
            do { try write(b) } catch { throw refuse("The build budget file could not be written; no call was made.") }
        }
        do {
            let reply = try await inner.call(request)
            if request.seat.provider == .openrouter {
                settle(reserved: reserved, actual: reply.costUSD.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? reserved)
            }
            return reply
        } catch {
            if request.seat.provider == .openrouter {
                // A billed rejection reports its cost; a timeout or cancellation may still have been billed, so it keeps
                // the reservation; any other failure is not charged.
                let failure = error as? TableCallError
                let actual = failure?.costUSD.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? (failure == nil || failure?.code == "timedOut" ? reserved : 0)
                settle(reserved: reserved, actual: actual)
            }
            throw error
        }
    }
}

/// Throws one chosen error at one chosen engine call index, then passes everything through. Used to rehearse
/// pause-and-ask against a real table without waiting for a real limit.
public actor FaultInjectingClient: TableCalling {
    private let inner: any TableCalling
    private let callIndex: Int
    private let error: TableCallError
    private var fired = false

    public init(wrapping inner: any TableCalling, atCallIndex callIndex: Int, error: TableCallError) {
        self.inner = inner; self.callIndex = callIndex; self.error = error
    }

    /// Parses `<callIndex>:<code>[:<retryAfterSeconds>]`.
    public static func parse(_ text: String, wrapping inner: any TableCalling) -> FaultInjectingClient? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard (2...3).contains(parts.count), let index = Int(parts[0]), index >= 0, !parts[1].isEmpty,
              parts[1].utf8.count <= 64, parts[1].allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        var retry: Int?
        if parts.count == 3 { guard let seconds = Int(parts[2]), seconds >= 0 else { return nil }; retry = seconds }
        return FaultInjectingClient(wrapping: inner, atCallIndex: index,
                                    error: TableCallError(code: parts[1], message: "Injected \(parts[1]) for a rehearsal.", retryAfterSeconds: retry))
    }

    public func call(_ request: TableCallRequest) async throws -> TableCallReply {
        if !fired, request.callIndex == callIndex { fired = true; throw error }
        return try await inner.call(request)
    }
}
