import Foundation

/// A historical link to an explicitly checked isolated appearance build.
/// It is neither execution permission nor a claim that files are still unchanged.
public struct ProjectBuildReference: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let jobRevision: Int
    public let rendererVersion: Int
    public let manifestHash: String
    public let buildHash: String
    public let checkedAt: Date
    public static func checked(_ id: UUID, root: URL) async throws -> ProjectBuildReference {
        let job = try await UIImplementationService(root: root).preview(id)
        try Task.checkCancellation()
        guard let manifest = job.manifestHash, let build = job.buildHash, let renderer = job.rendererVersion else {
            throw SessionStoreError.invalid("This appearance build has incomplete evidence.")
        }
        let value = ProjectBuildReference(id: job.id, jobRevision: job.revision, rendererVersion: renderer,
                                         manifestHash: manifest, buildHash: build, checkedAt: Date())
        try value.validate(); return value
    }
    public func matches(_ job: UIWorkerJob) -> Bool {
        job.id == id && job.revision == jobRevision && job.state == "built" && job.rendererVersion == rendererVersion &&
        job.manifestHash == manifestHash && job.buildHash == buildHash
    }
    public func recheck(root: URL) async throws {
        guard matches(try await UIImplementationService(root: root).preview(id)) else {
            throw SessionStoreError.invalid("The linked build record changed. Keep the historical link and review a new one explicitly.")
        }
        try Task.checkCancellation()
    }
    public func validate() throws {
        guard jobRevision > 0, jobRevision < Int.max, [1,2,3,4,5,6].contains(rendererVersion), checkedAt.timeIntervalSince1970.isFinite,
              [manifestHash,buildHash].allSatisfy({$0.count == 64 && $0.allSatisfy(\.isHexDigit)}) else {
            throw SessionStoreError.invalid("Invalid appearance-build reference. Existing work was kept.")
        }
    }
}

public enum ProjectWorkVerdict: String, Codable, CaseIterable, Identifiable, Sendable {
    case needsChanges, accepted
    public var id: String { rawValue }
    public var title: String { self == .accepted ? "Preview accepted by owner" : "Needs changes" }
}
public struct ProjectWorkAssessment: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let scopeVersion: Int
    public let recordedAt: Date
    public let evidenceCheckedAt: Date
    public let verdict: ProjectWorkVerdict
    public let reason: String
    public let unresolved: String
    public let nextStep: String
    public let title: String
    public let notes: String
    public let outcome: String
    public let acceptance: String
    public let builds: [ProjectBuildReference]
    public func validate() throws {
        guard scopeVersion > 0, scopeVersion < Int.max, recordedAt.timeIntervalSince1970.isFinite,
              evidenceCheckedAt.timeIntervalSince1970.isFinite,
              !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, reason.utf8.count <= 4096,
              unresolved.utf8.count <= 4096, nextStep.utf8.count <= 2048,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.utf8.count <= 256,
              notes.utf8.count <= 4096,
              !outcome.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, outcome.utf8.count <= 1200,
              !acceptance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, acceptance.utf8.count <= 2048,
              !builds.isEmpty, builds.count <= 4, Set(builds.map(\.id)).count == builds.count else {
            throw SessionStoreError.invalid("Owner review needs a reason, bounded criteria and linked build evidence.")
        }
        for build in builds { try build.validate() }
    }
}

