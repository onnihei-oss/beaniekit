import Foundation
import CryptoKit
import Darwin

public struct LiveLimits: Codable, Equatable, Sendable {
    public var maxCalls = 4
    public var tokenStop = 100_000
    public var perCallSeconds = 45
    public var totalSeconds = 180
    public init() {}
    public func validate(maximumCalls: Int = 4) throws {
        guard (2...maximumCalls).contains(maxCalls), (1000...200_000).contains(tokenStop),
              (15...60).contains(perCallSeconds), (30...240).contains(totalSeconds) else {
            throw SessionStoreError.invalid("Live limits are outside the permitted range.")
        }
    }
}

/// An ephemeral review ticket, never part of a persisted session.
public struct LivePlan: Equatable, Sendable, Identifiable {
    public let id = UUID()
    public let sessionID: UUID
    public let question: String
    public let objective: String
    public let mode: String
    public let claude: String
    public let codex: String
    public let limits: LiveLimits
    public let team: TeamConfiguration?
    public init(session: RoundtableSession, claude: String, codex: String, limits: LiveLimits, team: TeamConfiguration? = nil) throws {
        try limits.validate(maximumCalls: team == nil ? 4 : 10)
        if let team { try team.validateInitialContext(question:session.prompt,objective:session.objective); guard limits.maxCalls == team.callCount else { throw SessionStoreError.invalid("The reviewed call limit must match the complete team plan.") } }
        guard !session.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              session.prompt.utf8.count <= 8192 else { throw SessionStoreError.invalid("Live questions must contain 1–8192 UTF-8 bytes.") }
        let required = team.map { Set($0.members.map { $0.model.provider }) } ?? [.claude, .codex]
        for path in [(TeamProvider.claude, claude), (.codex, codex)].filter({ required.contains($0.0) }).map(\.1) {
            guard path.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: path) else {
                throw SessionStoreError.invalid("Select the existing Claude and Codex CLI executables.")
            }
        }
        sessionID = session.id; question = session.prompt; objective = session.objective; mode = session.mode
        self.claude = claude; self.codex = codex; self.limits = limits; self.team = team
    }
    public func matches(_ session: RoundtableSession) -> Bool {
        session.id == sessionID && session.prompt == question && session.objective == objective && session.mode == mode && (team == nil || session.teamConfiguration == team)
    }
}

public struct LiveTurn: Codable, Equatable, Sendable {
    public var provider: String
    public var role: String
    public var state: String
    public var response: String
    public var tokens: Int?
    public var model: String?
    public var warnings: [String]
    public var error: String?
    public var requestedModel: String?
}

public struct LiveRunResult: Codable, Equatable, Identifiable, Sendable {
    public var runID: UUID
    public var sessionID: UUID
    public var question: String
    public var objective: String
    public var maxCalls: Int
    public var tokenStop: Int
    public var perCallSeconds: Int
    public var totalSeconds: Int
    public var state: String
    public var turns: [LiveTurn]
    public var callsStarted: Int
    public var reportedTokens: Int
    public var usageUnknown: Bool
    public var error: String?
    public var elapsedSeconds: Double
    public var team: TeamConfiguration?
    public var id: UUID { runID }
    public init(plan: LivePlan) {
        runID = plan.id; sessionID = plan.sessionID; question = plan.question; objective = plan.objective
        maxCalls = plan.limits.maxCalls; tokenStop = plan.limits.tokenStop
        perCallSeconds = plan.limits.perCallSeconds; totalSeconds = plan.limits.totalSeconds
        team = plan.team
        state = "running"; turns = []; callsStarted = 0; reportedTokens = 0
        usageUnknown = false; elapsedSeconds = 0
    }
    public func validate() throws {
        if let team {
            try team.validate()
            guard maxCalls == team.callCount else { throw SessionStoreError.invalid("Saved team call count mismatch.") }
            for (index, turn) in turns.enumerated() {
                guard index < team.callCount, turn.provider == team.member(at: index).model.provider.rawValue,
                      turn.requestedModel == team.member(at: index).model.model, turn.role == team.role(at: index) else {
                    throw SessionStoreError.invalid("Saved team provenance does not match its reviewed roster.")
                }
            }
        }
        guard (2...(team == nil ? 4 : 10)).contains(maxCalls), (0...maxCalls).contains(callsStarted), turns.count == callsStarted,
              question.utf8.count <= 8192, reportedTokens >= 0, reportedTokens <= 8_000_000_000,
              elapsedSeconds.isFinite, elapsedSeconds >= 0,
              ["running", "complete", "failed", "cancelled", "usageLimit", "usageUnknown"].contains(state),
              turns.allSatisfy({ (team == nil ? ["claude", "codex"] : ["claude", "codex", "ollama"]).contains($0.provider) && $0.response.utf8.count <= 40_000
                  && ($0.tokens == nil || (0...4_000_000_000).contains($0.tokens!)) }) else {
            throw SessionStoreError.invalid("Invalid live run record. Existing data was kept.")
        }
        if state == "complete" {
            guard callsStarted == (team?.callCount ?? 4), turns.allSatisfy({ $0.state == "succeeded" && !$0.response.isEmpty && $0.tokens != nil }) else {
                throw SessionStoreError.invalid("Incomplete live run cannot be marked complete.")
            }
        }
    }
}

