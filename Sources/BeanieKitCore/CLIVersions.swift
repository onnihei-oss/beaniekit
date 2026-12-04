import Foundation

/// The provider CLI versions BeanieKit was last tested with (recorded 2026-11-24, checked 2026-11-28, M8).
/// A different version still runs; the seat picker only says so, because flags and sign-in output can
/// change between releases (for example Claude's planned `--bare` default for `-p`).
public enum CLIVersions {
    public static let testedClaude = "2.1.330"
    public static let testedCodex = "0.171.0"

    /// The first dotted version number in the text, or nil. Nothing else from the CLI is kept.
    public static func parse(_ text: String) -> String? {
        guard let range = text.range(of: #"\d+(\.\d+){1,3}"#, options: .regularExpression) else { return nil }
        return String(text[range])
    }

    /// -1, 0 or 1 comparing dotted versions numerically.
    public static func compare(_ a: String, _ b: String) -> Int {
        let left = a.split(separator: ".").map { Int($0) ?? 0 }, right = b.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(left.count, right.count) {
            let x = index < left.count ? left[index] : 0, y = index < right.count ? right[index] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    /// A short notice when a CLI's version differs from the tested one; nil when it matches or is unknown.
    public static func notice(tool: String, version: String?, tested: String) -> String? {
        guard let version, compare(version, tested) != 0 else { return nil }
        let side = compare(version, tested) > 0 ? "newer" : "older"
        return "\(tool) \(version) is \(side) than the tested \(tested). If a run fails, check its sign-in first."
    }

    /// Runs `<executable> --version` with a minimal environment and a short deadline.
    public static func read(executable: String,
                            runner: @Sendable (ProcessRequest) async -> ScriptResult = ScriptRunner.run) async -> String? {
        guard executable.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: executable) else { return nil }
        let result = await runner(ProcessRequest(executable: URL(fileURLWithPath: executable), arguments: ["--version"],
                                                 directory: URL(fileURLWithPath: NSTemporaryDirectory()),
                                                 environment: ["PATH": "/usr/bin:/bin"], timeout: 10, outputLimit: 256,
                                                 isolatedProcessGroup: false, stdoutOnly: true))
        return result.status == .succeeded ? parse(result.output) : nil
    }
}
