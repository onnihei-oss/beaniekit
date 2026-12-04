import Foundation

/// Whether the owner's local model service can be used right now.
public enum LocalStatus: Equatable, Sendable {
    case checking, ready, unreachable, cloudOn

    /// Reachable and in local-only mode is ready; reachable with cloud features on is not usable; no answer is unreachable.
    public static func from(_ readiness: LocalReadiness) -> LocalStatus {
        guard readiness.ollama == "Service reachable" else { return .unreachable }
        return readiness.cloudDisabled ? .ready : .cloudOn
    }

    public static let unreachableReason = "Ollama isn't running or didn't answer. Open Ollama, then press Check again."
    public static let cloudOnReason = "Ollama's cloud features are on, so local seats are off. Add \"disable_ollama_cloud\": true to ~/.ollama/server.json (or set OLLAMA_NO_CLOUD=1) and restart Ollama."

    /// Why Ollama models cannot be seated, in priority order: no answer, cloud on, not installed. Nil when installed and ready.
    public func reason(model: String, installed: Bool) -> String? {
        switch self {
        case .unreachable: return Self.unreachableReason
        case .cloudOn: return Self.cloudOnReason
        case .checking: return installed ? nil : "Checking for Ollama\u{2026}"
        case .ready: return installed ? nil : "Not installed. Run: ollama pull \(model)"
        }
    }

    /// Seconds to wait before each retry while Ollama does not answer.
    public static let backoff: [Double] = [0.5, 1, 2, 4]
}

public enum TableMemoryText {
    /// The approval sheet's lines about local seats: what loads, and a warning when macOS will have to make room.
    /// Empty when the plan has no local seat.
    public static func approvalLines(setup: TableSetup, fit: LocalMemoryFit) -> [String] {
        var seen = Set<String>(), models: [(name: String, verdict: LocalMemoryFit.Verdict)] = []
        for seat in setup.allSeats where seat.provider == .ollama && seen.insert(seat.model).inserted {
            models.append((seat.model, fit.verdict(weights: seat.bytes ?? 0)))
        }
        guard !models.isEmpty else { return [] }
        func part(_ m: (name: String, verdict: LocalMemoryFit.Verdict)) -> String {
            "\(TableNames.display(m.name)) (~\(LocalMemoryFit.gigabytes(m.verdict.need)))"
        }
        var lines = [models.count == 1 ? "Loads \(part(models[0]))." : "Loads " + models.map(part).joined(separator: " and ") + ", one at a time."]
        if models.contains(where: { if case .tight = $0.verdict { return true }; return false }) {
            lines.append("About \(LocalMemoryFit.gigabytes(fit.freeNowBytes)) is free now, so macOS will move other apps to disk while "
                         + (models.count == 1 ? "it loads." : "the larger one loads."))
        }
        return lines
    }
}
