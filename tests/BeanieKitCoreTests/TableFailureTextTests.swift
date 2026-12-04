import XCTest
@testable import BeanieKitCore

final class TableFailureTextTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func matches(_ pattern: String, in text: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: pattern)
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { m in
            Range(m.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    private func swiftCodes() throws -> Set<String> {
        let dir = root.appendingPathComponent("Sources/BeanieKitCore")
        var codes = Set<String>()
        for file in try FileManager.default.contentsOfDirectory(atPath: dir.path) where file.hasSuffix(".swift") {
            let text = try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8)
            codes.formUnion(matches(#"TableCallError\(code: "(\w+)""#, in: text))
        }
        return codes
    }

    private func pythonCodes() throws -> Set<String> {
        var codes = Set<String>()
        for file in ["team_turn.py", "api_turn.py"] {
            let text = try String(contentsOf: root.appendingPathComponent("roundtable/" + file), encoding: .utf8)
            var found = matches(#"return\s*'([a-z]+[A-Z]\w*)'"#, in: text)
            found += matches(#"TurnFailure\('(\w+)'"#, in: text)
            found += matches(#"'errorCode':'(\w+)'"#, in: text)
            if let r = text.range(of: "CODES=(") {
                let tuple = String(text[r.upperBound...].prefix(400).prefix { $0 != ")" })
                found += matches(#"'(\w+)'"#, in: tuple)
            }
            codes.formUnion(found)
        }
        return codes
    }

    func testEveryCodeInTheSourcesHasItsOwnText() throws {
        let swift = try swiftCodes(), python = try pythonCodes()
        XCTAssertTrue(swift.isSuperset(of: ["timedOut", "localUnavailable", "promptTooLarge", "quotaOrBilling", "notApproved"]), "\(swift)")
        XCTAssertTrue(python.isSuperset(of: ["outputLimit", "providerRefusal", "turnLimit", "providerBudget", "rateLimited", "toolBoundary"]), "\(python)")
        let generic = TableFailureText.forCall(code: "zzUnknown", provider: .claude, model: "claude-opus-5-5", details: "", resetsAt: nil)
        XCTAssertFalse(generic.action.isEmpty)
        for code in swift.union(python).sorted() {
            XCTAssertTrue(TableFailureText.knownCodes.contains(code), "No specific text for \(code)")
            let text = TableFailureText.forCall(code: code, provider: .claude, model: "claude-opus-5-5", details: "x", resetsAt: nil)
            XCTAssertNotEqual(text.sentence, generic.sentence, code)
        }
        for code in TableFailureText.knownCodes.union(["zzUnknown"]) {
            for provider in TableProvider.allCases {
                let text = TableFailureText.forCall(code: code, provider: provider, model: "claude-opus-5-5", details: "x", resetsAt: Date())
                XCTAssertFalse(text.sentence.isEmpty); XCTAssertFalse(text.action.isEmpty)
                for part in [text.sentence, text.action] {
                    XCTAssertFalse(part.contains("\u{2014}"), part); XCTAssertFalse(part.contains("!"), part)
                }
            }
        }
    }

    func testExactSentences() {
        let claude = TableFailureText.forCall(code: "authenticationRejected", provider: .claude, model: "claude-opus-5-5", details: "", resetsAt: nil)
        XCTAssertEqual(claude.action, "Sign in again: run `claude auth login` in Terminal, then press Wait and try again.")
        let openrouter = TableFailureText.forCall(code: "quotaOrBilling", provider: .openrouter, model: "google/gemini-4-carbon", details: "HTTP 402", resetsAt: nil)
        XCTAssertEqual(openrouter.sentence, "Your OpenRouter credit has run out.")
        XCTAssertEqual(openrouter.action, "Add credit on openrouter.ai, then press Wait and try again.")
        XCTAssertEqual(openrouter.details, "quotaOrBilling: HTTP 402")
        let timed = TableFailureText.forCall(code: "timedOut", provider: .codex, model: "gpt-6.2-sol", details: "", resetsAt: nil)
        XCTAssertEqual(timed.sentence, "GPT-6.2 Sol took longer than the per-call limit.")
    }

    func testActionsNameTheRealKeys() {
        // The pause sheet has "Wait and try again"; a stopped run has "Resume run" and no swap key.
        let pause = TableFailureText.forCall(code: "timedOut", provider: .claude, model: "claude-opus-5-5", details: "", resetsAt: nil)
        XCTAssertTrue(pause.action.contains("Wait and try again"), pause.action)
        XCTAssertTrue(pause.action.contains("swap this seat"), pause.action)
        let run = TableFailureText.forCall(code: "timedOut", provider: .claude, model: "claude-opus-5-5", details: "", resetsAt: nil, inPause: false)
        XCTAssertTrue(run.action.contains("Resume run"), run.action)
        XCTAssertFalse(run.action.contains("Wait and try again") || run.action.contains("swap"), run.action)
        for code in TableFailureText.knownCodes {
            let text = TableFailureText.forCall(code: code, provider: .claude, model: "claude-opus-5-5", details: "", resetsAt: nil, inPause: false)
            XCTAssertFalse(text.action.contains("press Wait") || text.action.contains("Press Wait"), "\(code): \(text.action)")
        }
        var failed = TableRun(runID: UUID(), sessionID: UUID(), question: "q", setup: TableFix.balanced(maxCalls: 24),
                              charter: TableCharter.make(question: "q", mode: .plan))
        failed.state = .failed; failed.error = "Draft call to claude-opus-5-5 failed (timedOut): slow"
        XCTAssertTrue(TableFailureText.forRun(failed)!.action.contains("Resume run"))
    }

    func testAnInterruptedRunSaysItsLastCallMayHaveBeenUsed() {
        var run = TableRun(runID: UUID(), sessionID: UUID(), question: "q", setup: TableFix.balanced(maxCalls: 24),
                           charter: TableCharter.make(question: "q", mode: .plan))
        run.state = .failed; run.error = "Interrupted: the app closed during a call."
        let text = TableFailureText.forRun(run)!
        XCTAssertTrue(text.sentence.contains("last call may already have been billed"), text.sentence)
        XCTAssertEqual(text.action, "Press Resume run to carry on from the saved part.")
    }

    func testAFinishedRunsReceiptFailuresNameResumeNotWait() throws {
        var run = TableRun(runID: UUID(), sessionID: UUID(), question: "q", setup: TableFix.balanced(maxCalls: 24),
                           charter: TableCharter.make(question: "q", mode: .plan))
        let seat = try XCTUnwrap(run.setup.drafters.first)
        var call = TableCall(index: 0, stage: .draft, seat: seat.id, provider: .claude, requestedModel: seat.model, repair: false,
                             state: .failed, seconds: 1)
        call.errorCode = "rateLimited"; call.error = "slow down"
        run.calls = [call]; run.state = .failed
        let failure = try XCTUnwrap(TableReceipt(run: run).failures.first)
        XCTAssertFalse(failure.action.contains("Wait and try again"), failure.action)
        XCTAssertTrue(failure.action.contains("Resume run"), failure.action)
        // A cancelled or finished run has no key to press: no key is named.
        for state in [TableRunState.cancelled, .complete] {
            run.state = state
            let neutral = try XCTUnwrap(TableReceipt(run: run).failures.first)
            XCTAssertFalse(neutral.action.contains("Resume run") || neutral.action.contains("Wait and try again"), neutral.action)
            XCTAssertTrue(neutral.action.contains("start a new run"), neutral.action)
        }
        // A pause with a pause record shows "Pause options…", so that is the key named.
        run.state = .paused
        run.pause = TablePause(seat: seat.id, model: seat.model, stage: .draft, code: "rateLimited", message: "slow", retryAfterSeconds: nil,
                               canDropSeat: true, at: Date(timeIntervalSince1970: 1_700_000_000))
        let paused = try XCTUnwrap(TableReceipt(run: run).failures.first)
        XCTAssertTrue(paused.action.contains("Pause options"), paused.action)
    }

    func testUnreadableStoredRunsPointToANewSessionNotDiskSpace() {
        var run = TableRun(runID: UUID(), sessionID: UUID(), question: "q", setup: TableFix.balanced(maxCalls: 24),
                           charter: TableCharter.make(question: "q", mode: .plan))
        run.state = .failed
        for message in ["The stored runs could not be read, so nothing was started.", "The stored run could not be read, so it was not resumed."] {
            run.error = message
            let viaRun = TableFailureText.forRun(run)!, viaMessage = TableFailureText.forMessage(message)
            for text in [viaRun, viaMessage] {
                XCTAssertTrue(text.action.contains("new session"), text.action)
                XCTAssertFalse(text.action.contains("disk space"), text.action)
            }
        }
    }

    func testAnOlderInterruptedRunDoesNotNameADisabledResumeKey() {
        var run = TableRun(runID: UUID(), sessionID: UUID(), question: "q", setup: TableFix.balanced(maxCalls: 24),
                           charter: TableCharter.make(question: "q", mode: .plan))
        run.state = .running
        XCTAssertTrue(TableFailureText.forRun(run, resumable: true)!.action.contains("Resume run"))
        XCTAssertEqual(TableFailureText.forRun(run, resumable: false)!.action, "Open the newest run to resume.")
        XCTAssertEqual(TableFailureText.forRun(run, resumable: false)!.details, "")
    }

    func testARunSavedAsRunningShowsTheInterruptedSentence() {
        var run = TableRun(runID: UUID(), sessionID: UUID(), question: "q", setup: TableFix.balanced(maxCalls: 24),
                           charter: TableCharter.make(question: "q", mode: .plan))
        run.state = .running; run.error = nil
        XCTAssertEqual(run.shownState, .interrupted)
        XCTAssertEqual(TableFailureText.forRun(run)?.sentence, TableFailureText.interruptedSentence)
        XCTAssertTrue(TableFailureText.interruptedSentence.contains("billed"))
    }

    func testClaudeAccessRejectedSaysHowToSignIn() {
        let claude = TableFailureText.forCall(code: "accessRejected", provider: .claude, model: "claude-opus-5-5", details: "", resetsAt: nil)
        XCTAssertTrue(claude.action.contains("claude auth login"), claude.action)
        XCTAssertTrue(claude.action.contains("Terminal"), claude.action)
        let codex = TableFailureText.forCall(code: "accessRejected", provider: .codex, model: "gpt-6.2-sol", details: "", resetsAt: nil)
        XCTAssertTrue(codex.action.contains("codex login"), codex.action)
    }

    func testResetDateIsInTheSentence() {
        let reset = Date(timeIntervalSince1970: 1_795_626_300)
        let text = TableFailureText.forCall(code: "quotaOrBilling", provider: .codex, model: "gpt-6.2-sol", details: "", resetsAt: reset)
        XCTAssertTrue(text.sentence.hasPrefix("ChatGPT's usage limit is reached until "), text.sentence)
        XCTAssertEqual(text.action, "Wait until then, continue without this seat, or swap it.")
        let gb = TableFailureText.dateText(reset, locale: Locale(identifier: "en_GB"), timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertTrue(gb.contains("Nov"), gb)
        XCTAssertTrue(gb.contains(":"), gb)
    }

    func testRunLevelTextByKind() {
        var run = TableRun(runID: UUID(), sessionID: UUID(), question: "q", setup: TableFix.balanced(maxCalls: 24),
                           charter: TableCharter.make(question: "q", mode: .plan))
        // A stored run still marked running was interrupted (`shownState`); the views hide this panel while a run is live.
        XCTAssertEqual(TableFailureText.forRun(run)?.sentence, TableFailureText.interruptedSentence)
        run.state = .complete
        XCTAssertNil(TableFailureText.forRun(run))
        run.state = .failed
        run.error = "Edit reply from claude-opus-5-5 was not valid after one repair: bad json"
        var text = TableFailureText.forRun(run)!
        XCTAssertTrue(text.sentence.contains("Claude Opus 5.5"), text.sentence)
        XCTAssertEqual(text.details, run.error)
        run.state = .usageLimit; run.error = "Call limit of 12 reached; stopped before the next call."
        text = TableFailureText.forRun(run)!
        XCTAssertEqual(text.sentence, "The run stopped at its call limit.")
        run.state = .failed; run.error = "Could not save the run; no further calls"
        XCTAssertEqual(TableFailureText.forRun(run)!.sentence, "The run could not be saved, so it stopped.")
        run.error = "Draft call to google/gemini-4-carbon failed (quotaOrBilling): HTTP 402"
        XCTAssertEqual(TableFailureText.forRun(run)!.sentence, "Your OpenRouter credit has run out.")
        run.error = "something new"
        XCTAssertFalse(TableFailureText.forRun(run)!.action.isEmpty)
    }
}
