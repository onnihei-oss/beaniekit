import Foundation

/// Read-only presentation of retained evidence. This creates no execution permission.
public struct TeamRunPresentation: Sendable {
    public enum StepState: String, Sendable { case reply, working, stopped, pending, notReached }
    public struct Step: Sendable {
        public let number: Int
        public let label: String
        public let state: StepState
    }
    public let title: String
    public let counts: String
    public let usage: String
    public let currentTurn: String?
    public let steps: [Step]
    public let isComplete: Bool
    public init(_ run: LiveRunResult) {
        isComplete = run.state == "complete"
        title = isComplete ? "Discussion complete" : run.state == "running" ? "Discussion in progress" : run.state == "cancelled" ? "Discussion cancelled" : "Discussion stopped"
        let replies = run.turns.filter { $0.state == "succeeded" && !$0.response.isEmpty }.count
        counts = "\(replies) \(replies == 1 ? "reply" : "replies") received · \(run.callsStarted)/\(run.maxCalls) model turns started"
        usage = "\(run.reportedTokens.formatted()) reported tokens" + (run.usageUnknown ? " + unknown usage" : "") + " · charge not reported"
        currentTurn = run.turns.last.map { turn in
            let provider = TeamProvider(rawValue: turn.provider)?.title ?? "Unreported provider"
            return "\(turn.role) · \(provider) · \(turn.requestedModel ?? "model not reported")"
        }
        steps = (0..<run.maxCalls).map { index in
            let state: StepState
            if index < run.turns.count {
                let turn = run.turns[index]
                if turn.state == "succeeded" && !turn.response.isEmpty { state = .reply }
                else if turn.state == "running" && run.state == "running" { state = .working }
                else { state = .stopped }
            } else { state = run.state == "running" ? .pending : .notReached }
            let role = run.team.map { $0.role(at: index) } ?? "Turn \(index + 1)"
            let description: String
            switch state {
            case .reply: description = "reply received; run outcome shown separately"
            case .working: description = "in progress"
            case .stopped: description = "interrupted or rejected"
            case .pending: description = "pending"
            case .notReached: description = "not reached"
            }
            return Step(number: index + 1, label: "\(role): \(description)", state: state)
        }
    }
}
