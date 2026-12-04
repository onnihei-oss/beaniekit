import Foundation

/// Which Claude CLI on this Mac is signed in to a subscription. Found by asking each candidate for its sign-in status
/// (`roundtable/claude_probe.py`, which runs only the status command and never returns the CLI's own text).
public struct ClaudeDiscovery: Equatable, Sendable {
    public struct Candidate: Equatable, Sendable {
        public var path: String
        public var ok: Bool
        public var reason: String
        /// The CLI's version number, when the probe could read it.
        public var version: String?
        public init(path: String, ok: Bool, reason: String, version: String? = nil) {
            self.path = path; self.ok = ok; self.reason = reason; self.version = version
        }
    }
    /// The first candidate that passed, or nil.
    public var chosen: String?
    public var candidates: [Candidate]
    public init(chosen: String?, candidates: [Candidate]) { self.chosen = chosen; self.candidates = candidates }

    /// A discovery that passes without running anything (the fixture table).
    public static func fixture(path: String = "/fixture/claude") -> ClaudeDiscovery {
        ClaudeDiscovery(chosen: path, candidates: [Candidate(path: path, ok: true, reason: "")])
    }

    /// The chosen CLI's version notice, or nil when it is the tested version or unknown.
    public var versionNotice: String? {
        guard let chosen else { return nil }
        return CLIVersions.notice(tool: "Claude CLI", version: candidates.first { $0.path == chosen }?.version,
                                  tested: CLIVersions.testedClaude)
    }

    /// Why Claude models cannot be seated, or nil when a signed-in CLI was found.
    public var unavailableReason: String? {
        if chosen != nil { return nil }
        guard let first = candidates.first else {
            return "No Claude CLI found on this Mac. Install Claude Code, then run `claude auth login` in Terminal."
        }
        let checked = candidates.map { "\($0.path) (\($0.reason))" }.joined(separator: ", ")
        return "No signed-in Claude CLI found. Checked: \(checked). To sign in, run `\(first.path) auth login` in Terminal."
    }

    /// The line under the subscription list in the seat picker.
    public var line: String {
        if let chosen {
            let version = candidates.first { $0.path == chosen }?.version
            return "Claude CLI: \(chosen)" + (version.map { " · \($0)" } ?? "")
        }
        if candidates.isEmpty { return "Claude CLI: none found" }
        return "Claude CLI: none signed in (found " + candidates.map(\.path).joined(separator: ", ") + ")"
    }

    /// Probes candidates in order and stops at the first that passes, which `remember` is told about.
    public static func discover(candidates: [String], probe: (String) async -> Candidate,
                                remember: (String) -> Void = { _ in }) async -> ClaudeDiscovery {
        var results: [Candidate] = []
        for path in candidates {
            let result = await probe(path)
            results.append(result)
            if result.ok { remember(path); return ClaudeDiscovery(chosen: path, candidates: results) }
        }
        return ClaudeDiscovery(chosen: nil, candidates: results)
    }

    /// Reads the probe's one JSON line. Anything else is a failure with a fixed reason; the text is never shown.
    public static func parse(_ result: ScriptResult, path: String) -> Candidate {
        guard result.status == .succeeded,
              let object = (try? JSONSerialization.jsonObject(with: Data(result.output.utf8))) as? [String: Any],
              let ok = object["ok"] as? Bool else {
            return Candidate(path: path, ok: false, reason: result.status == .timedOut ? "did not answer in time" : "could not be checked")
        }
        if ok { return Candidate(path: path, ok: true, reason: "", version: (object["version"] as? String).flatMap(CLIVersions.parse)) }
        let reason = (object["reason"] as? String).flatMap { $0.utf8.count <= 80 && !$0.isEmpty ? $0 : nil } ?? "not signed in"
        return Candidate(path: path, ok: false, reason: reason)
    }

    /// The live discovery: probes every candidate through the isolated interpreter with a minimal environment.
    public static func live(root: URL?, candidates: [String] = LiveExecutables.claudeCandidates(),
                            runner: @Sendable @escaping (ProcessRequest) async -> ScriptResult = ScriptRunner.run) async -> ClaudeDiscovery {
        let base = root ?? URL(fileURLWithPath: Workspace.discover())
        return await discover(candidates: candidates, probe: { path in
            guard let script = try? Workspace.script("roundtable/claude_probe.py", inside: base) else {
                return Candidate(path: path, ok: false, reason: "the BeanieKit folder is incomplete")
            }
            var env = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "PYTHONDONTWRITEBYTECODE": "1", "PYTHONNOUSERSITE": "1"]
            if let home = ProcessInfo.processInfo.environment["HOME"] { env["HOME"] = home }
            let result = await runner(ProcessRequest(executable: PythonRuntime.executable,
                arguments: PythonRuntime.isolated + [script.path, "--binary", path], directory: base, environment: env,
                timeout: 30, outputLimit: 4096, isolatedProcessGroup: false, stdoutOnly: true))
            return parse(result, path: path)
        }, remember: { LiveExecutables.rememberClaude($0) })
    }
}
