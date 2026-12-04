import XCTest

@MainActor
final class LocalHistorySaveTests: XCTestCase {
    // Skip macOS window restore, so a crash in an earlier run cannot show a "Reopen windows?" alert over the app.
    let app: XCUIApplication = { let a = XCUIApplication(); a.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-bk.roundtable.mode", "classic"]; return a }()
    let workspace = "__BEANIEKIT_UI_FIXTURE_ROOT__"
    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchEnvironment["BEANIEKIT_ROOT"] = workspace
        app.launch()
        XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 10))
    }
    override func tearDownWithError() throws { app.terminate() }
    func openSession() {
        app.buttons["Open saved…"].click()
        let open = app.buttons["Open UI fixture — local reply save"]
        let history = app.scrollViews["session.history"]
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        for _ in 0..<10 {
            if open.exists && history.frame.contains(open.frame) { break }
            history.scroll(byDeltaX: 0, deltaY: -250)
        }
        XCTAssertTrue(open.waitForExistence(timeout: 5)); open.click()
        XCTAssertTrue(app.buttons["local.open"].waitForExistence(timeout: 5))
    }
    func reveal(_ element: XCUIElement, in content: XCUIElement) {
        for _ in 0..<20 {
            if element.exists && content.frame.contains(element.frame) && element.isHittable { break }
            content.scroll(byDeltaX: 0, deltaY: -180)
        }
        XCTAssertTrue(element.isHittable, app.debugDescription)
    }
    /// The readiness and history keys sit at the bottom of the Classic scroll view, under the dock in a short window.
    func clickRevealed(_ identifier: String) {
        let button = app.buttons[identifier]
        reveal(button, in: app.scrollViews["roundtable.contents"])
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        button.click()
    }
    func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        print("LOCAL FIXTURE UI EVIDENCE [\(name)]\n\(app.debugDescription)")
    }
    func testExplicitFixtureReplySaveQuitAndReopenWithOriginalInputsAndNoApproval() throws {
        openSession()
        let question = app.textViews["Planning question"].value as? String
        let notes = app.textViews["Session notes"]
        notes.click(); notes.typeText("Fixture notes saved with reply.")
        let database = URL(fileURLWithPath: workspace).appendingPathComponent("local-data/roundtable/sessions.sqlite")
        let before = try Data(contentsOf: database)
        clickRevealed("local.open")
        let check = app.buttons["local.check"]
        XCTAssertTrue(check.waitForExistence(timeout: 5)); check.click()
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: check)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        let content = app.scrollViews["local.contents"]
        let edit = app.buttons["local.briefEdit"]; reveal(edit, in: content); edit.click()
        let brief = "LOCAL HISTORY UI FIXTURE: original included brief."
        let editor = app.textViews["local.brief"]; reveal(editor, in: content); editor.click(); editor.typeText(brief)
        XCTAssertEqual(editor.value as? String, brief)
        let include = app.checkBoxes["local.includeBrief"]; reveal(include, in: content); include.click()
        let picker = app.popUpButtons["local.model"]; reveal(picker, in: content); picker.click()
        let option = app.menuItems["fixture:small"]; XCTAssertTrue(option.waitForExistence(timeout: 5)); option.click()
        let review = app.buttons["local.review"]; reveal(review, in: content); review.click()
        let approve = app.buttons["local.approve"]; XCTAssertTrue(approve.waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["local.reviewQuestion"].value as? String ?? app.staticTexts["local.reviewQuestion"].label, question)
        XCTAssertEqual(app.staticTexts["local.reviewBrief"].value as? String ?? app.staticTexts["local.reviewBrief"].label, brief)
        // This executable was compiled with LocalHistoryFixtureTransport, which has no network path.
        approve.click()
        let reply = app.staticTexts["local.reply"]
        XCTAssertTrue(reply.waitForExistence(timeout: 10))
        let replyText = reply.value as? String ?? reply.label
        XCTAssertTrue(replyText.hasPrefix("LOCAL HISTORY UI FIXTURE REPLY:"))
        XCTAssertEqual(try Data(contentsOf: database), before, "Receiving the fixture reply must not autosave")
        let save = app.buttons["local.saveReply"]; reveal(save, in: content)
        shot("Unsaved fixed fixture reply — explicit save required")
        save.click()
        let savedStatus = app.staticTexts["local.replySaveStatus"]
        XCTAssertTrue(savedStatus.waitForExistence(timeout: 10))
        XCTAssertEqual(savedStatus.value as? String ?? savedStatus.label, "Reply and session saved locally.")
        XCTAssertFalse(save.isEnabled, "The same reply cannot be saved twice")
        XCTAssertNotEqual(try Data(contentsOf: database), before)
        let saved = try Data(contentsOf: database)
        shot("Fixed fixture reply explicitly saved with session")
        app.buttons["local.close"].click()
        XCTAssertEqual(notes.value as? String, "Fixture notes saved with reply.")
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        app.launch(); XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 10)); openSession()
        clickRevealed("local.history.open")
        let historyReply = app.staticTexts["local.history.reply"]
        XCTAssertTrue(historyReply.waitForExistence(timeout: 5))
        XCTAssertEqual(historyReply.value as? String ?? historyReply.label, replyText)
        XCTAssertEqual(app.staticTexts["local.history.question"].value as? String ?? app.staticTexts["local.history.question"].label, question)
        XCTAssertEqual(app.staticTexts["local.history.brief"].value as? String ?? app.staticTexts["local.history.brief"].label, brief)
        XCTAssertFalse(app.buttons["local.approve"].exists); XCTAssertFalse(app.buttons["live.approve"].exists)
        let usage = app.staticTexts["local.history.usage"].value as? String ?? app.staticTexts["local.history.usage"].label
        XCTAssertTrue(usage.contains("33")); XCTAssertTrue(usage.contains("17")); XCTAssertTrue(usage.contains("256"))
        shot("Saved fixed reply reopened after normal Quit — exact original inputs and no approval")
        app.buttons["local.history.close"].click()
        clickRevealed("local.open")
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["local.ollama"].value as? String ?? app.staticTexts["local.ollama"].label, "Not checked")
        XCTAssertFalse(app.staticTexts["local.reply"].exists); XCTAssertFalse(app.buttons["local.saveReply"].exists)
        XCTAssertFalse(app.buttons["local.approve"].exists)
        XCTAssertEqual(try Data(contentsOf: database), saved)
        app.buttons["local.close"].click()
    }
}
