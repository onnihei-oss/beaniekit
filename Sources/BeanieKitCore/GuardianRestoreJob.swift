import Foundation

/// Restore evidence is separate from the original saved plan and copied-file observation.
public struct GuardianRestoreJob: Codable, Equatable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable { case running, restored, verified, failed, interrupted }
    public struct Source: Codable, Equatable, Sendable {
        public let version: Int
        public let copyID: UUID
        public let copyApprovalHash: String
        public let originalSource: String
        public let originalRootIdentity: [Int64]
        public let copyParent: String
        public let copyParentIdentity: [Int64]
        public let files: [GuardianCopyJob.Evidence]
        public init(copy: GuardianCopyJob) throws {
            try copy.validate()
            guard copy.revision > 0, copy.state == .verified, let value = copy.details else { throw SessionStoreError.invalid("Restore needs a saved verified local copy.") }
            version = 1; copyID = copy.id; copyApprovalHash = copy.specHash
            originalSource = value.source; originalRootIdentity = value.rootIdentity
            copyParent = value.destination; copyParentIdentity = value.destinationIdentity; files = copy.evidence
        }
        public var path: String { copyParent + "/BeanieKit-copy-" + copyID.uuidString.lowercased() }
    }
    public struct Spec: Codable, Equatable, Sendable {
        public let version: Int
        public let source: Source
        public let target: String
        public let targetIdentity: [Int64]
        public let copyRootIdentity: [Int64]
        public let copyReceiptHash: String
    }
    public let recordVersion: Int
    public let id: UUID
    public var revision: Int
    public let copyRevision: Int
    public let createdAt: Date
    public var updatedAt: Date
    public let spec: String
    public let specHash: String
    public var state: State
    public var evidence: [GuardianCopyJob.Evidence]
    public var issue: String
    public var details: Spec? { try? JSONDecoder().decode(Spec.self, from: Data(spec.utf8)) }
    public var copyID: UUID? { details?.source.copyID }
    public var folder: String { "BeanieKit-restore-" + id.uuidString.lowercased() }
    public var outputPath: String { (details?.target ?? "") + "/" + folder }
    public var shortID: String { String(id.uuidString.prefix(8)) }
    public func archiveGraceDeadline(configuredDays: Int?, now: Date = Date()) -> Date? {
        guard state == .verified, revision > 0, let configuredDays,
              (1...365).contains(configuredDays), createdAt <= updatedAt, updatedAt <= now else { return nil }
        // The store sets updatedAt when it persists verified restore evidence.
        return updatedAt.addingTimeInterval(TimeInterval(configuredDays) * 86_400)
    }

    public var canVerify: Bool { state == .restored || state == .failed || state == .interrupted }
    public init(id: UUID, copy: GuardianCopyJob, target: String, spec: String, hash: String) throws {
        let expected = try Source(copy: copy)
        self.recordVersion = 1; self.id = id; self.revision = 0; self.copyRevision = copy.revision
        self.createdAt = Date(); self.updatedAt = createdAt; self.spec = spec; self.specHash = hash
        self.state = .running; self.evidence = []; self.issue = ""
        try validate()
        guard details?.source == expected, details?.target == target else { throw SessionStoreError.invalid("Restore review does not match the selected verified copy and recovery folder.") }
        // Reserve space for maximum-sized terminal evidence/diagnostics before any write dispatch.
        var terminal = self; terminal.revision = Int.max - 1; terminal.state = .failed
        terminal.issue = String(repeating: "x", count: 1024)
        terminal.evidence = expected.files.map { .init(relativePath: $0.relativePath, bytes: $0.bytes, sha256: $0.sha256, destinationIdentity: Array(repeating: Int64.max, count: 5)) }
        guard try JSONEncoder().encode(terminal).count + 2048 <= 196608 else { throw SessionStoreError.invalid("Restore evidence would exceed the local record bound. No restore approved.") }
    }
    public func validate() throws {
        func hash(_ value: String) -> Bool { value.count == 64 && value.allSatisfy { $0.isHexDigit && !$0.isUppercase } }
        func path(_ value: String) -> Bool { value.hasPrefix("/") && value.utf8.count <= 4096 && !value.contains("\0") && !value.split(separator: "/").contains("..") }
        func identity(_ value: [Int64], _ count: Int) -> Bool { value.count == count && value.allSatisfy { $0 >= 0 } }
        guard recordVersion == 1, revision >= 0, revision < Int.max, copyRevision > 0, spec.utf8.count <= 65536,
              GuardianJob.hash(id.uuidString.lowercased() + "\n" + spec) == specHash,
              let value = details, value.version == 1, value.source.version == 1,
              path(value.target), path(value.source.originalSource), path(value.source.copyParent),
              identity(value.targetIdentity, 2), identity(value.copyRootIdentity, 2), identity(value.source.originalRootIdentity, 2), identity(value.source.copyParentIdentity, 2),
              hash(value.copyReceiptHash), hash(value.source.copyApprovalHash),
              (1...50).contains(value.source.files.count), Set(value.source.files.map(\.relativePath)).count == value.source.files.count,
              value.source.files.allSatisfy({ file in
                  !file.relativePath.isEmpty && !file.relativePath.hasPrefix("/") && !file.relativePath.contains("\0") &&
                  !file.relativePath.split(separator: "/").contains(where: { $0.hasPrefix(".") }) &&
                  file.bytes >= 0 && file.bytes <= 16 * 1024 * 1024 && identity(file.destinationIdentity, 5) && file.destinationIdentity[2] == file.bytes && hash(file.sha256)
              }), value.source.files.reduce(Int64(0), { $0 + $1.bytes }) <= 64 * 1024 * 1024,
              issue.utf8.count <= 1024, evidence.count <= value.source.files.count,
              Set(evidence.map(\.relativePath)).count == evidence.count,
              evidence.allSatisfy({ item in value.source.files.contains { $0.relativePath == item.relativePath && $0.bytes == item.bytes && $0.sha256 == item.sha256 } && identity(item.destinationIdentity, 5) && item.destinationIdentity[2] == item.bytes }),
              (state != .verified && state != .restored) || evidence.count == value.source.files.count else { throw SessionStoreError.invalid("Invalid restore record. Existing files and records were kept.") }
    }
}

