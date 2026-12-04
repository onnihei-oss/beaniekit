import Foundation
import CryptoKit
import Darwin

public struct TeamTurnReply: Sendable {
    public let text: String
    public let reportedModel: String?
    public let tokens: Int?
    public let limited: Bool
    public let deadlineExceeded: Bool
    public let warnings: [String]
    public init(text: String, reportedModel: String?, tokens: Int?, limited: Bool = false, deadlineExceeded: Bool = false, warnings: [String] = []) {
        self.text = text; self.reportedModel = reportedModel; self.tokens = tokens; self.limited = limited; self.deadlineExceeded = deadlineExceeded; self.warnings = warnings
    }
}
public protocol TeamTurnExecuting: Sendable {
    func turn(plan: LivePlan, index: Int, model: TeamModel, prompt: String) async throws -> TeamTurnReply
    func turn(plan: LivePlan, index: Int, model: TeamModel, prompt: String, deadline: ExecutionDeadline) async throws -> TeamTurnReply
}
public extension TeamTurnExecuting {
    func turn(plan: LivePlan, index: Int, model: TeamModel, prompt: String, deadline: ExecutionDeadline) async throws -> TeamTurnReply {
        _ = try deadline.remaining()
        let reply = try await turn(plan: plan, index: index, model: model, prompt: prompt)
        try Task.checkCancellation()
        return TeamTurnReply(text: reply.text, reportedModel: reply.reportedModel, tokens: reply.tokens,
            limited: reply.limited, deadlineExceeded: reply.deadlineExceeded || (try? deadline.remaining()) == nil, warnings: reply.warnings)
    }
}
struct SubscriptionTurnFailure: Decodable {
    struct Diagnostic: Decodable {
        struct ProviderResult: Decodable {
            let kind: String
            let subtype: String
            let isError: Bool
            let apiErrorStatus: Int?
            let numTurns: Int?
            let stopReason: String?
            let terminalReason: String?
            let errorCount: Int?
            let permissionDenied: Bool?
            var summary: String? {
                let names = ["success":isError ? "error result" : "success envelope", "error_during_execution":"execution interrupted", "error_max_turns":"turn limit reached", "error_max_budget_usd":"provider budget limit reached", "error_max_structured_output_retries":"structured output limit reached"]
                guard kind == "claudeResult", let name = names[subtype] else { return nil }
                var parts = [name]
                if let status = apiErrorStatus, [400,401,402,403,404,408,409,413,422,429,500,502,503,504,529].contains(status) { parts.append("HTTP \(status)") }
                if let turns = numTurns, (0...1000).contains(turns) { parts.append("\(turns) provider-reported turns") }
                let stops = ["end_turn":"end of turn", "max_tokens":"output limit", "refusal":"refusal", "tool_deferred_unavailable":"deferred tool unavailable"]
                if let stop = stopReason.flatMap({ stops[$0] }) { parts.append("last stop: " + stop) }
                let terminals = ["completed":"loop ended", "max_turns":"turn limit", "api_error":"API request failed", "aborted_streaming":"stream interrupted", "aborted_tools":"tools interrupted"]
                if let terminal = terminalReason.flatMap({ terminals[$0] }) { parts.append(terminal) }
                if let count = errorCount, (0...1000).contains(count) { parts.append("\(count) error \(count == 1 ? "entry" : "entries")") }
                if permissionDenied == true { parts.append("provider reported a denied tool request") }
                return " Claude result: " + parts.joined(separator: "; ") + "."
            }
        }
        let version: Int
        let phase: String
        let state: String
        let exitCode: Int?
        let stdoutPresent: Bool
        let stderrPresent: Bool
        let providerResult: ProviderResult?
        private enum CodingKeys: String, CodingKey { case version, phase, state, exitCode, stdoutPresent, stderrPresent, providerResult }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = try c.decode(Int.self, forKey: .version); phase = try c.decode(String.self, forKey: .phase)
            state = try c.decode(String.self, forKey: .state); exitCode = try c.decodeIfPresent(Int.self, forKey: .exitCode)
            stdoutPresent = try c.decode(Bool.self, forKey: .stdoutPresent); stderrPresent = try c.decode(Bool.self, forKey: .stderrPresent)
            // Invalid additional metadata must not erase valid process facts.
            providerResult = try? c.decode(ProviderResult.self, forKey: .providerResult)
        }
    }
    let errorCode: String
    let diagnostic: Diagnostic?
    var message: String {
        let explanations = ["timedOut":"turn timed out", "outputLimit":"provider output exceeded the bound", "quotaOrBilling":"provider quota or billing restriction; no purchase or extra usage was enabled", "modelUnavailable":"selected model unavailable", "configurationRejected":"provider rejected the restricted configuration", "modelMismatch":"provider returned a different model", "toolBoundary":"provider tool/turn boundary rejected", "invalidReply":"provider reply was invalid", "providerRejected":"provider rejected the request", "accessRejected":"provider rejected authentication or access", "authenticationRejected":"subscription authentication could not be verified", "requestRejected":"reviewed request rejected", "providerRefusal":"provider declined the request", "turnLimit":"provider reached the approved turn limit", "providerBudget":"provider ended the request at its configured usage budget"]
        var detail = ""
        var beforeModelRequest = false
        if let d = diagnostic, d.version == 1,
           ["authentication", "reply"].contains(d.phase),
           ["succeeded", "failed", "timedOut", "outputLimit", "unreported"].contains(d.state),
           d.exitCode.map({ (-255...255).contains($0) }) ?? true {
            beforeModelRequest = d.phase == "authentication" && ["authenticationRejected", "timedOut"].contains(errorCode)
            let phase = d.phase == "authentication" ? "Authentication check" : "Model request"
            let state = ["succeeded":"process completed", "failed":"process failed", "timedOut":"process timed out", "outputLimit":"output limit reached", "unreported":"process outcome unknown"][d.state]!
            detail = " \(phase): \(state)" + (d.exitCode.map { ", exit \($0)" } ?? "")
                + "; reply \(d.stdoutPresent ? "present" : "empty"), diagnostics \(d.stderrPresent ? "present" : "empty")."
            if d.phase == "reply", let summary = d.providerResult?.summary { detail += summary }
        }
        return "Selected subscription turn failed (\(explanations[errorCode] ?? "unknown outcome"))." + detail
            + (beforeModelRequest ? " No model request was started." : " Usage may be unknown.")
            + " No retry, model substitution or API fallback."
    }
}
/// Decode only the bounded helper's safe failure envelope. Unknown/private fields
/// never become user text. Shared with native offline protocol fixtures.
public enum SubscriptionFailureSummary {
    public static func message(from data: Data) -> String {
        ((try? JSONDecoder().decode(SubscriptionTurnFailure.self, from: data))
            ?? SubscriptionTurnFailure(errorCode: "unknown", diagnostic: nil)).message
    }
}
public struct TeamTurnClient: TeamTurnExecuting {
    private let root: URL
    private let local: LocalAIAdapter
    public init(root: URL, local: LocalAIAdapter = LocalAIAdapter()) { self.root = root; self.local = local }
    public func turn(plan: LivePlan, index: Int, model: TeamModel, prompt: String) async throws -> TeamTurnReply {
        try await turn(plan: plan, index: index, model: model, prompt: prompt,
                       deadline: ExecutionDeadline(seconds: Double(plan.limits.perCallSeconds)))
    }
    public func turn(plan: LivePlan, index: Int, model: TeamModel, prompt: String, deadline: ExecutionDeadline) async throws -> TeamTurnReply {
        _ = try deadline.remaining()
        let purpose: LocalPlanningPurpose = plan.team.map {
            index < $0.members.count ? .proposal : (index < $0.reviewIndex ? .peerResponse : (index == $0.reviewIndex ? .criticalReview : .decisionBrief))
        } ?? .proposal
        return try await singleTurn(id: plan.id, sessionID: plan.sessionID, index: index, model: model, prompt: prompt,
                                    claude: plan.claude, codex: plan.codex, timeout: plan.limits.perCallSeconds, purpose: purpose, deadline: deadline)
    }
    public func singleTurn(id: UUID, sessionID: UUID, index: Int = 0, model: TeamModel, prompt: String,
                           claude: String, codex: String, timeout: Int, purpose: LocalPlanningPurpose = .proposal, deadline suppliedDeadline: ExecutionDeadline? = nil) async throws -> TeamTurnReply {
        try model.validate(); try Task.checkCancellation()
        guard (15...60).contains(timeout), prompt.utf8.count <= 60_000 else { throw SessionStoreError.invalid("Invalid single-turn bounds.") }
        let deadline = try (suppliedDeadline ?? ExecutionDeadline(seconds: Double(timeout))).bounded(to: Double(timeout))
        _ = try deadline.remaining()
        if let weights = model.localModel {
            var session = RoundtableSession(); session.id = sessionID; session.prompt = prompt
            let trial = try LocalTrialPlan(session: session, model: weights, purpose: purpose)
            let reply = try await local.trial(trial, deadline: deadline)
            return TeamTurnReply(text: reply.text, reportedModel: reply.model,
                tokens: reply.promptTokens.flatMap { input in reply.outputTokens.map { input + $0 } }, limited: reply.outputLimitReached, deadlineExceeded: (try? deadline.remaining()) == nil)
        }
        var folder = try Workspace.validate(root.path)
        for name in ["local-data", "roundtable", "team-turns", id.uuidString + "-" + String(index)] {
            folder.appendPathComponent(name)
            if FileManager.default.fileExists(atPath: folder.path) || (try? FileManager.default.destinationOfSymbolicLink(atPath: folder.path)) != nil {
                guard try FileManager.default.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType == .typeDirectory else {
                    throw SessionStoreError.invalid("Team runtime must stay in a real workspace directory.")
                }
            } else { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
        }
        var value: [String: Any] = ["version": 1, "provider": model.provider.rawValue, "model": model.model,
            "executable": model.provider == .codex ? codex : claude, "prompt": prompt, "timeout": timeout]
        value.merge(try deadline.requestFields) { _, new in new }
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), file = folder.appendingPathComponent("request.json")
        let fd = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw SessionStoreError.invalid("This reviewed team turn already exists; request fresh approval.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data); try handle.close()
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let script = try Workspace.script("roundtable/team_turn.py", inside: root)
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"; env["PYTHONDONTWRITEBYTECODE"] = "1"; env["PYTHONNOUSERSITE"] = "1"
        env.removeValue(forKey: "PYTHONPATH"); env.removeValue(forKey: "PYTHONSTARTUP")
        let result = await ScriptRunner.run(ProcessRequest(executable: PythonRuntime.executable,
            arguments: PythonRuntime.standard + [script.path, "--request", file.path, "--approved-sha256", hash],
            directory: folder, environment: env, timeout: try deadline.remaining(cappedBy: Double(timeout)),
            outputLimit: 4096, isolatedProcessGroup: true))
        try Task.checkCancellation()
        guard result.status == .succeeded else {
            throw SessionStoreError.invalid(SubscriptionFailureSummary.message(from: Data(result.output.utf8)))
        }
        let response = folder.appendingPathComponent("reply.json"), attrs = try FileManager.default.attributesOfItem(atPath: response.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular, (attrs[.referenceCount] as? NSNumber)?.intValue == 1,
              (attrs[.size] as? NSNumber)?.intValue ?? Int.max <= 60_000 else { throw SessionStoreError.invalid("Invalid team reply file.") }
        struct Reply: Decodable { let response: String; let tokens: Int?; let model: String?; let warnings: [String]; let deadlineExceeded: Bool? }
        let reply = try JSONDecoder().decode(Reply.self, from: Data(contentsOf: response))
        return TeamTurnReply(text: reply.response, reportedModel: reply.model, tokens: reply.tokens, deadlineExceeded: reply.deadlineExceeded == true || (try? deadline.remaining()) == nil, warnings: reply.warnings)
    }
}

/// The roster, phases and sharing plan are frozen in LivePlan before this runner is called.
public actor TeamRoundtableService: LiveExecuting {
    private let client: any TeamTurnExecuting
    private let now: @Sendable () -> Double
    private var latest: LiveRunResult?
    private var executing = false
    public init(client: any TeamTurnExecuting, now: @escaping @Sendable () -> Double = ExecutionClock.seconds) { self.client = client; self.now = now }
    public func progress(plan: LivePlan) async -> LiveRunResult? { latest?.id == plan.id ? latest : nil }
    public func execute(plan: LivePlan) async -> LiveRunResult {
        var result = LiveRunResult(plan: plan)
        guard !executing, let team = plan.team else { result.state = "failed"; result.error = "No reviewed team or another run is active."; return result }
        executing = true; defer { executing = false }
        let start = now()
        func update() { let elapsed = now() - start; result.elapsedSeconds = elapsed.isFinite ? max(0, elapsed) : 0; latest = result }
        update()
        do {
            let sessionDeadline = try ExecutionDeadline(seconds: Double(plan.limits.totalSeconds), start: start, now: now)
            try team.validate(); try plan.limits.validate(maximumCalls: 10)
            guard plan.limits.maxCalls == team.callCount else { throw SessionStoreError.invalid("Team plan limit mismatch.") }
            for index in 0..<team.callCount {
                try Task.checkCancellation()
                guard result.reportedTokens < plan.limits.tokenStop else { result.state = "usageLimit"; break }
                let turnDeadline = try sessionDeadline.bounded(to: Double(plan.limits.perCallSeconds))
                let member = team.member(at: index), prompt = try team.prompt(question: plan.question, turn: index, turns: result.turns, objective: plan.objective)
                guard prompt.utf8.count <= 60_000 else { throw SessionStoreError.invalid("Compiled team prompt is too large; no truncation or fallback.") }
                let turn = LiveTurn(provider: member.model.provider.rawValue, role: team.role(at: index), state: "running", response: "", tokens: nil, model: nil, warnings: [], error: nil, requestedModel: member.model.model)
                result.turns.append(turn); result.callsStarted += 1; update()
                let wake = ContinuousClock.now + .seconds(try turnDeadline.remaining())
                let reply = try await withThrowingTaskGroup(of: TeamTurnReply.self) { group in
                    group.addTask {
                        _ = try turnDeadline.remaining()
                        return try await self.client.turn(plan: plan, index: index, model: member.model, prompt: prompt, deadline: turnDeadline)
                    }
                    group.addTask { try await Task.sleep(until: wake, clock: .continuous); throw SessionStoreError.invalid("Team turn deadline reached; no retry.") }
                    defer { group.cancelAll() }
                    return try await group.next()!
                }
                try Task.checkCancellation()
                guard !reply.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, reply.text.utf8.count <= 4000,
                      (reply.reportedModel?.utf8.count ?? 0) <= 256, reply.tokens.map({ (0...4_000_000_000).contains($0) }) ?? true,
                      reply.warnings.count <= 10, reply.warnings.allSatisfy({ $0.utf8.count <= 512 }) else { throw SessionStoreError.invalid("Invalid or oversized team reply.") }
                result.turns[index].response = reply.text; result.turns[index].model = reply.reportedModel
                result.turns[index].tokens = reply.tokens; result.turns[index].warnings = reply.warnings; result.turns[index].state = "succeeded"
                if let tokens = reply.tokens { result.reportedTokens += tokens }
                if reply.tokens == nil { result.usageUnknown = true }
                if reply.deadlineExceeded { throw SessionStoreError.invalid("Team reply arrived after its deadline; retained as evidence, no further calls.") }
                _ = try turnDeadline.remaining()
                if reply.tokens == nil { result.usageUnknown = true; result.state = "usageUnknown"; update(); break }
                if reply.limited {
                    result.turns[index].warnings.append("Output limit reached; reply may be incomplete.")
                    result.state = "usageLimit"; result.error = "Incomplete local output; further critique/synthesis stopped."; update(); break
                }
                update()
                if index == team.callCount - 1 { _ = try sessionDeadline.remaining(); result.state = "complete" }
            }
        } catch {
            result.state = Task.isCancelled ? "cancelled" : "failed"
            result.error = Task.isCancelled ? "Cancelled team run. An in-flight turn may still consume usage; approval was not retained." : error.localizedDescription
            if let index = result.turns.indices.last, result.turns[index].state == "running" {
                result.turns[index].state = result.state; result.turns[index].error = "Turn interrupted or rejected; usage unknown."; result.usageUnknown = true
            }
        }
        update(); return result
    }
}
public actor RoundtableExecutionService: LiveExecuting {
    private let legacy: SubscriptionLiveService
    private let team: TeamRoundtableService
    public init(root: URL) { legacy = SubscriptionLiveService(root: root); team = TeamRoundtableService(client: TeamTurnClient(root: root)) }
    public func execute(plan: LivePlan) async -> LiveRunResult { if plan.team != nil { return await team.execute(plan: plan) }; return await legacy.execute(plan: plan) }
    public func progress(plan: LivePlan) async -> LiveRunResult? { if plan.team != nil { return await team.progress(plan: plan) }; return await legacy.progress(plan: plan) }
}
