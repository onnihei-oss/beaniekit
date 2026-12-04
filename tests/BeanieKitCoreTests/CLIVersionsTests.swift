import XCTest
@testable import BeanieKitCore

final class CLIVersionsTests: XCTestCase {
    func testParseKeepsOnlyTheVersionNumber() {
        XCTAssertEqual(CLIVersions.parse("2.1.330 (Claude Code)"), "2.1.330")
        XCTAssertEqual(CLIVersions.parse("codex-cli 0.171.0\n"), "0.171.0")
        XCTAssertNil(CLIVersions.parse("command not found"))
    }

    func testCompareIsNumericNotTextual() {
        XCTAssertEqual(CLIVersions.compare("2.1.330", "2.1.330"), 0)
        XCTAssertEqual(CLIVersions.compare("2.1.331", "2.1.330"), 1)
        XCTAssertEqual(CLIVersions.compare("2.1.99", "2.1.330"), -1)
        XCTAssertEqual(CLIVersions.compare("2.2", "2.1.330"), 1)
    }

    func testNoticeOnlyWhenTheVersionDiffers() {
        XCTAssertNil(CLIVersions.notice(tool: "Claude CLI", version: CLIVersions.testedClaude, tested: CLIVersions.testedClaude))
        XCTAssertNil(CLIVersions.notice(tool: "Claude CLI", version: nil, tested: CLIVersions.testedClaude))
        let newer = CLIVersions.notice(tool: "Codex CLI", version: "0.172.0", tested: "0.171.0")
        XCTAssertEqual(newer, "Codex CLI 0.172.0 is newer than the tested 0.171.0. If a run fails, check its sign-in first.")
        XCTAssertTrue(CLIVersions.notice(tool: "Codex CLI", version: "0.170.1", tested: "0.171.0")?.contains("older") == true)
    }

    func testDiscoveryCarriesTheProbedVersionIntoItsLineAndNotice() {
        let ok = ScriptResult(status: .succeeded, exitCode: 0, output: #"{"ok":true,"plan":"max","version":"2.1.331"}"#, truncated: false)
        let candidate = ClaudeDiscovery.parse(ok, path: "/opt/claude")
        XCTAssertEqual(candidate.version, "2.1.331")
        let discovery = ClaudeDiscovery(chosen: "/opt/claude", candidates: [candidate])
        XCTAssertEqual(discovery.line, "Claude CLI: /opt/claude · 2.1.331")
        XCTAssertTrue(discovery.versionNotice?.hasPrefix("Claude CLI 2.1.331 is newer") == true)
        let odd = ScriptResult(status: .succeeded, exitCode: 0, output: #"{"ok":true,"version":"rm -rf"}"#, truncated: false)
        XCTAssertNil(ClaudeDiscovery.parse(odd, path: "/opt/claude").version)
    }

    func testReadRunsVersionAndParsesIt() async {
        let version = await CLIVersions.read(executable: "/bin/echo") { request in
            XCTAssertEqual(request.arguments, ["--version"])
            return ScriptResult(status: .succeeded, exitCode: 0, output: "codex-cli 0.171.0", truncated: false)
        }
        XCTAssertEqual(version, "0.171.0")
        let missing = await CLIVersions.read(executable: "/nonexistent/codex")
        XCTAssertNil(missing)
    }
}
