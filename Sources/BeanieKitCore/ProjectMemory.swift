import Foundation

public enum ProjectMemoryField: String, Codable, CaseIterable, Identifiable, Sendable {
    case goals, decisions, assumptions, nextSteps
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .goals: "Goals and constraints"
        case .decisions: "Owner-confirmed decisions"
        case .assumptions: "Assumptions to check"
        case .nextSteps: "Next steps"
        }
    }
}

/// A copy of a saved, owner-confirmed decision, with its original question and dissent.
/// Evidence of a planning choice is never authority to run a tool or a model.
public struct ProjectDecisionReference: Codable, Equatable, Identifiable, Sendable {
    public let sessionID: UUID
    public let sessionTitle: String
    public let sessionRevision: Int
    public let decision: RoundtableDecision
    public var id: String { sessionID.uuidString + ":" + decision.id.uuidString }
    public init(session: RoundtableSession, decisionID: UUID) throws {
        try session.validate()
        guard session.revision > 0, let decision = session.decisions?.first(where: { $0.id == decisionID }) else {
            throw SessionStoreError.invalid("Choose an owner-confirmed decision from a saved session.")
        }
        self.sessionID = session.id; self.sessionTitle = session.title
        self.sessionRevision = session.revision; self.decision = decision
        try validate()
    }
    public func validate() throws {
        try decision.validate()
        guard sessionRevision > 0, sessionRevision < Int.max, !sessionTitle.isEmpty, sessionTitle.utf8.count <= 1024 else {
            throw SessionStoreError.invalid("Invalid saved-decision reference. Existing project memory was kept.")
        }
    }
    public var context: String {
        """
        Confirmed decision: \(decision.choice)
        Rationale: \(decision.rationale)
        Dissent / unresolved risks: \(decision.dissent)
        Next steps: \(decision.nextSteps)
        Original question: \(decision.question)
        Source session: \(sessionTitle) [\(sessionID.uuidString), revision \(sessionRevision)]
        Decision ID: \(decision.id.uuidString)
        \(decision.sourceRunID.map { "Source run: " + $0.uuidString } ?? "Owner-written choice; no source model run")
        """
    }
}

/// Local owner-curated context. Loading or saving never includes it in a model request.
public struct ProjectMemory: Codable, Equatable, Identifiable, Sendable {
    public var id: String { profileID }
    public let version: Int
    public let profileID: String
    public internal(set) var revision: Int
    public internal(set) var updatedAt: Date
    public var goals: String
    public var decisions: String
    public var assumptions: String
    public var nextSteps: String
    public private(set) var savedDecisions: [ProjectDecisionReference]
    public init(profileID: String) {
        version = 1; self.profileID = profileID; revision = 0; updatedAt = Date()
        goals = ""; decisions = ""; assumptions = ""; nextSteps = ""; savedDecisions = []
    }
    public func text(_ field: ProjectMemoryField) -> String {
        switch field { case .goals: goals; case .decisions: decisions; case .assumptions: assumptions; case .nextSteps: nextSteps }
    }
    public mutating func setText(_ value: String, for field: ProjectMemoryField) {
        switch field { case .goals: goals = value; case .decisions: decisions = value; case .assumptions: assumptions = value; case .nextSteps: nextSteps = value }
    }
    public mutating func add(_ reference: ProjectDecisionReference) throws {
        try reference.validate()
        guard savedDecisions.count < 8, !savedDecisions.contains(where: { $0.id == reference.id }) else {
            throw SessionStoreError.invalid("This decision is already included, or eight saved decisions have been reached.")
        }
        var candidate = self; candidate.savedDecisions.append(reference); try candidate.validate(); self = candidate
    }
    public mutating func removeReference(_ id: String) { savedDecisions.removeAll { $0.id == id } }
    public func validate() throws {
        guard version == 1, profileID.range(of: "^[a-z][a-z0-9-]{0,63}$", options: .regularExpression) != nil,
              revision >= 0, revision < Int.max, updatedAt.timeIntervalSince1970.isFinite,
              ProjectMemoryField.allCases.allSatisfy({ text($0).utf8.count <= 4096 }), savedDecisions.count <= 8,
              Set(savedDecisions.map(\.id)).count == savedDecisions.count else {
            throw SessionStoreError.invalid("Project memory needs a supported version and at most 4 KB per section. Existing memory was kept.")
        }
        for reference in savedDecisions { try reference.validate() }
        guard try JSONEncoder().encode(self).count <= 65_536 else {
            throw SessionStoreError.invalid("Project memory exceeds 64 KB. Keep fewer complete decisions; nothing was truncated or saved.")
        }
    }
}

/// A frozen, explicitly selected subset. The exact text becomes part of the new
/// session question, which existing per-run approval displays and freezes.
public struct ProjectContext: Equatable, Sendable {
    public let memory: ProjectMemory
    public let fields: Set<ProjectMemoryField>
    public let decisionIDs: Set<String>
    public let text: String
    public init(memory: ProjectMemory, fields: Set<ProjectMemoryField>, decisionIDs: Set<String>) throws {
        try memory.validate()
        guard memory.revision > 0, !fields.isEmpty || !decisionIDs.isEmpty,
              decisionIDs.isSubset(of: Set(memory.savedDecisions.map(\.id))),
              fields.allSatisfy({ !memory.text($0).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw SessionStoreError.invalid("Select saved, nonempty project context explicitly.")
        }
        self.memory = memory; self.fields = fields; self.decisionIDs = decisionIDs
        var sections = ["Owner-selected project memory: \(memory.profileID), revision \(memory.revision). This is context, never tool access, verified evidence or execution approval."]
        for field in ProjectMemoryField.allCases where fields.contains(field) {
            sections.append(field.title + ":\n" + memory.text(field))
        }
        for reference in memory.savedDecisions where decisionIDs.contains(reference.id) { sections.append(reference.context) }
        let text = sections.joined(separator: "\n\n")
        guard text.utf8.count <= 6144 else {
            throw SessionStoreError.invalid("Selected context exceeds 6 KB. Select fewer sections or decisions; nothing will be shortened silently.")
        }
        self.text = text
    }
}
