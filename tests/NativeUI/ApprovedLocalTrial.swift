import XCTest

/// Compiled only by the separate explicitly approved local-trial command.
/// Never included in the ordinary no-model native test suite.
@MainActor final class NativeScreenTests: XCTestCase {
    let workspace = "__BEANIEKIT_UI_FIXTURE_ROOT__"
    let question = "What is one small next milestone for BeanieKit Roundtable? Give three concrete steps and one acceptance test."
    let digest = "357c53fb659c5076de1d65ccb0b397446227b71a42be9d1603d46168015c9e4b"
    func text(_ item: XCUIElement) -> String { item.value as? String ?? item.label }
    func shot(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        image.name = name; image.lifetime = .keepAlways; add(image)
    }
    func testOneExplicitlyApprovedLocalQuestion() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-bk.roundtable.mode", "classic"]  // no "Reopen windows?" alert after an earlier crash
        app.launchEnvironment["BEANIEKIT_ROOT"] = workspace
        app.launch(); defer { app.terminate() }
        let field = app.textViews["Planning question"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.click(); field.typeKey("a", modifierFlags: .command); field.typeText(question)
        XCTAssertEqual(field.value as? String, question)
        app.buttons["local.open"].click()
        XCTAssertTrue(app.buttons["local.check"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["local.review"].isEnabled)
        app.buttons["local.check"].click()
        let policy = app.staticTexts["local.cloud"]
        let confirmed = NSPredicate(format: "label == %@ OR value == %@", "Server reports cloud disabled.", "Server reports cloud disabled.")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: confirmed, object: policy)], timeout: 20), .completed)
        func reveal(_ element: XCUIElement) {
            let content = app.scrollViews["local.contents"]
            for _ in 0..<12 {
                if element.exists && content.frame.contains(element.frame) && element.isHittable { break }
                content.scroll(byDeltaX: 0, deltaY: -150)
            }
            XCTAssertTrue(element.isHittable, app.debugDescription)
        }
        let picker = app.popUpButtons["local.model"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5), app.debugDescription)
        reveal(picker); picker.click(); app.menuItems["qwen2.5:3b"].click()
        XCTAssertTrue(app.buttons["local.review"].isEnabled)
        reveal(app.buttons["local.review"]); app.buttons["local.review"].click()
        let approve = app.buttons["local.approve"]
        XCTAssertTrue(approve.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(text(app.staticTexts["local.reviewQuestion"]), question)
        XCTAssertEqual(text(app.staticTexts["local.reviewModel"]), "Model: qwen2.5:3b\nDigest: " + digest)
        let limits = text(app.staticTexts["local.reviewLimits"])
        XCTAssertTrue(limits.contains("256") && limits.contains("2048") && limits.contains("60s"))
        shot(app, "Exact one-use local approval — Qwen2.5 3B")
        // Evidence uses XCTest's sandbox-owned attachments, never a permission grant.
        let claim = XCTAttachment(string: "One explicit approval; no retry.\n" + question)
        claim.name = "Single local trial authorization"; claim.lifetime = .keepAlways; add(claim)
        let started = Date()
        approve.click() // Exactly one click; no retry or fallback.
        let reply = app.staticTexts["local.reply"]
        XCTAssertTrue(reply.waitForExistence(timeout: 80), app.debugDescription)
        XCTAssertFalse(text(reply).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertFalse(app.staticTexts["local.limitReached"].exists, "A capped reply is not a successful planning answer")
        XCTAssertFalse(app.buttons["local.approve"].exists)
        let result: [String: Any] = ["question": question, "model": "qwen2.5:3b", "digest": digest,
            "reply": text(reply), "usage": text(app.staticTexts["local.replyUsage"]),
            "approvalToVisibleReplySeconds": Date().timeIntervalSince(started),
            "approvalClicks": 1, "replyPersistedByApp": false]
        let resultData = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        let resultAttachment = XCTAttachment(data: resultData, uniformTypeIdentifier: "public.json")
        resultAttachment.name = "approved-local-result.json"; resultAttachment.lifetime = .keepAlways; add(resultAttachment)
        app.scrollViews["local.contents"].scroll(byDeltaX: 0, deltaY: -600)
        shot(app, "Actual local Qwen2.5 planning reply — temporary result")
        app.buttons["local.close"].click()
        XCTAssertEqual(field.value as? String, question)
        app.buttons["local.open"].click()
        XCTAssertTrue(app.buttons["local.check"].waitForExistence(timeout: 5))
        XCTAssertEqual(text(app.staticTexts["local.ollama"]), "Not checked")
        XCTAssertFalse(app.buttons["local.approve"].exists)
        XCTAssertFalse(app.staticTexts["local.reply"].exists)
        shot(app, "Reopened after real local trial — no approval or reply restored")
        app.buttons["local.close"].click()
    }
}
