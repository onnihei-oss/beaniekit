import XCTest

@MainActor final class UIWorkerPreviewTests: XCTestCase {
    // Skip macOS window restore, so a crash in an earlier run cannot show a "Reopen windows?" alert over the app.
    let app: XCUIApplication = { let a = XCUIApplication(bundleIdentifier: "local.beaniekit.ui-worker-preview-acceptance"); a.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-bk.roundtable.mode", "classic"]; return a }()
    let candidate = "__UI_WORKER_CANDIDATE__"
    override func setUpWithError() throws { continueAfterFailure = false; app.launch(); XCTAssertTrue(app.staticTexts["worker.previewHeadline"].waitForExistence(timeout: 10)) }
    override func tearDownWithError() throws { app.terminate() }
    func shot(_ name: String) { let item = XCTAttachment(screenshot: app.windows.firstMatch.screenshot()); item.name = name; item.lifetime = .keepAlways; add(item) }
    func testCompiledStandaloneCandidateWithButlerAndKeyboard() throws {
        let raw = try Data(contentsOf: URL(fileURLWithPath: candidate).appendingPathComponent("manifest.json"))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: raw) as? [String: Any]), style = try XCTUnwrap(object["style"] as? [String: Any]), headline = try XCTUnwrap(style["headline"] as? String)
        XCTAssertEqual(app.staticTexts["worker.previewHeadline"].value as? String ?? app.staticTexts["worker.previewHeadline"].label, headline)
        XCTAssertGreaterThanOrEqual(app.images.matching(NSPredicate(format: "label == %@", "Harri candidate portrait")).count, 1)
        shot("Compiled standalone UI + Butler candidate — actual worker binary")
        let window = app.windows.firstMatch
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
        corner.press(forDuration: 0.2, thenDragTo: corner.withOffset(CGVector(dx: 240, dy: 140)))
        let wide = window.frame
        shot("Compiled standalone candidate — wide layout")
        let resized = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -2, dy: -2))
        resized.press(forDuration: 0.2, thenDragTo: resized.withOffset(CGVector(dx: -440, dy: -300)))
        XCTAssertLessThan(window.frame.width, wide.width)
        XCTAssertTrue(window.frame.contains(app.buttons["worker.previewHelp"].frame))
        XCTAssertTrue(app.buttons["worker.previewHelp"].isHittable)
        shot("Compiled standalone candidate — compact layout")
        let question = app.textViews["worker.previewQuestion"]
        for _ in 0..<8 {
            if question.isHittable { break }
            app.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -180)
        }
        question.click(); question.typeKey("a", modifierFlags: .command); question.typeText("Plan a clearer BeanieKit workshop.")
        for _ in 0..<8 {
            if app.buttons["worker.previewReview"].isHittable { break }
            app.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -180)
        }
        app.buttons["worker.previewReview"].click(); XCTAssertTrue(app.buttons["worker.previewCloseSample"].waitForExistence(timeout: 5))
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: []); XCTAssertFalse(app.buttons["worker.previewCloseSample"].exists)
        app.buttons["worker.previewHelp"].click(); XCTAssertTrue(app.staticTexts["worker.previewHelpText"].exists)
        if let version=object["version"] as? Int, [2,3,4,5,6].contains(version) {
            app.scrollViews.firstMatch.scroll(byDeltaX:0,deltaY:1800)
            let portrait=app.images["worker.previewHeroButler"]
            XCTAssertTrue(portrait.exists);XCTAssertTrue((portrait.value as? String ?? "").contains("Complete character artwork"))
            XCTAssertTrue(app.buttons["worker.previewWave"].isHittable);app.buttons["worker.previewWave"].click();Thread.sleep(forTimeInterval:0.35)
            shot("Animated standalone candidate — actual matching-arm greeting")
            app.buttons["worker.previewScratch"].click();Thread.sleep(forTimeInterval:0.45)
            shot("Animated standalone candidate — actual beard scratch")
            app.checkBoxes["worker.previewMotion"].click();XCTAssertFalse(app.buttons["worker.previewWave"].isEnabled);XCTAssertFalse(app.buttons["worker.previewScratch"].isEnabled)
            let still=portrait.screenshot().pngRepresentation;Thread.sleep(forTimeInterval:0.35);XCTAssertEqual(still,portrait.screenshot().pngRepresentation)
            app.popUpButtons["worker.previewExpression"].click();app.menuItems["Thinking"].click()
            XCTAssertNotEqual(still,portrait.screenshot().pngRepresentation)
            shot("Animated standalone candidate — motion off, distinct still face")
        }
        app.checkBoxes["worker.previewAvatar"].click(); XCTAssertTrue(app.buttons["worker.previewHelp"].isHittable)
        shot("Standalone compiled candidate — hidden avatar keeps help")
        app.typeKey("q", modifierFlags: .command); XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
    }
}