public protocol LiveExecuting: Sendable {
    func execute(plan: LivePlan) async -> LiveRunResult
    func progress(plan: LivePlan) async -> LiveRunResult?
}

public enum LiveExecutables {
    /// UserDefaults key for the Claude CLI that last proved a signed-in subscription.
    public static let claudePathKey = "roundtable.claudePath"

    /// Every executable Claude CLI this Mac has, in search order, one entry per real file (symlinks resolved). The path
    /// that last passed the sign-in check comes first while it is still executable.
    public static func claudeCandidates(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                        defaults: UserDefaults = .standard,
                                        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> [String] {
        var known = [home.appendingPathComponent(".local/bin/claude").path, "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        let extensions = home.appendingPathComponent(".vscode/extensions")
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: extensions.path)) ?? [])
            .filter { $0.hasPrefix("anthropic.claude-code-") && $0.hasSuffix("darwin-arm64") }
            .sorted { $0.localizedStandardCompare($1) == .orderedDescending }
        known += names.map { extensions.appendingPathComponent($0 + "/resources/native-binary/claude").path }
        // The remembered path goes first only when it is still one of the places Claude Code installs to.
        var ordered: [String] = []
        if let preferred = defaults.string(forKey: claudePathKey), known.contains(preferred) { ordered.append(preferred) }
        ordered += known
        var seen = Set<String>(), result: [String] = []
        for path in ordered where isExecutable(path) {
            if seen.insert(URL(fileURLWithPath: path).resolvingSymlinksInPath().path).inserted { result.append(path) }
        }
        return result
    }

    public static func rememberClaude(_ path: String, defaults: UserDefaults = .standard) {
        defaults.set(path, forKey: claudePathKey)
    }

    public static func discover() -> (claude: String, codex: String) {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let codex = ["/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
                     home.appendingPathComponent(".local/bin/codex").path, "/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
        return (claudeCandidates().first ?? "", codex.first(where: fm.isExecutableFile(atPath:)) ?? "")
    }
}

