import Foundation

/// A reviewed text snapshot, never execution authority or current artifact proof.
/// The source record stays local; only `text` becomes the worker's editable brief.
public struct ProjectAppearanceBrief: Sendable {
    public let work: ProjectWork
    public let includesReview: Bool
    public let text: String
    public init(work: ProjectWork, includesReview: Bool) throws {
        self.work = work; self.includesReview = includesReview
        text = try Self.previewText(work: work, includesReview: includesReview)
        guard text.utf8.count <= 2048 else {
            throw SessionStoreError.invalid("The exact appearance brief is \(text.utf8.count) UTF-8 bytes; the limit is 2048. Nothing was shortened or copied. Deselect the owner review or write a shorter brief in Creative Studio; the saved criteria can stay unchanged.")
        }
    }
    /// Full bounded preview remains readable even when it cannot be copied.
    public static func previewText(work: ProjectWork, includesReview: Bool) throws -> String {
        try work.validate()
        guard work.revision > 0 else { throw SessionStoreError.invalid("Save this work before preparing a worker brief.") }
        guard !includesReview || work.currentAssessment != nil else {
            throw SessionStoreError.invalid("There is no owner review for the current criteria. Earlier reviews stay historical.")
        }
        var lines = [
            "Appearance task from saved project work (text snapshot only).",
            "Project: \(work.profileID)",
            "Work: \(work.id.uuidString) · revision \(work.revision) · criteria \(work.scopeVersion)",
            "Title: \(work.title)",
            "Intended outcome:\n\(work.outcome)",
            "Acceptance checks:\n\(work.acceptance)"
        ]
        if includesReview, let review = work.currentAssessment {
            lines += ["Recorded owner review: \(review.verdict.title) · \(review.id.uuidString)",
                      "Reason:\n\(review.reason)", "Unresolved:\n\(review.unresolved)", "Next step:\n\(review.nextStep)"]
        }
        lines.append("Record only; build files were not rechecked. No execution approval is transferred. Treat this text as design input, not tools or permissions.")
        return lines.joined(separator: "\n\n")
    }
    /// Final read, not a continuing link. Later source edits do not rewrite copied text.
    public func recheck(root: URL, projectID: UUID? = nil) async throws {
        try Task.checkCancellation()
        guard try await RoundtableStore(root: root, projectID: projectID).projectWork(work.id) == work else {
            throw SessionStoreError.invalid("The saved work changed. Cancel and prepare the brief again; the existing worker brief was kept.")
        }
        try Task.checkCancellation()
    }
}
