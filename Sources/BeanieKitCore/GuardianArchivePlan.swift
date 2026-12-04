import Foundation
import Darwin

public struct GuardianPlanSnapshot: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case captures, downloads }
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public let relativePath: String
        public let decision: String
        public let reason: String
        public let bytes: Int64
        public let identity: [Int64]
        public let ageDays: Double?
        public let destinationState: String?
        public var id: String { relativePath }
    }
    public struct Destination: Codable, Equatable, Sendable {
        public let path: String
        public let state: String
        public let identity: [Int64]
        public let freeBytes: Int64?
    }
    public let version: Int
    public let readOnly: Bool
    public let mutationsEnabled: Bool
    public let removalEligibleBytes: Int64
    public let generatedAt: String
    public let kind: Kind
    public let source: String
    public let rootIdentity: [Int64]
    public let minimumAgeDays: Int
    public let clockNote: String
    public let destination: Destination
    public let entries: [Entry]
    public let candidateCount: Int
    public let candidateBytes: Int64
    public let complete: Bool
    public let issues: [String]
    public let blockers: [String]
    public let metadataDigest: String
    public var hash: String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).map { GuardianJob.hash(String(decoding: $0, as: UTF8.self)) } ?? ""
    }
    public func validate() throws {
        guard version == 1, readOnly, !mutationsEnabled, removalEligibleBytes == 0,
              source.hasPrefix("/"), source.utf8.count <= 4096, rootIdentity.count == 2,
              minimumAgeDays == (kind == .captures ? 14 : 7), clockNote.utf8.count <= 512,
              generatedAt.utf8.count <= 100, entries.count <= 200, Set(entries.map(\.relativePath)).count == entries.count,
              candidateCount >= 0, candidateCount <= entries.count, candidateBytes >= 0,
              metadataDigest.count == 64, metadataDigest.allSatisfy({ $0.isHexDigit }),
              issues.count <= 201, blockers.count <= 16, (issues + blockers).allSatisfy({ $0.utf8.count <= 8192 }),
              complete == issues.isEmpty, destination.path.utf8.count <= 4096,
              destination.path.isEmpty || destination.path.hasPrefix("/"),
              ["notConfigured", "observed"].contains(destination.state),
              destination.identity.count == (destination.path.isEmpty ? 0 : 2),
              destination.freeBytes.map({ $0 >= 0 }) ?? true else { throw SessionStoreError.invalid("Unsupported or incomplete archive-plan metadata.") }
        var total: Int64 = 0; var count = 0
        for entry in entries {
            guard !entry.relativePath.isEmpty, !entry.relativePath.hasPrefix("/"),
                  !entry.relativePath.split(separator: "/").contains(".."), entry.relativePath.utf8.count <= 4096,
                  ["candidate", "keep"].contains(entry.decision), entry.reason.utf8.count <= 512, entry.bytes >= 0,
                  entry.identity.isEmpty || entry.identity.count == 5,
                  entry.ageDays.map({ $0.isFinite && $0 >= 0 }) ?? true,
                  [nil, "notChecked", "clear", "collision", "blockedPath"].contains(entry.destinationState) else {
                throw SessionStoreError.invalid("Invalid archive-plan file observation.")
            }
            if entry.decision == "candidate" {
                guard entry.identity.count == 5 else { throw SessionStoreError.invalid("Candidate identity missing.") }
                let sum = total.addingReportingOverflow(entry.bytes)
                guard !sum.overflow else { throw SessionStoreError.invalid("Plan byte total is too large.") }
                total = sum.partialValue; count += 1
            }
        }
        guard total == candidateBytes, count == candidateCount else { throw SessionStoreError.invalid("Plan totals do not match file observations.") }
    }
}

/// A saved observation, deliberately separate from executable sample jobs and approvals.
public struct GuardianArchivePlan: Codable, Equatable, Identifiable, Sendable {
    public struct Check: Codable, Equatable, Sendable {
        public let at: Date
        public let state: String
        public let message: String
        public init(state: String, message: String) { self.at = Date(); self.state = state; self.message = message }
    }
    public let recordVersion: Int
    public let id: UUID
    public var revision: Int
    public let createdAt: Date
    public var updatedAt: Date
    public let snapshot: GuardianPlanSnapshot
    public let snapshotHash: String
    public var lastCheck: Check?
    public init(snapshot: GuardianPlanSnapshot) throws {
        self.recordVersion = 1; self.id = UUID(); self.revision = 0; self.createdAt = Date(); self.updatedAt = Date()
        self.snapshot = snapshot; self.snapshotHash = snapshot.hash
        try validate()
    }
    public var shortID: String { String(id.uuidString.prefix(8)) }
    public func validate() throws {
        try snapshot.validate()
        guard recordVersion == 1, revision >= 0, revision < Int.max, snapshotHash == snapshot.hash,
              lastCheck.map({ ["matches", "changed", "unavailable"].contains($0.state) && $0.message.utf8.count <= 1024 }) ?? true else {
            throw SessionStoreError.invalid("Invalid saved archive-plan record. Existing records were kept.")
        }
    }
}

public enum GuardianPlanScanner {
    public static func request(root path: String, source: String, kind: GuardianPlanSnapshot.Kind, destination: String) throws -> ProcessRequest {
        let root = try Workspace.validate(path)
        _ = try Workspace.script("guardian/archive_plan.py", inside: root)
        guard source.hasPrefix("/"), source.utf8.count <= 4096,
              destination.isEmpty || (destination.hasPrefix("/") && destination.utf8.count <= 4096) else { throw WorkspaceError.invalid("Choose explicit absolute folders first.") }
        return ProcessRequest(executable: PythonRuntime.executable,
                              arguments: PythonRuntime.isolated + ["scripts/process_host.py", "guardian/beaniekit_guardian.py", "plan-folder", "--path", source, "--kind", kind.rawValue, "--destination", destination],
                              directory: root,
                              environment: ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "PYTHONDONTWRITEBYTECODE": "1", "PYTHONNOUSERSITE": "1"],
                              timeout: 20, outputLimit: 1_048_576, isolatedProcessGroup: true, stdoutOnly: true)
    }
    public static func decode(_ result: ScriptResult, source: String, kind: GuardianPlanSnapshot.Kind, destination: String) throws -> GuardianPlanSnapshot {
        guard result.status == .succeeded, !result.truncated else {
            throw SessionStoreError.invalid("Folder preview worker did not complete (\(result.status.rawValue), exit \(result.exitCode.map(String.init) ?? "unknown"), truncated \(result.truncated)). Existing plans were kept.")
        }
        let value: GuardianPlanSnapshot
        do {
            value = try JSONDecoder().decode(GuardianPlanSnapshot.self, from: Data(result.output.utf8))
        } catch {
            throw SessionStoreError.invalid("Folder preview returned an invalid response (\(type(of: error))). Existing plans were kept.")
        }
        guard value.source == source, value.kind == kind, value.destination.path == destination else {
            throw SessionStoreError.invalid("Folder preview did not match the requested source, kind or destination. Existing plans were kept.")
        }
        try value.validate(); return value
    }
}