public enum GuardianRestoreWorker {
    public struct OriginalRecoveryProof: Decodable, Sendable {
        public let relativePath: String
        public let sha256: String
        public let originalIdentity: [Int64]
        public let restoreID: String
        public let restoreSpecHash: String
    }
    public struct Reply: Decodable, Sendable {
        public let ok: Bool
        public let jobID: String
        public let phase: String
        public let specHash: String
        public let spec: String?
        public let folder: String?
        public let evidence: [GuardianCopyJob.Evidence]?
        public let errorCode: String?
        public let proof: OriginalRecoveryProof?
        public let archiveGraceDays: Int?
    }
    private static func request(root path: String, arguments: [String]) throws -> ProcessRequest {
        let root = try Workspace.validate(path)
        for file in ["guardian/restore_plan.py", "guardian/copy_plan.py", "guardian/archive_plan.py"] { _ = try Workspace.script(file, inside: root) }
        return ProcessRequest(executable: PythonRuntime.executable, arguments: PythonRuntime.isolated + ["scripts/process_host.py", "guardian/restore_plan.py"] + arguments,
                              directory: root, environment: ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "PYTHONDONTWRITEBYTECODE": "1", "PYTHONNOUSERSITE": "1"], timeout: 45, outputLimit: 131072, isolatedProcessGroup: true, stdoutOnly: true)
    }
    public static func prepare(root: String, id: UUID, copy: GuardianCopyJob, target: String) throws -> ProcessRequest {
        guard target.hasPrefix("/"), target.utf8.count <= 4096 else { throw WorkspaceError.invalid("Choose an existing absolute recovery folder.") }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let source = try encoder.encode(GuardianRestoreJob.Source(copy: copy))
        guard source.count <= 65536 else { throw SessionStoreError.invalid("Restore review exceeds its size limit.") }
        return try request(root: root, arguments: ["--job", id.uuidString.lowercased(), "--phase", "prepare", "--source", String(decoding: source, as: UTF8.self), "--target", target])
    }
    public static func request(root: String, job: GuardianRestoreJob, phase: String) throws -> ProcessRequest {
        try job.validate()
        guard ["restore", "verify"].contains(phase) else { throw SessionStoreError.invalid("Unsupported restore phase.") }
        return try request(root: root, arguments: ["--job", job.id.uuidString.lowercased(), "--phase", phase, "--spec", job.spec, "--approved-sha256", job.specHash])
    }
    public static func originalRecoveryRequest(root: String, job: GuardianRestoreJob,
                                               originalPath: String) throws -> ProcessRequest {
        try job.validate()
        guard job.state == .verified, job.revision > 0, let source = job.details?.source,
              source.files.contains(where: {
                  originalPath == URL(fileURLWithPath: source.originalSource)
                      .appendingPathComponent($0.relativePath).path
              }) else {
            throw SessionStoreError.invalid("Choose a file covered by a saved verified restore.")
        }
        return try request(root: root, arguments: [
            "--job", job.id.uuidString.lowercased(), "--phase", "verify-original",
            "--spec", job.spec, "--approved-sha256", job.specHash, "--original", originalPath
        ])
    }
    public static func originalRecoveryProof(_ result: ScriptResult, job: GuardianRestoreJob,
                                             originalPath: String) throws -> (proof: OriginalRecoveryProof, graceDays: Int?) {
        let response = try reply(result, id: job.id, phase: "verify-original", hash: job.specHash)
        guard let proof = response.proof, let source = job.details?.source,
              proof.restoreID == job.id.uuidString.lowercased(), proof.restoreSpecHash == job.specHash,
              proof.originalIdentity.count == 5, proof.originalIdentity.allSatisfy({ $0 >= 0 }),
              source.files.contains(where: {
                  $0.relativePath == proof.relativePath && $0.sha256 == proof.sha256
                    && $0.bytes == proof.originalIdentity[2]
                    && URL(fileURLWithPath: source.originalSource)
                       .appendingPathComponent($0.relativePath).path == originalPath
              }) else {
            throw SessionStoreError.invalid("Recovery verification did not match this file and saved restore.")
        }
        return (proof, response.archiveGraceDays)
    }
    public static func reply(_ result: ScriptResult, id: UUID, phase: String, hash: String? = nil) throws -> Reply {
        guard !result.truncated, result.status == .succeeded || result.status == .failed,
              let value = try? JSONDecoder().decode(Reply.self, from: Data(result.output.utf8)), value.jobID == id.uuidString.lowercased(), value.phase == phase,
              hash == nil || value.specHash == hash else { throw CancellationError() }
        guard result.status == .succeeded, value.ok else {
            if let reason = GuardianCopyWorker.storageFailureReason(value.errorCode) { throw SessionStoreError.invalid("\(reason) Original, copied and partial restored files remain. No retry or removal.") }
            let known = ["staleApproval", "invalidPlan", "copyLimit", "collision", "unsafeDirectory", "unsafeFile", "changedSource", "changedCopy", "changedTarget", "overlap", "capacity", "incompleteEvidence", "checksumMismatch", "ioFailure", "changedPlan", "changedOriginal", "unsafeOriginal", "unsupportedMetadata"]
            throw SessionStoreError.invalid("Restore check failed (\(known.contains(value.errorCode ?? "") ? value.errorCode! : "unknownFailure")). Original, copied and partial restored files remain. No retry or removal.")
        }
        return value
    }
}
