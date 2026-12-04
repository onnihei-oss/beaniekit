import XCTest

@MainActor final class GuardianCopyScreenTests: XCTestCase {
    // Skip macOS window restore, so a crash in an earlier run cannot show a "Reopen windows?" alert over the app.
    let app: XCUIApplication = { let a = XCUIApplication(bundleIdentifier: "local.beaniekit.guardian-copy-acceptance"); a.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-bk.roundtable.mode", "classic"]; return a }()
    let workspace = "__BEANIEKIT_UI_FIXTURE_ROOT__"
    let samples = "__GUARDIAN_PLAN_SAMPLES__"
    let healthyID = "__GUARDIAN_COPY_HEALTHY_ID__"
    let changedID = "__GUARDIAN_COPY_CHANGED_ID__"
    let interruptedID = "__GUARDIAN_COPY_INTERRUPTED_ID__"
    override func setUpWithError() throws {
        continueAfterFailure = false; app.launchEnvironment["BEANIEKIT_ROOT"] = workspace; app.launch()
        XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout: 10)); openPlans()
    }
    override func tearDownWithError() throws { app.terminate() }
    func openPlans() {
        app.buttons["bk.rail.guardian"].click(); app.buttons["guardian.tab.archive"].click()
        XCTAssertTrue(app.buttons["plans.scan"].waitForExistence(timeout: 5))
    }
    func text(_ id: String) -> String { let element=app.staticTexts[id]; return element.value as? String ?? element.label }
    func contains(_ id: String, _ expected: String) {
        let wait=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value CONTAINS %@ OR label CONTAINS %@",expected,expected),object:app.staticTexts[id])
        XCTAssertEqual(XCTWaiter.wait(for:[wait],timeout:15),.completed,app.debugDescription)
    }
    func reveal(_ element: XCUIElement) {
        let scroll=app.scrollViews["plans.contents"]
        for _ in 0..<22 {
            if element.exists && element.isHittable && scroll.frame.contains(element.frame) { return }
            scroll.scroll(byDeltaX:0,deltaY:element.exists && element.frame.minY<scroll.frame.minY ? 240 : -240)
        }
        XCTAssertTrue(element.isHittable,app.debugDescription)
    }
    func quitReopen() {
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10))
        app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10));openPlans()
        XCTAssertFalse(app.buttons["copies.approve"].exists)
    }
    func openSaved(_ id: String) {
        let history=app.buttons["plans.history"];reveal(history);history.click()
        let open=app.buttons["plans.open.\(id)"];XCTAssertTrue(open.waitForExistence(timeout:5));open.click()
    }
    func review() {
        let review=app.buttons["copies.review"];reveal(review);XCTAssertTrue(review.isEnabled);review.click()
        XCTAssertTrue(app.buttons["copies.approve"].waitForExistence(timeout:5))
    }
    func shot(_ name: String) { let item=XCTAttachment(screenshot:app.windows.firstMatch.screenshot());item.name=name;item.lifetime = .keepAlways;add(item);print("GUARDIAN COPY EVIDENCE [\(name)]\n\(app.debugDescription)") }
    func test01ApprovalCancelThenCopyVerifyAndNormalQuitReopen() {
        openSaved(healthyID); let snapshot=text("plans.hash")
        review();XCTAssertTrue(text("copies.approvalDestination").contains("BeanieKit-copy-"));shot("Exact one-use local copy approval")
        app.buttons["copies.cancelApproval"].click();XCTAssertFalse(app.staticTexts["copies.state"].exists)
        quitReopen();openSaved(healthyID);XCTAssertFalse(app.staticTexts["copies.state"].exists)
        XCTAssertEqual(text("plans.hash"),snapshot)
        review();app.buttons["copies.approve"].click();contains("copies.state","verified")
        let state=app.staticTexts["copies.state"];reveal(state);contains("copies.evidence","2 file hashes");shot("Local source and copy SHA256 verified")
        let reviewButton=app.buttons["copies.review"];XCTAssertFalse(reviewButton.isEnabled)
        quitReopen();openSaved(healthyID);contains("copies.state","verified");XCTAssertEqual(text("plans.hash"),snapshot)
        reveal(app.staticTexts["copies.state"]);shot("Verified local copy reopened without approval or restart")
        XCTAssertFalse(app.buttons["copies.approve"].exists)
    }
    func test02ChangedSourceStopsBeforeCopyAndFailureSurvivesReopen() throws {
        openSaved(changedID);let snapshot=text("plans.hash")
        review();app.buttons["copies.approve"].click();contains("copies.state","failed");contains("copies.issue","changedPlan")
        reveal(app.staticTexts["copies.state"]);shot("Changed saved source stops the approved attempt")
        quitReopen();openSaved(changedID);contains("copies.state","failed");XCTAssertEqual(text("plans.hash"),snapshot)
        let target=URL(fileURLWithPath:samples).appendingPathComponent("Changed copy target")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:target.path),[])
    }
    func test03QuitDuringCopyReopensInterruptedAndVerifyNeverRetries() throws {
        openSaved(interruptedID);review();app.buttons["copies.approve"].click();contains("copies.state","running")
        quitReopen();openSaved(interruptedID);contains("copies.state","interrupted")
        let verify=app.buttons["copies.verify"];reveal(verify);verify.click()
        XCTAssertTrue(app.buttons["copies.confirmVerify"].waitForExistence(timeout:5));app.buttons["copies.confirmVerify"].click()
        contains("copies.state","failed");reveal(app.staticTexts["copies.state"]);shot("Interrupted copy check creates no new files")
        let target=URL(fileURLWithPath:samples).appendingPathComponent("Interrupted copy target")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:target.path),[])
        quitReopen();openSaved(interruptedID);contains("copies.state","failed")
        XCTAssertFalse(app.buttons["copies.approve"].exists)
    }
}
