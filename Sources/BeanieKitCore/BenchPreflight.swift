import Foundation

// Roundtable benchmark: what the selected tasks x arms may cost, worst case, before any call is made.

public struct BenchPreflightLine: Equatable, Sendable {
    public var arm: String
    public var runs: Int
    public var worstCaseCalls: Int
    public var callsByProvider: [String: Int]
    public var openRouterUSD: Double
}

public struct BenchPreflightReport: Equatable, Sendable {
    public var lines: [BenchPreflightLine]
    public var callsByProvider: [String: Int]
    public var worstCaseCalls: Int
    public var openRouterUSD: Double
    public var warnings: [String]

    public var text: String {
        var out = ["Preflight (worst case, repairs and fix passes included; nothing has been called yet):"]
        for l in lines {
            out.append("  \(l.arm): \(l.runs) runs, up to \(l.worstCaseCalls) calls (" + Self.providers(l.callsByProvider) + ")"
                       + (l.openRouterUSD > 0 ? String(format: ", OpenRouter up to $%.2f", l.openRouterUSD) : ""))
        }
        out.append("  Total: up to \(worstCaseCalls) calls (" + Self.providers(callsByProvider) + String(format: "); OpenRouter up to $%.2f", openRouterUSD))
        out += warnings.map { "  Note: " + $0 }
        return out.joined(separator: "\n")
    }
    private static func providers(_ counts: [String: Int]) -> String {
        counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
    }
}

public enum BenchPreflight {
    /// Worst-case calls by provider for a table setup, matching `TablePlan.worstCaseCalls` (every call may need one repair).
    static func callsByProvider(_ setup: TableSetup, forkOnly: Bool = false) -> [String: Int] {
        var out: [String: Int] = [:]
        func add(_ seat: TableSeat, _ n: Int) { out[seat.provider.rawValue, default: 0] += n }
        if !forkOnly {
            for seat in setup.drafters { add(seat, 2); add(seat, 2); for _ in 0..<setup.challengeRounds { add(seat, 2) } }
        }
        if let editor = setup.editorPool.first {
            add(editor, 2); add(editor, 2)
            if let auditor = setup.auditorPool.first(where: { $0.family != editor.family }) ?? setup.auditorPool.first { add(auditor, 2) }
        }
        return out
    }

    /// Estimates every (task, arm, repeat). Direct arms: solo 1 call, self-refine 3, best-of-3 4. Table arms: the plan's own worst case
    /// (`TablePlan.worstCaseCalls`) and `TablePreflight`'s worst-case OpenRouter dollars. A fuse arm counts its edit, audit and fix calls
    /// (its dollars are the base table's worst case, an upper bound that counts the kept stages again).
    public static func estimate(tasks: [BenchTask], arms: BenchArmsFile, registry: [RegistryModel],
                                presets: @Sendable (TableTier, TableMode) async throws -> TableSetup) async throws -> BenchPreflightReport {
        var lines: [BenchPreflightLine] = []
        var warnings: [String] = []
        for arm in arms.arms {
            var line = BenchPreflightLine(arm: arm.id, runs: 0, worstCaseCalls: 0, callsByProvider: [:], openRouterUSD: 0)
            for task in tasks {
                let repeats = task.runTwice && arms.repeatRunTwice ? 2 : 1
                line.runs += repeats
                var calls: [String: Int] = [:], usd = 0.0
                if arm.isDirect, let model = arm.model {
                    let n = arm.kind == .solo ? 1 : (arm.kind == .selfRefine ? 3 : 4)
                    calls[model.provider.rawValue] = n
                } else {
                    let basis = arm.kind == .fuse ? arms.arms.first { $0.id == arm.of } : arm
                    guard let basis, let setup = try await basis.setup(mode: task.mode, presets: presets) else { continue }
                    do { _ = try TablePlan(sessionID: UUID(), question: task.question, setup: setup) }
                    catch { throw SessionStoreError.invalid("Arm \(arm.id) on \(task.id): \(error.localizedDescription)") }
                    calls = callsByProvider(arm.kind == .fuse ? BenchArm.fused(setup) : setup, forkOnly: arm.kind == .fuse)
                    let estimate = TablePreflight.estimate(setup: setup, registry: registry, monthSpentUSD: 0, keyLimitRemainingUSD: nil)
                    usd = estimate.worstCaseOpenRouterUSD
                    for w in estimate.warnings where w.hasPrefix("No price known") && !warnings.contains(w) { warnings.append(w) }
                }
                for (provider, n) in calls { line.callsByProvider[provider, default: 0] += n * repeats }
                line.openRouterUSD += usd * Double(repeats)
            }
            line.worstCaseCalls = line.callsByProvider.values.reduce(0, +)
            lines.append(line)
        }
        var total: [String: Int] = [:]
        for l in lines { for (p, n) in l.callsByProvider { total[p, default: 0] += n } }
        return BenchPreflightReport(lines: lines, callsByProvider: total, worstCaseCalls: total.values.reduce(0, +),
                                    openRouterUSD: lines.map(\.openRouterUSD).reduce(0, +), warnings: warnings)
    }
}
