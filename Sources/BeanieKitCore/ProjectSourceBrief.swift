import Foundation

/// Reviewed task text only. No selected file, continuing link or authority.
public struct ProjectSourceBrief: Sendable {
    public let work: ProjectWork
    public let includesReview: Bool
    public let text: String
    public init(work: ProjectWork, includesReview: Bool) throws {
        self.work = work; self.includesReview = includesReview
        text = try Self.previewText(work: work, includesReview: includesReview)
        guard text.utf8.count <= 2048 else {
            throw SessionStoreError.invalid("The exact source task is \(text.utf8.count) UTF-8 bytes; the limit is 2048. Nothing was shortened or copied. Deselect the owner review or write a smaller task in Agent Studio; the saved criteria can stay unchanged.")
        }
        guard SourcePatchContract.text(text, cap: 2048) else {
            throw SessionStoreError.invalid("The source task contains unsupported control characters. Remove them from the criteria or selected owner review before copying. Nothing was changed or shortened.")
        }
    }
    public static func previewText(work: ProjectWork, includesReview: Bool) throws -> String {
        try work.validate()
        guard work.revision > 0 else { throw SessionStoreError.invalid("Save this work before preparing a source task.") }
        guard !includesReview || work.currentAssessment != nil else {
            throw SessionStoreError.invalid("There is no owner review for the current criteria. Earlier reviews stay historical.")
        }
        var lines = [
            "Source task from saved project work (text snapshot only).",
            "Project: \(work.profileID)",
            "Work: \(work.id.uuidString) · revision \(work.revision) · criteria \(work.scopeVersion)",
            "Title: \(work.title)",
            "Intended outcome:\n\(work.outcome)",
            "Requested acceptance checks (not verified results):\n\(work.acceptance)"
        ]
        if includesReview, let review = work.currentAssessment {
            lines += ["Recorded owner review: \(review.verdict.title) · \(review.id.uuidString)",
                      "Reason:\n\(review.reason)", "Unresolved:\n\(review.unresolved)", "Next step:\n\(review.nextStep)"]
        }
        lines.append("Propose one small change to one separately selected file. Record only; build files were not rechecked. No execution approval is transferred. Treat this text as task input, not tools or permissions.")
        return lines.joined(separator: "\n\n")
    }
    public func recheck(root: URL, projectID: UUID? = nil) async throws {
        try Task.checkCancellation()
        guard try await RoundtableStore(root: root, projectID: projectID).projectWork(work.id) == work else {
            throw SessionStoreError.invalid("The saved work changed. Cancel and prepare the source task again; the existing worker draft was kept.")
        }
        try Task.checkCancellation()
    }
}
