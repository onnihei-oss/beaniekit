import Foundation
import CryptoKit
import Darwin

/// Fixture jobs share the existing local SQLite store. They cannot name personal sources or removal actions.
public struct GuardianJob: Codable, Equatable, Identifiable, Sendable {
    public enum Execution: String, Codable, Sendable { case awaitingApproval, running, completed, failed, interrupted }
    public enum Validation: String, Codable, Sendable { case unchecked, archiveVerified, restoreVerified, failed, unknown }
    public enum Review: String, Codable, Sendable { case pending, accepted }
    public enum Phase: String, Codable, Sendable { case prepare, copy, verify, restore, reconcile }
    public enum Scenario: String, Codable, CaseIterable, Sendable { case healthy, damaged }
    public struct Evidence: Codable, Equatable, Sendable {
        public let name: String
        public let bytes: Int
        public let sha256: String
    }
    public struct Event: Codable, Equatable, Identifiable, Sendable {
        public let sequence: Int
        public let key: String
        public let message: String
        public let at: Date
        public var id: String { key }
    }
    public let recordVersion: Int
    public let id: UUID
    public var revision = 0
    public var updatedAt = Date()
    public let scenario: Scenario
    public let plan: String
    public let planHash: String
    public var execution: Execution = .awaitingApproval
    public var validation: Validation = .unchecked
    public var review: Review = .pending
    public var phase: Phase = .prepare
    public var evidence: [Evidence] = []
    public var events: [Event] = []
    public var issue = ""
    public var shortID: String { String(id.uuidString.prefix(8)) }
    public var statusText: String { "\(execution.rawValue) · \(validation.rawValue) · owner review \(review.rawValue)" }
    public var plannedFiles: [Evidence] {
        struct Manifest: Decodable { let files: [Evidence] }
        return (try? JSONDecoder().decode(Manifest.self, from: Data(plan.utf8)).files) ?? []
    }
    public var canReconcile: Bool { execution == .interrupted }
    public var canAccept: Bool { execution == .completed && validation == .restoreVerified && review == .pending }
    public static func hash(_ value: String) -> String { SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined() }
    public init(id: UUID, scenario: Scenario, plan: String, planHash: String) throws {
        self.recordVersion = 1; self.id = id; self.scenario = scenario; self.plan = plan; self.planHash = planHash
        append("prepared", "Sample plan prepared. No archive copy approved.")
        try validate()
    }
    public mutating func append(_ key: String, _ message: String) {
        guard !events.contains(where: { $0.key == key }) else { return }
        events.append(Event(sequence: events.count + 1, key: key, message: message, at: Date()))
    }
    public func validate() throws {
        guard recordVersion == 1, revision >= 0, revision < Int.max, plan.utf8.count <= 16_384, Self.hash(plan) == planHash,
              issue.utf8.count <= 512, evidence.count <= 3, events.count <= 32,
              Set(events.map(\.key)).count == events.count,
              events.enumerated().allSatisfy({ $0.element.sequence == $0.offset + 1 && $0.element.message.utf8.count <= 512 && $0.element.key.count <= 80 }),
              evidence.allSatisfy({ ["capture-a.fixture", "capture-b.fixture", "notes.fixture"].contains($0.name) && $0.bytes >= 0 && $0.bytes < 16_384 && $0.sha256.count == 64 }),
              Set(evidence.map(\.name)).count == evidence.count,
              !(execution == .completed && validation != .restoreVerified),
              !(validation == .restoreVerified && (plannedFiles.count != 3 || evidence != plannedFiles)),
              !(review == .accepted && (execution != .completed || validation != .restoreVerified)) else {
            throw SessionStoreError.invalid("Invalid sample job state. Existing records were kept.")
        }
        guard plannedFiles.count == 3, Set(plannedFiles.map(\.name)) == Set(["capture-a.fixture", "capture-b.fixture", "notes.fixture"]) else {
            throw SessionStoreError.invalid("Incomplete sample manifest.")
        }
        guard let object = try JSONSerialization.jsonObject(with: Data(plan.utf8)) as? [String: Any],
              object["jobID"] as? String == id.uuidString.lowercased(), object["scenario"] as? String == scenario.rawValue,
              object["version"] as? Int == 1 else { throw SessionStoreError.invalid("Sample plan metadata does not match this job.") }
    }
}

