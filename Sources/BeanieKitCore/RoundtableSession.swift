import Foundation

/// A local draft, roster, run history and owner decisions. Execution approval is never persisted.
public struct RoundtableSession: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var title = "Untitled Roundtable"
    public var prompt = "What should BeanieKit build next to make Roundtable planning more useful?"
    public var mode = "quick"
    public var objective = "plan"
    public var notes = ""
    /// Owner-authored context, never automatically included in a provider request.
    public internal(set) var localPlanningBrief: String?
    public private(set) var previewJSON: String?
    public var createdAt = Date()
    public internal(set) var updatedAt = Date()
    public internal(set) var revision = 0
    public internal(set) var payloadVersion: Int
    public internal(set) var liveRuns: [LiveRunResult]?
    public internal(set) var decisions: [RoundtableDecision]?
    public internal(set) var localReplies: [SavedLocalReply]?
    public internal(set) var teamConfiguration: TeamConfiguration?
    /// Table runs live in a side table; the session only references those a decision was recorded on (payload v8).
    public internal(set) var tableRunRefs: [TableRunRef]?

    public init() { payloadVersion = 7 }

    /// 7 unless the session carries table-run references, which need 8.
    public var requiredPayloadVersion: Int { tableRunRefs == nil ? 7 : 8 }

    mutating func recordTableRunRef(_ ref: TableRunRef) throws {
        var refs = tableRunRefs ?? []
        if let existing = refs.first(where: { $0.id == ref.id }) {
            guard existing == ref else { throw SessionStoreError.invalid("This table run is already referenced with a different question.") }
            return
        }
        refs.append(ref)
        var candidate = self; candidate.tableRunRefs = refs; candidate.payloadVersion = max(payloadVersion, 8)
        try candidate.validateTableRunRefs()
        tableRunRefs = refs; payloadVersion = candidate.payloadVersion
    }

    private func validateTableRunRefs() throws {
        guard let tableRunRefs else { return }
        guard payloadVersion >= 8, tableRunRefs.count <= 50, Set(tableRunRefs.map(\.id)).count == tableRunRefs.count,
              tableRunRefs.allSatisfy({ $0.question.utf8.count <= 8192 }) else {
            throw SessionStoreError.invalid("Invalid table run references; at most fifty, each question up to 8 KB, and payload v8.")
        }
    }

    public mutating func updateInputs(prompt: String, mode: String, objective: String) {
        if self.prompt != prompt || self.mode != mode || self.objective != objective { previewJSON = nil }
        self.prompt = prompt; self.mode = mode; self.objective = objective
    }

    public mutating func recordPreview(_ json: String) throws {
        _ = try JSONDecoder().decode(TeamPreview.self, from: Data(json.utf8))
        previewJSON = json
    }

    public func validate() throws {
        guard [1, 2, 3, 4, 5, 6, 7, 8].contains(payloadVersion) else { throw SessionStoreError.invalid("This session needs a newer BeanieKit version.") }
        try validateTableRunRefs()
        if let teamConfiguration { guard payloadVersion >= 6 else { throw SessionStoreError.invalid("Team setup needs payload v6.") }; try teamConfiguration.validate() }
        guard payloadVersion >= 7 || (teamConfiguration?.discusses != true && liveRuns?.contains(where: { $0.team?.discusses == true }) != true) else {
            throw SessionStoreError.invalid("Peer discussion needs payload v7. Existing records were kept.")
        }
        if let localReplies {
            guard payloadVersion >= 5, localReplies.count <= 10,
                  Set(localReplies.map(\.id)).count == localReplies.count else {
                throw SessionStoreError.invalid("At most ten distinct local replies fit in a session. Start a new session for more trials.")
            }
            for reply in localReplies { try reply.validate() }
        }
        if let localPlanningBrief {
            guard payloadVersion >= 4, localPlanningBrief.utf8.count <= 2048 else {
                throw SessionStoreError.invalid("The local planning brief must fit in 2048 UTF-8 bytes.")
            }
        }
        guard ["quick", "deep"].contains(mode), ["brainstorm", "plan", "review"].contains(objective),
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.utf8.count <= 1024, prompt.utf8.count <= 262_144, notes.utf8.count <= 524_288,
              (previewJSON?.utf8.count ?? 0) <= 1_048_576, revision >= 0, revision < Int.max,
              createdAt.timeIntervalSince1970.isFinite, updatedAt.timeIntervalSince1970.isFinite else {
            throw SessionStoreError.invalid("Invalid session fields or session too large. Shorten the title, question or notes.")
        }
        if let previewJSON { _ = try JSONDecoder().decode(TeamPreview.self, from: Data(previewJSON.utf8)) }
        if let liveRuns {
            guard payloadVersion >= 2, liveRuns.count <= 10 else { throw SessionStoreError.invalid("Invalid session run history.") }
            guard payloadVersion >= 6 || liveRuns.allSatisfy({ $0.team == nil }) else { throw SessionStoreError.invalid("Team runs need payload v6.") }
            for run in liveRuns { try run.validate() }
        }
        if let decisions {
            guard payloadVersion >= 3, decisions.count <= 20, Set(decisions.map(\.id)).count == decisions.count else {
                throw SessionStoreError.invalid("Invalid decision history; at most twenty decisions per session.")
            }
            for decision in decisions {
                try decision.validate()
                if let runID = decision.sourceRunID {
                    guard liveRuns?.contains(where: { $0.id == runID && $0.question == decision.question }) == true
                            || tableRunRefs?.contains(where: { $0.id == runID && $0.question == decision.question }) == true else {
                        throw SessionStoreError.invalid("A decision refers to a missing or different run.")
                    }
                }
            }
        }
    }
}

public struct TableRunRef: Codable, Equatable, Sendable {
    public let id: UUID
    public let question: String
    public init(id: UUID, question: String) { self.id = id; self.question = question }
}

public struct SessionSummary: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let updatedAt: Date
    public let hasPreview: Bool
}

public enum SessionStoreError: LocalizedError {
    case invalid(String)
    public var errorDescription: String? { if case let .invalid(message) = self { return message }; return nil }
}