public actor SubscriptionLiveService: LiveExecuting {
    private let root: URL
    private let now: @Sendable () -> Double
    private let runner: @Sendable (ProcessRequest) async -> ScriptResult
    public init(root: URL, now: @escaping @Sendable () -> Double = ExecutionClock.seconds,
                runner: @escaping @Sendable (ProcessRequest) async -> ScriptResult = ScriptRunner.run) {
        self.root = root; self.now = now; self.runner = runner
    }
    private func directory(plan: LivePlan, create: Bool) throws -> URL {
        var folder = try Workspace.validate(root.path)
        let fm = FileManager.default
        for name in ["local-data", "roundtable", "live-runs", plan.id.uuidString] {
            folder.appendPathComponent(name)
            if fm.fileExists(atPath: folder.path) || (try? fm.destinationOfSymbolicLink(atPath: folder.path)) != nil {
                guard (try fm.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType) == .typeDirectory else {
                    throw SessionStoreError.invalid("Live runtime directories must stay inside the workspace.")
                }
            } else if create {
                try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            } else { throw SessionStoreError.invalid("No live run checkpoint yet.") }
        }
        return folder
    }
    private func read(plan: LivePlan) throws -> LiveRunResult {
        let file = try directory(plan: plan, create: false).appendingPathComponent("result.json")
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular,
              (attrs[.referenceCount] as? NSNumber)?.intValue == 1,
              ((attrs[.size] as? NSNumber)?.intValue ?? Int.max) <= 1_000_000 else {
            throw SessionStoreError.invalid("Invalid live checkpoint file.")
        }
        let result = try JSONDecoder().decode(LiveRunResult.self, from: Data(contentsOf: file))
        try result.validate()
        guard result.runID == plan.id, result.sessionID == plan.sessionID, result.question == plan.question,
              result.maxCalls == plan.limits.maxCalls, result.tokenStop == plan.limits.tokenStop else {
            throw SessionStoreError.invalid("Live checkpoint does not match the approved run.")
        }
        return result
    }
    public func progress(plan: LivePlan) async -> LiveRunResult? { try? read(plan: plan) }
    public func execute(plan: LivePlan) async -> LiveRunResult {
        var result = LiveRunResult(plan: plan)
        do {
            let deadline = try ExecutionDeadline(seconds: Double(plan.limits.totalSeconds), now: now)
            let folder = try directory(plan: plan, create: true)
            let file = folder.appendingPathComponent("request.json")
            // Each plan has a fresh UUID. Never overwrite an existing reviewed request.
            guard !FileManager.default.fileExists(atPath: file.path) else { throw SessionStoreError.invalid("Live request already exists; request fresh approval.") }
            var value: [String: Any] = ["version":1, "runID":plan.id.uuidString, "sessionID":plan.sessionID.uuidString,
                "question":plan.question, "objective":plan.objective, "claude":plan.claude, "codex":plan.codex,
                "maxCalls":plan.limits.maxCalls, "tokenStop":plan.limits.tokenStop,
                "perCallSeconds":plan.limits.perCallSeconds, "totalSeconds":plan.limits.totalSeconds]
            value.merge(try deadline.requestFields) { _, new in new }
            let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let descriptor = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
            guard descriptor >= 0 else { throw SessionStoreError.invalid("Could not create a fresh reviewed request.") }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            try handle.write(contentsOf: data); try handle.close()
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            let script = try Workspace.script("roundtable/live_service.py", inside: root)
            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
            environment["PYTHONDONTWRITEBYTECODE"] = "1"; environment["PYTHONNOUSERSITE"] = "1"
            environment.removeValue(forKey: "PYTHONPATH"); environment.removeValue(forKey: "PYTHONSTARTUP")
            let request = ProcessRequest(executable: PythonRuntime.executable,
                arguments: PythonRuntime.standard + [script.path, "--request", file.path, "--approved-sha256", digest],
                directory: folder, environment: environment, timeout: try deadline.remaining(),
                outputLimit: 16_384, isolatedProcessGroup: true)
            let output = await runner(request)
            result = (try? read(plan: plan)) ?? result
            if output.status == .cancelled || Task.isCancelled {
                result.state = "cancelled"; result.error = "Cancelled. An in-flight request may have consumed subscription usage."
            } else if output.status != .succeeded || result.state == "running" {
                result.state = "failed"; result.error = "Live bridge stopped (\(output.status.rawValue)). No retry or API fallback."
            }
            if result.state == "complete", (try? deadline.remaining()) == nil {
                result.state = "failed"; result.error = "Session deadline reached; validated replies and usage retained, no retry."
            }
            for index in result.turns.indices where result.turns[index].state == "running" {
                result.turns[index].state = result.state; result.turns[index].error = "Interrupted; usage unknown."
                result.usageUnknown = true
            }
        } catch { result.state = "failed"; result.error = error.localizedDescription }
        return result
    }
}
