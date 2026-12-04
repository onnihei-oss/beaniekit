import Foundation

/// A single bounded attempt, separate from the immutable scanner preview and sample restore lab.
public struct GuardianCopyJob: Codable, Equatable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable { case running, copied, verified, failed, interrupted }
    public struct File: Codable, Equatable, Sendable {
        public let relativePath: String
        public let bytes: Int64
        public let identity: [Int64]
    }
    public struct Spec: Codable, Equatable, Sendable {
        public let version: Int
        public let planID: UUID
        public let snapshotHash: String
        public let kind: GuardianPlanSnapshot.Kind
        public let source: String
        public let destination: String
        public let rootIdentity: [Int64]
        public let destinationIdentity: [Int64]
        public let metadataDigest: String
        public let files: [File]
    }
    public struct Evidence: Codable, Equatable, Sendable {
        public let relativePath: String
        public let bytes: Int64
        public let sha256: String
        public let destinationIdentity: [Int64]
    }
    public let recordVersion: Int
    public let id: UUID
    public var revision: Int
    public let planRevision: Int
    public let createdAt: Date
    public var updatedAt: Date
    public let spec: String
    public let specHash: String
    public var state: State
    public var evidence: [Evidence]
    public var issue: String
    public var details: Spec? { try? JSONDecoder().decode(Spec.self, from: Data(spec.utf8)) }
    public var planID: UUID? { details?.planID }
    public var folder: String { "BeanieKit-copy-" + id.uuidString.lowercased() }
    public var outputPath: String { (details?.destination ?? "") + "/" + folder }
    public var canVerify: Bool { state == .interrupted || state == .failed || state == .copied }
    public var shortID: String { String(id.uuidString.prefix(8)) }
    public init(plan: GuardianArchivePlan) throws {
        try plan.validate()
        let snapshot = plan.snapshot
        let files = snapshot.entries.filter { $0.decision == "candidate" }
        guard plan.revision > 0, snapshot.complete, !snapshot.destination.path.isEmpty,
              snapshot.destination.state == "observed", snapshot.destination.identity.count == 2,
              (1...50).contains(files.count), snapshot.candidateBytes <= 64 * 1024 * 1024,
              files.allSatisfy({ $0.bytes <= 16 * 1024 * 1024 && $0.destinationState == "clear" }),
              (snapshot.destination.freeBytes ?? 0) >= 2 * snapshot.candidateBytes + 65536 else {
            throw SessionStoreError.invalid("Copy needs a saved complete plan, a clear destination, 1–50 files, at most 16 MiB per file and 64 MiB total, plus twice the batch size and 64 KiB of free space. Rescan to resolve conflicts. Removal stays disabled.")
        }
        let value = Spec(version: 1, planID: plan.id, snapshotHash: plan.snapshotHash, kind: snapshot.kind,
                         source: snapshot.source, destination: snapshot.destination.path, rootIdentity: snapshot.rootIdentity,
                         destinationIdentity: snapshot.destination.identity, metadataDigest: snapshot.metadataDigest,
                         files: files.map { File(relativePath: $0.relativePath, bytes: $0.bytes, identity: $0.identity) })
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        self.spec = String(decoding: try encoder.encode(value), as: UTF8.self)
        self.id = UUID(); self.specHash = GuardianJob.hash(id.uuidString.lowercased() + "\n" + spec)
        self.recordVersion = 1; self.revision = 0
        self.planRevision = plan.revision; self.createdAt = Date(); self.updatedAt = createdAt
        self.state = .running; self.evidence = []; self.issue = ""
        try validate()
    }
    public func validate() throws {
        guard recordVersion == 1, revision >= 0, revision < Int.max, planRevision > 0,
              spec.utf8.count <= 32768, GuardianJob.hash(id.uuidString.lowercased() + "\n" + spec) == specHash,
              let value = try? JSONDecoder().decode(Spec.self, from: Data(spec.utf8)),
              value.version == 1, value.source.hasPrefix("/"), value.destination.hasPrefix("/"),
              value.source.utf8.count <= 4096, value.destination.utf8.count <= 4096,
              value.rootIdentity.count == 2, value.destinationIdentity.count == 2,
              value.snapshotHash.count == 64, value.metadataDigest.count == 64,
              (1...50).contains(value.files.count), Set(value.files.map(\.relativePath)).count == value.files.count,
              value.files.allSatisfy({ !$0.relativePath.isEmpty && !$0.relativePath.hasPrefix("/") && !$0.relativePath.split(separator: "/").contains("..") && $0.identity.count == 5 && $0.bytes >= 0 && $0.bytes <= 16 * 1024 * 1024 && $0.identity[2] == $0.bytes }),
              value.files.reduce(Int64(0), { $0 + $1.bytes }) <= 64 * 1024 * 1024,
              issue.utf8.count <= 1024, evidence.count <= value.files.count,
              Set(evidence.map(\.relativePath)).count == evidence.count,
              evidence.allSatisfy({ item in value.files.contains { $0.relativePath == item.relativePath && $0.bytes == item.bytes } && item.sha256.count == 64 && item.sha256.allSatisfy({ $0.isHexDigit }) && item.destinationIdentity.count == 5 }),
              (state != .verified && state != .copied) || evidence.count == value.files.count else {
            throw SessionStoreError.invalid("Invalid copy record. Existing files and records were kept.")
        }
    }
}

