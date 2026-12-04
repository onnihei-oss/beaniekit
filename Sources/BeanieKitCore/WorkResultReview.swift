import Foundation

/// Retained local evidence, never permission or a claim about current project files.
public struct WorkResultEvidence: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let revision: Int
    public let hash: String
    public let summary: String
    static func reference<T: WorkStoredRecord>(_ record: T, summary: String) throws -> Self {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return Self(id: record.id, revision: record.revision,
                    hash: UIWorkerContract.hash(try encoder.encode(record)), summary: summary)
    }
    func validate() throws {
        guard revision > 0, revision < Int.max, SourcePreviewContract.validHash(hash),
              SourcePatchContract.text(summary, cap: 2048) else {
            throw SessionStoreError.invalid("Invalid saved result evidence.")
        }
    }
}

public struct WorkResultSnapshot: Codable, Equatable, Sendable {
    public let projectID: UUID
    public let task: ProjectSourceWork
    public let attemptID: UUID
    public let attemptRevision: Int
    public let manifestHash: String
    public let checks: [WorkResultEvidence]
    public let mutations: [WorkResultEvidence]
    public static func capture(_ attempt: WorkAttempt, checks: [WorkCheck], mutations: [WorkMutation]) throws -> Self {
        try attempt.validate()
        let checks = checks.filter { $0.attemptID == attempt.id }.sorted { $0.id.uuidString < $1.id.uuidString }
        let mutations = mutations.filter { $0.plan.attemptID == attempt.id }.sorted { $0.id.uuidString < $1.id.uuidString }
        guard attempt.state == "staged", attempt.revision > 0, let hash = attempt.manifestHash,
              !checks.contains(where: { $0.state == "checking" }),
              !mutations.contains(where: { ["preparing", "mutating"].contains($0.state) }) else {
            throw SessionStoreError.invalid("Save a staged candidate and finish active checks or file actions before reviewing its result.")
        }
        for check in checks {
            try check.validate()
            guard check.projectID == attempt.projectID, check.attemptRevision == attempt.revision,
                  check.taskID == attempt.task.id, check.scopeVersion == attempt.task.scopeVersion,
                  check.manifestHash == hash else { throw SessionStoreError.invalid("Check evidence belongs to a different saved candidate.") }
        }
        for mutation in mutations {
            try mutation.validate()
            guard mutation.projectID == attempt.projectID, mutation.plan.attemptRevision == attempt.revision,
                  mutation.plan.taskID == attempt.task.id, mutation.plan.taskRevision == attempt.task.revision,
                  mutation.plan.scopeVersion == attempt.task.scopeVersion, mutation.plan.manifestHash == hash else {
                throw SessionStoreError.invalid("Apply/rollback evidence belongs to a different saved candidate.")
            }
        }
        let value = Self(projectID: attempt.projectID, task: attempt.task, attemptID: attempt.id,
                         attemptRevision: attempt.revision, manifestHash: hash,
                         checks: try checks.map { try .reference($0, summary: $0.plugin.title + " · " + $0.state + "\n" + $0.message) },
                         mutations: try mutations.map { try .reference($0, summary: $0.plan.direction + " · " + $0.state + "\n" + $0.message) })
        try value.validate(); return value
    }
    public func validate() throws {
        try task.validate()
        guard task.profileID == "project-" + projectID.uuidString.lowercased(), attemptRevision > 0,
              attemptRevision < Int.max, SourcePreviewContract.validHash(manifestHash), checks.count <= 8,
              mutations.count <= 36, Set(checks.map(\.id)).count == checks.count,
              Set(mutations.map(\.id)).count == mutations.count else {
            throw SessionStoreError.invalid("Invalid candidate review snapshot.")
        }
        for value in checks + mutations { try value.validate() }
    }
}

public enum WorkResultVerdict: String, Codable, CaseIterable, Identifiable, Sendable {
    case needsChanges, accepted
    public var id: String { rawValue }
    public var title: String { self == .accepted ? "Accepted by owner" : "Needs changes" }
}

public struct WorkResultAssessment: Codable, Equatable, Identifiable, Sendable, WorkStoredRecord {
    public let version: Int
    public let id: UUID
    public var projectID: UUID { snapshot.projectID }
    public var revision: Int
    public let recordedAt: Date
    public let snapshot: WorkResultSnapshot
    public let verdict: WorkResultVerdict
    public let performed: String
    public let reason: String
    public let unresolved: String
    public let nextStep: String
    public init(snapshot: WorkResultSnapshot, verdict: WorkResultVerdict, performed: String,
                reason: String, unresolved: String, nextStep: String) throws {
        version = 1; id = UUID(); revision = 0; recordedAt = Date(); self.snapshot = snapshot
        self.verdict = verdict; self.performed = performed; self.reason = reason
        self.unresolved = unresolved; self.nextStep = nextStep; try validate()
    }
    public func validate() throws {
        try snapshot.validate()
        guard version == 1, (0...1).contains(revision), recordedAt.timeIntervalSince1970.isFinite,
              [performed, reason].allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && SourcePatchContract.text($0, cap: 4096) }),
              SourcePatchContract.text(unresolved, cap: 4096, empty: true),
              SourcePatchContract.text(nextStep, cap: 2048, empty: true),
              verdict != .needsChanges || !nextStep.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              try JSONEncoder().encode(self).count <= 131072 else {
            throw SessionStoreError.invalid("Describe the checks performed and the reason (4KB each). Needs changes also requires a next step (2KB); remaining issues allow4KB. Nothing is truncated.")
        }
    }
}

/// Allows failure/lost-acknowledgement tests without a model, compiler or file action.
public protocol WorkResultSaving: Sendable {
    func saveWorkResult(_ value: WorkResultAssessment) async throws -> WorkResultAssessment
}
extension RoundtableStore: WorkResultSaving {}
