import Foundation

/// A manually confirmed planning record, never execution or provider approval.
public struct RoundtableDecision: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let confirmedAt: Date
    public let question: String
    public let sourceRunID: UUID?
    public let choice: String
    public let rationale: String
    public let dissent: String
    public let nextSteps: String
    /// The code the source Table run was shown: one line per file (label, line range, SHA-256). Absent in older records.
    public let sharedCode: [String]?

    public init(session: RoundtableSession, sourceRunID: UUID? = nil, choice: String,
                rationale: String, dissent: String, nextSteps: String, sharedCode: [String]? = nil) throws {
        let source = session.liveRuns?.first { $0.id == sourceRunID }
        let tableSource = session.tableRunRefs?.first { $0.id == sourceRunID }
        guard sourceRunID == nil || source != nil || tableSource != nil else { throw SessionStoreError.invalid("Choose a saved run in this session.") }
        id = UUID(); confirmedAt = Date()
        question = source?.question ?? tableSource?.question ?? session.prompt
        self.sourceRunID = sourceRunID; self.choice = choice; self.rationale = rationale
        self.dissent = dissent; self.nextSteps = nextSteps; self.sharedCode = sharedCode
        try validate()
    }

    public func validate() throws {
        guard !choice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              choice.utf8.count <= 8192, rationale.utf8.count <= 16_384,
              dissent.utf8.count <= 16_384, nextSteps.utf8.count <= 16_384,
              question.utf8.count <= 262_144, confirmedAt.timeIntervalSince1970.isFinite else {
            throw SessionStoreError.invalid("Enter a decision (up to 8 KB); supporting fields allow 16 KB each.")
        }
        guard (sharedCode?.count ?? 0) <= 64, sharedCode?.allSatisfy({ $0.utf8.count <= 400 && !$0.contains("\n") }) ?? true else {
            throw SessionStoreError.invalid("The shared-code list of a decision is too long.")
        }
    }
}
