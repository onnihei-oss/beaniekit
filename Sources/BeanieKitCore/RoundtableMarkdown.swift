import Foundation

public struct RoundtableExportOptions: Equatable, Sendable {
    public var includeNotes = false
    public var includeReplies = true
    public init() {}
}

/// Pure, deterministic rendering of a reviewed snapshot. No files, providers or approvals.
public enum RoundtableMarkdown {
    public static func render(_ session: RoundtableSession, options: RoundtableExportOptions,
                              unsavedChanges: Bool = false) throws -> String {
        try session.validate()
        let date = ISO8601DateFormatter()
        var parts = ["# Roundtable", "Planning record only. No model run, task execution or file-change approval is granted by this document.",
                     "Session: \(session.id.uuidString) · revision \(session.revision)",
                     unsavedChanges || session.revision == 0 ? "Snapshot includes unsaved draft changes; export does not save the session." : "Snapshot of a locally saved session.",
                     "## Title", literal(session.title), "## Question", literal(session.prompt),
                     "Mode: \(session.mode) · objective: \(session.objective)",
                     "## Your notes", options.includeNotes ? literal(session.notes) : "Omitted by export choice.",
                     "## Confirmed decisions"]
        let decisions = session.decisions ?? []
        if decisions.isEmpty { parts.append("No owner-confirmed decisions. Model decision briefs remain proposals.") }
        for (index, decision) in decisions.enumerated() {
            parts += ["### Decision \(index + 1)", "Confirmed by owner: \(date.string(from: decision.confirmedAt))",
                      "Decision ID: \(decision.id.uuidString)",
                      "Source: \(decision.sourceRunID.map { "saved run " + $0.uuidString } ?? "owner planning; no run linked")",
                      "#### Recorded question", literal(decision.question), "#### Choice", literal(decision.choice),
                      "#### Rationale", literal(decision.rationale), "#### Dissent and open questions", literal(decision.dissent),
                      "#### Next steps (planning only)", literal(decision.nextSteps)]
            if let shared = decision.sharedCode, !shared.isEmpty {
                parts += ["#### Code shared with the table", literal(shared.joined(separator: "\n"))]
            }
        }
        parts += ["## Saved run history", "Model replies are unverified opinions. No source has been independently verified by this export. Charges are not reported; tokens are not a dollar budget."]
        let runs = session.liveRuns ?? []
        if runs.isEmpty { parts.append("No saved runs.") }
        for (index, run) in runs.enumerated() {
            parts += ["### Run \(index + 1) · \(run.state)", "Run ID: \(run.id.uuidString)",
                      "#### Run question", literal(run.question),
                      "\(run.team == nil ? "CLI" : "Model") turns started: \(run.callsStarted)/\(run.maxCalls) · reported tokens: \(run.reportedTokens)\(run.usageUnknown ? " + unknown usage" : "")",
                      "Limits: \(run.perCallSeconds)s per turn · \(run.totalSeconds)s total · stop before next turn at \(run.tokenStop) reported tokens."]
            if let team = run.team {
                parts += ["#### Reviewed team", literal(team.members.enumerated().map {
                    "Participant \($0.offset + 1): \($0.element.model.provider.rawValue) · requested \($0.element.model.model) · focus: \($0.element.focus)"
                }.joined(separator: "\n")), "Distinct requested model IDs: \(team.distinctModelCount). Requested identities do not independently verify the actual responding model."]
            }
            // Diagnostics, executable paths, runtime files and raw request JSON are never exported.
            if options.includeReplies {
                for (turnIndex, turn) in run.turns.enumerated() {
                    parts += ["#### Reply \(turnIndex + 1)", literal("Role: \(turn.role)\nProvider: \(turn.provider)\nRequested model: \(turn.requestedModel ?? "provider default")\nModel: \(turn.model ?? "not reported")\nState: \(turn.state)\nReported tokens: \(turn.tokens.map(String.init) ?? "unknown")"), literal(turn.response)]
                    if !turn.warnings.isEmpty { parts += ["Warnings", literal(turn.warnings.joined(separator: "\n"))] }
                }
            } else { parts.append("Replies omitted by export choice.") }
        }
        return parts.joined(separator: "\n\n") + "\n"
    }

    /// Keep arbitrary Markdown/HTML and shell-looking text inert and byte-for-byte readable.
    private static func literal(_ value: String) -> String {
        var longest = 0, current = 0
        for char in value {
            if char == "`" { current += 1; longest = max(longest, current) } else { current = 0 }
        }
        let fence = String(repeating: "`", count: max(3, longest + 1))
        return fence + "text\n" + value + "\n" + fence
    }
}
