import Foundation

/// An immutable planning record, never an execution or approval ticket.
public struct SavedLocalReply: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let sourceSessionID: UUID
    public let question: String
    public let brief: String
    public let modelName: String
    public let modelDigest: String
    public let modelBytes: Int64
    public let maxOutputTokens: Int
    public let contextTokens: Int
    public let timeoutSeconds: Int
    public let completedAt: Date
    public let reply: LocalTrialReply

    public init(plan: LocalTrialPlan, reply: LocalTrialReply, completedAt: Date = Date()) throws {
        id = plan.id; sourceSessionID = plan.sessionID; question = plan.question; brief = plan.brief
        modelName = plan.model.name; modelDigest = plan.model.digest; modelBytes = plan.model.bytes
        maxOutputTokens = plan.maxOutputTokens; contextTokens = 2048; timeoutSeconds = plan.timeoutSeconds
        self.completedAt = completedAt; self.reply = reply
        guard plan.model.localWeights else { throw SessionStoreError.invalid("Only a verified local trial can be saved.") }
        try validate()
    }

    public func validate() throws {
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              brief.utf8.count <= 2048, question.utf8.count + brief.utf8.count <= 4096,
              !modelName.isEmpty, modelName.utf8.count <= 256, reply.model == modelName,
              modelDigest.count == 64, modelDigest.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              modelBytes > 1_048_576, maxOutputTokens == 256, contextTokens == 2048, timeoutSeconds == 60,
              completedAt.timeIntervalSince1970.isFinite,
              !reply.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, reply.text.utf8.count <= 40_000,
              reply.elapsedSeconds.isFinite, reply.elapsedSeconds >= 0,
              [reply.promptTokens, reply.outputTokens].allSatisfy({ $0.map { (0...1_000_000).contains($0) } ?? true }),
              (reply.outputTokens ?? 0) < maxOutputTokens || reply.outputLimitReached else {
            throw SessionStoreError.invalid("Invalid or oversized local reply record. Existing sessions were kept.")
        }
    }
}
