import Foundation

/// A frozen metadata reference, not a fresh artifact check or execution approval.
public struct UIAppearanceParent: Codable, Equatable, Sendable {
    public let id: UUID
    public let revision: Int
    public let rendererVersion: Int
    public let recordHash: String
    public let style: UIWorkerStyle
    public init(job: UIWorkerJob) throws {
        try job.validate()
        guard job.revision > 0, ["awaitingBuild", "built"].contains(job.state), let style = job.style,
              let renderer = job.rendererVersion, job.state != "built" || job.buildHash != nil else {
            throw SessionStoreError.invalid("Choose a saved appearance candidate with a complete style. No model or build was started.")
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        id = job.id; revision = job.revision; rendererVersion = renderer
        recordHash = UIWorkerContract.hash(try encoder.encode(job)); self.style = style
        try validate()
    }
    public func validate() throws {
        try style.validate()
        guard revision > 0, revision < Int.max, [1,2,3,4,5,6].contains(rendererVersion),
              recordHash.count == 64, recordHash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw SessionStoreError.invalid("Invalid local variant source. Existing candidates were kept.")
        }
    }
    public func matches(_ job: UIWorkerJob) -> Bool { (try? Self(job: job)) == self }
}

/// Owner-authored, immutable appearance data. No model, prompt, token, artifact
/// path or permission fields. Historical variants remain readable independently.
public struct UIAppearanceVariant: Codable, Equatable, Identifiable, Sendable {
    public let version: Int
    public let id: UUID
    public let createdAt: Date
    public let parent: UIAppearanceParent
    public let style: UIWorkerStyle
    public init(parent: UIAppearanceParent, style: UIWorkerStyle) throws {
        version = 1; id = UUID(); createdAt = Date(); self.parent = parent; self.style = style
        try validate()
    }
    public func validate() throws {
        try parent.validate(); try style.validate()
        guard version == 1, createdAt.timeIntervalSince1970.isFinite, style != parent.style,
              try JSONEncoder().encode(self).count <= 4096 else {
            throw SessionStoreError.invalid("A local variant needs a changed, supported style within 4 KB. Nothing was truncated or saved.")
        }
    }
}
