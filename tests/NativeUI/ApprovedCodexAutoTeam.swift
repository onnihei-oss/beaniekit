import XCTest

/// Only compiled by the explicitly authorized live trial script; no default suite generation.
@MainActor final class NativeScreenTests: XCTestCase {
    let workspace = "__BEANIEKIT_UI_FIXTURE_ROOT__"
    let question = "BeanieKit Roundtable saves sessions and replies, captures decisions, exports Markdown and builds approval-gated teams. What is one small next milestone? Give three steps, one acceptance test and one risk. Planning only; no tools or research."
    let models = ["gpt-6.1-sol", "gpt-6-astra", "gpt-6-astra", "gpt-6.1-sol"]
    // Skip macOS window restore, so a crash in an earlier run cannot show a "Reopen windows?" alert over the app.
    let app: XCUIApplication = { let a = XCUIApplication(); a.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-bk.roundtable.mode", "classic"]; return a }()
    func text(_ item: XCUIElement) -> String { item.value.map { String(describing: $0) } ?? item.label }
    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.windows.firstMatch.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
        print("APPROVED CODEX TEAM [\(name)]\n\(app.debugDescription)")
    }
    func replace(_ item: XCUIElement, _ value: String) {
        XCTAssertTrue(item.waitForExistence(timeout: 5)); item.click(); item.typeKey("a", modifierFlags: .command); item.typeText(value)
        XCTAssertEqual(item.value as? String, value)
    }
    func testOneExplicitlyApprovedCodexAutoTeam() throws {
        continueAfterFailure = false
        app.launchEnvironment["BEANIEKIT_ROOT"] = workspace; app.launch(); defer { app.terminate() }
        replace(app.textFields["Session title"], "Approved Codex Auto team trial")
        replace(app.textViews["Planning question"], question)
        app.buttons["team.open"].click(); XCTAssertTrue(app.buttons["team.check"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["team.review"].isEnabled); XCTAssertFalse(app.buttons["team.approve"].exists)
        app.buttons["team.check"].click()
        let auto = app.buttons["team.auto"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: auto)], timeout: 25), .completed)
        XCTAssertEqual(text(app.checkBoxes["team.provider.codex"]), "1")
        XCTAssertEqual(text(app.checkBoxes["team.provider.claude"]), "0")
        XCTAssertEqual(text(app.checkBoxes["team.provider.ollama"]), "0")
        let size = app.steppers["team.size"]; XCTAssertEqual(text(size), "3")
        size.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)).click()
        XCTAssertEqual(text(size), "2")
        auto.click()
        // Preserve this historical trial's approved4/5-call scope.
        let discussion = app.checkBoxes["team.discussion"]
        XCTAssertTrue(discussion.exists)
        if discussion.value as? Int == 1 { discussion.click() }
        XCTAssertEqual(discussion.value as? Int,0)
        XCTAssertEqual(text(app.staticTexts["team.summary"]), "2 participants · 2 distinct requested models · 4 planned turns")
        for index in 0..<2 { XCTAssertTrue(text(app.staticTexts["team.member.\(index)"]).contains(models[index])) }
        shot("Actual cached Codex-only Auto team — two distinct requested models")
        app.buttons["team.review"].click(); XCTAssertTrue(app.buttons["team.approve"].waitForExistence(timeout: 10))
        XCTAssertEqual(text(app.staticTexts["team.reviewQuestion"]), question)
        for index in 0..<4 { XCTAssertTrue(text(app.staticTexts["team.reviewTurn.\(index)"]).contains(models[index])) }
        let limits = text(app.staticTexts["team.reviewLimits"])
        XCTAssertTrue(limits.contains("4 planned") && limits.contains("45s") && limits.contains("180s"))
        shot("Exact one-use Codex Auto team approval — four planned subscription calls")
        app.buttons["team.approve"].click() // One approval, no automatic retries or fallback.
        let state = app.staticTexts["team.resultState"]
        let terminal = state.waitForExistence(timeout: 210)
        shot("Actual Codex Auto team terminal state")
        XCTAssertTrue(terminal, app.debugDescription)
        XCTAssertTrue(text(state).contains("complete") && text(state).contains("4/4"), app.debugDescription)
        XCTAssertFalse(app.buttons["team.approve"].exists)
        app.buttons["team.close"].click()
        let heading = app.staticTexts["Team run · complete · 4/4 model turns"]
        XCTAssertTrue(heading.waitForExistence(timeout: 10))
        let roles = ["Independent proposal 1", "Independent proposal 2", "Critical review", "Decision brief"]
        for role in roles { app.buttons["live.reply." + role].click() }
        shot("Real independent Codex proposals, review and decision brief")
        app.typeKey("q", modifierFlags: .command); XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        app.launch(); XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 10)); app.buttons["Open saved…"].click()
        let open = app.buttons["Open Approved Codex Auto team trial"]; XCTAssertTrue(open.waitForExistence(timeout: 5)); open.click()
        XCTAssertTrue(heading.waitForExistence(timeout: 10)); XCTAssertFalse(app.buttons["team.approve"].exists)
        app.buttons["team.open"].click(); XCTAssertTrue(app.buttons["team.check"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["team.review"].isEnabled); XCTAssertFalse(app.buttons["team.approve"].exists)
        shot("Actual Codex team reopened — saved results, fresh check and approval required")
        app.buttons["team.close"].click()
    }
}