public enum GuardianCopyWorker {
    static func storageFailureReason(_ code: String?) -> String? {
        switch code {
        case "diskFull": return "The destination ran out of space or reached its storage quota."
        case "accessDenied": return "Folder access was denied."
        case "resourceLimit": return "The system could not open more files."
        default: return nil
        }
    }
    public struct Reply: Decodable, Sendable {
        public let ok: Bool
        public let jobID: String
        public let phase: String
        public let specHash: String
        public let folder: String?
        public let evidence: [GuardianCopyJob.Evidence]?
        public let errorCode: String?
    }
    public static func request(root path: String, job: GuardianCopyJob, phase: String) throws -> ProcessRequest {
        try job.validate()
        guard ["copy", "verify"].contains(phase) else { throw SessionStoreError.invalid("Unsupported copy phase.") }
        let root = try Workspace.validate(path)
        _ = try Workspace.script("guardian/copy_plan.py", inside: root)
        _ = try Workspace.script("guardian/archive_plan.py", inside: root)
        return ProcessRequest(executable: PythonRuntime.executable,
                              arguments: PythonRuntime.isolated + ["scripts/process_host.py", "guardian/copy_plan.py", "--job", job.id.uuidString.lowercased(), "--phase", phase, "--spec", job.spec, "--approved-sha256", job.specHash],
                              directory: root, environment: ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "PYTHONDONTWRITEBYTECODE": "1", "PYTHONNOUSERSITE": "1"],
                              timeout: 45, outputLimit: 65536, isolatedProcessGroup: true, stdoutOnly: true)
    }
    public static func reply(_ result: ScriptResult, job: GuardianCopyJob, phase: String) throws -> Reply {
        guard !result.truncated, result.status == .succeeded || result.status == .failed,
              let value = try? JSONDecoder().decode(Reply.self, from: Data(result.output.utf8)),
              value.jobID == job.id.uuidString.lowercased(), value.phase == phase, value.specHash == job.specHash else { throw CancellationError() }
        if !value.ok || result.status != .succeeded {
            if let reason = storageFailureReason(value.errorCode) { throw SessionStoreError.invalid("\(reason) Originals and any partial copy remain. No retry or removal.") }
            let known = ["staleApproval", "invalidPlan", "copyLimit", "changedPlan", "collision", "unsafeDirectory", "unsafeFile", "changedSource", "capacity", "incompleteEvidence", "checksumMismatch", "ioFailure"]
            throw SessionStoreError.invalid("Copy check failed (\(known.contains(value.errorCode ?? "") ? value.errorCode! : "unknownFailure")). Originals and any partial copy remain. No retry or removal.")
        }
        guard value.folder == job.folder, let evidence = value.evidence else { throw CancellationError() }
        var checked = job; checked.state = .copied; checked.evidence = evidence; try checked.validate()
        return value
    }
}