public enum GuardianAction: String, CaseIterable, Sendable {
    case reviewSample, inspectEvidence, diagnostics
    public var title: String {
        switch self { case .reviewSample: return "Review sample plan"; case .inspectEvidence: return "Inspect sample evidence"; case .diagnostics: return "Open Guardian diagnostics" }
    }
    public var help: String {
        switch self {
        case .reviewSample: return "Prepare generated sample files, inspect the frozen plan, then approve one local copy → verify → restore check. No personal files or server access."
        case .inspectEvidence: return "Copied is not verified. SHA-256 checks and a separate recovery folder are required. Originals remain; reclaimed bytes are always zero."
        case .diagnostics: return "Guardian diagnostics reads the same saved job and safe error summary. Interrupted jobs require read-only reconciliation; there is no automatic retry or repair."
        }
    }
    public static let registryVersion = 2
    public static func search(_ query: String) -> [Self] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return allCases.filter { query.isEmpty || ($0.title + " " + $0.help).localizedCaseInsensitiveContains(query) }
    }
}

public struct GuardianWorkerReply: Decodable, Sendable {
    public let ok: Bool
    public let jobID: String
    public let phase: String
    public let plan: String?
    public let planHash: String?
    public let evidence: [GuardianJob.Evidence]?
    public let errorCode: String?
    public let message: String?
}

public enum GuardianWorker {
    public static func request(root path: String, id: UUID, phase: GuardianJob.Phase,
                               scenario: GuardianJob.Scenario, hash: String?) throws -> ProcessRequest {
        let root = try Workspace.validate(path)
        _ = try Workspace.script("guardian/fixture_archive.py", inside: root)
        // POSIX canonical path avoids Foundation's /private/var abbreviation.
        guard let canonical = realpath(root.path, nil) else { throw WorkspaceError.invalid("Sample workspace unavailable.") }
        let canonicalPath = String(cString: canonical); free(canonical)
        var args = PythonRuntime.isolated + ["scripts/process_host.py", "guardian/fixture_archive.py", "--root", canonicalPath,
                    "--job", id.uuidString.lowercased(), "--phase", phase.rawValue, "--scenario", scenario.rawValue]
        if let hash { args += ["--approved-sha256", hash] }
        return ProcessRequest(executable: PythonRuntime.executable, arguments: args,
                              directory: URL(fileURLWithPath: canonicalPath),
                              environment: ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "PYTHONDONTWRITEBYTECODE": "1", "PYTHONNOUSERSITE": "1"],
                              timeout: 15, outputLimit: 32_768, isolatedProcessGroup: true, stdoutOnly: true)
    }
    public static func decode(_ result: ScriptResult, id: UUID, phase: GuardianJob.Phase) throws -> GuardianWorkerReply {
        guard !result.truncated, let reply = try? JSONDecoder().decode(GuardianWorkerReply.self, from: Data(result.output.utf8)),
              reply.jobID == id.uuidString.lowercased(), reply.phase == phase.rawValue else {
            throw SessionStoreError.invalid("Sample outcome is unknown. Partial evidence was kept; no automatic retry.")
        }
        guard result.status == .succeeded, reply.ok else {
            // Allow only app-authored, bounded worker diagnostics. Never show arbitrary subprocess output.
            let known = ["changedSource", "checksumMismatch", "staleApproval", "incompleteEvidence", "changedDestination", "unsafeFile", "unsafeDirectory", "capacity", "sampleLimit", "invalidPlan", "ioFailure"]
            throw SessionStoreError.invalid("Sample check failed (\(known.contains(reply.errorCode ?? "") ? reply.errorCode! : "unknownOutcome")). Originals and partial evidence remain.")
        }
        return reply
    }
}