/// Local project criteria and optional decision origin. Legacy appearance links remain separate; no automatic acceptance.
public struct ProjectWork: Codable, Equatable, Identifiable, Sendable {
    public let version: Int
    public let id: UUID
    public let profileID: String
    public let createdAt: Date
    public internal(set) var revision: Int
    public internal(set) var scopeVersion: Int
    public internal(set) var updatedAt: Date
    public var title: String
    public var outcome: String
    public var acceptance: String
    public var notes: String
    public private(set) var source: ProjectDecisionReference?
    public private(set) var builds: [ProjectBuildReference]
    public private(set) var assessments: [ProjectWorkAssessment]
    public init(profileID: String) {
        version = 1; id = UUID(); self.profileID = profileID; createdAt = Date(); updatedAt = createdAt
        revision = 0; scopeVersion = 0; title = ""; outcome = ""; acceptance = ""; notes = ""
        source = nil; builds = []; assessments = []
    }
    public var currentAssessment: ProjectWorkAssessment? {
        assessments.last { $0.scopeVersion == scopeVersion && $0.title == title && $0.outcome == outcome && $0.acceptance == acceptance && $0.builds == builds }
    }
    public var summary: String {
        if let currentAssessment { return currentAssessment.verdict.title + " · evidence needs recheck" }
        if !assessments.isEmpty { return "Criteria changed · earlier review is historical" }
        return builds.isEmpty ? "Planned locally · inspect Work for implementation evidence" : "Build evidence attached · owner review pending"
    }
    public mutating func setDraftSource(_ value: ProjectDecisionReference?) throws {
        guard revision == 0 else { throw SessionStoreError.invalid("Saved source provenance is immutable.") }
        try value?.validate(); source = value
    }
    public mutating func attach(_ build: ProjectBuildReference) throws {
        try build.validate()
        guard builds.count < 4, !builds.contains(where: {$0.id == build.id}) else {
            throw SessionStoreError.invalid("This build is already linked, or four build links have been reached.")
        }
        builds.append(build)
    }
    public mutating func removeBuild(_ id: UUID) { builds.removeAll { $0.id == id } }
    public func validate(allowCriteriaEdits: Bool = false) throws {
        guard version == 1, profileID.range(of: "^[a-z][a-z0-9-]{0,63}$", options: .regularExpression) != nil,
              revision >= 0, revision < Int.max, scopeVersion >= 0, scopeVersion < Int.max,
              createdAt.timeIntervalSince1970.isFinite, updatedAt.timeIntervalSince1970.isFinite,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.utf8.count <= 256,
              !outcome.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, outcome.utf8.count <= 1200,
              !acceptance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, acceptance.utf8.count <= 2048,
              notes.utf8.count <= 4096, builds.count <= 4, Set(builds.map(\.id)).count == builds.count,
              assessments.count <= 16, Set(assessments.map(\.id)).count == assessments.count else {
            throw SessionStoreError.invalid("Work needs a title (256 bytes), outcome (1200) and acceptance checks (2048); notes allow 4 KB. Existing records were kept.")
        }
        try source?.validate()
        for build in builds { try build.validate() }
        for assessment in assessments {
            try assessment.validate()
            guard assessment.scopeVersion <= scopeVersion else { throw SessionStoreError.invalid("Work review refers to a future criteria version.") }
            if assessment.scopeVersion == scopeVersion && !allowCriteriaEdits {
                guard assessment.title == title, assessment.outcome == outcome, assessment.acceptance == acceptance, assessment.builds == builds else {
                    throw SessionStoreError.invalid("Current review does not match its exact work criteria and build links.")
                }
            }
        }
        guard try JSONEncoder().encode(self).count <= 131_072 else {
            throw SessionStoreError.invalid("This complete work record exceeds 128 KB. Nothing was truncated or saved.")
        }
    }
    fileprivate mutating func assess(verdict: ProjectWorkVerdict, reason: String, unresolved: String, nextStep: String, checkedAt: Date) throws {
        guard revision > 0, assessments.count < 16 else { throw SessionStoreError.invalid("Save the work first; a record allows sixteen retained owner reviews.") }
        let assessment = ProjectWorkAssessment(id: UUID(), scopeVersion: scopeVersion, recordedAt: Date(), evidenceCheckedAt: checkedAt,
                                              verdict: verdict, reason: reason, unresolved: unresolved, nextStep: nextStep,
                                              title: title, notes: notes, outcome: outcome, acceptance: acceptance, builds: builds)
        try assessment.validate(); assessments.append(assessment); try validate()
    }
}

/// Read-only preparation for an owner assessment. Never a model/tool approval.
public struct ProjectWorkReview: Identifiable, Sendable {
    public let id = UUID()
    public let work: ProjectWork
    public let checkedAt: Date
    public static func prepare(_ work: ProjectWork, root: URL, projectID: UUID? = nil) async throws -> ProjectWorkReview {
        guard projectID == nil else {throw SessionStoreError.invalid("BeanieKit appearance assessments belong to Earlier workspace.")}
        try Task.checkCancellation()
        try work.validate()
        guard work.revision > 0, !work.builds.isEmpty,
              try await RoundtableStore(root: root, projectID: projectID).projectWork(work.id) == work else {
            throw SessionStoreError.invalid("Save/reload this work and link an existing built preview before owner review.")
        }
        for build in work.builds { try await build.recheck(root: root) }
        try Task.checkCancellation()
        return ProjectWorkReview(work: work, checkedAt: Date())
    }
    public func assessed(verdict: ProjectWorkVerdict, reason: String, unresolved: String, nextStep: String) throws -> ProjectWork {
        var result = work
        try result.assess(verdict: verdict, reason: reason, unresolved: unresolved, nextStep: nextStep, checkedAt: checkedAt)
        return result
    }
}
