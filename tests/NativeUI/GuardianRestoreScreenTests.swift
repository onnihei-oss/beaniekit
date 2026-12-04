import XCTest

@MainActor final class GuardianRestoreScreenTests: XCTestCase {
    // Skip macOS window restore, so a crash in an earlier run cannot show a "Reopen windows?" alert over the app.
    let app: XCUIApplication = { let a = XCUIApplication(bundleIdentifier: "local.beaniekit.guardian-restore-acceptance"); a.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-bk.roundtable.mode", "classic"]; return a }()
    let workspace = "__BEANIEKIT_UI_FIXTURE_ROOT__"
    let samples = "__GUARDIAN_PLAN_SAMPLES__"
    let healthyID = "__GUARDIAN_RESTORE_HEALTHY_ID__"
    let damagedID = "__GUARDIAN_RESTORE_DAMAGED_ID__"
    let interruptedID = "__GUARDIAN_RESTORE_INTERRUPTED_ID__"
    override func setUpWithError() throws {
        continueAfterFailure = false; app.launchEnvironment["BEANIEKIT_ROOT"] = workspace; app.launch()
        XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10)); openPlans()
        XCTAssertFalse(FileManager.default.fileExists(atPath:samples+"/Capture samples"))
    }
    override func tearDownWithError() throws { app.terminate() }
    func openPlans() {
        app.buttons["bk.rail.guardian"].click();app.buttons["guardian.tab.archive"].click()
        XCTAssertTrue(app.buttons["plans.scan"].waitForExistence(timeout:5))
    }
    func text(_ id:String)->String {let element=app.staticTexts[id];return element.value as? String ?? element.label}
    func contains(_ id:String,_ expected:String) {
        let wait=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value CONTAINS %@ OR label CONTAINS %@",expected,expected),object:app.staticTexts[id])
        XCTAssertEqual(XCTWaiter.wait(for:[wait],timeout:15),.completed,app.debugDescription)
    }
    func reveal(_ element:XCUIElement) {
        let scroll=app.scrollViews["plans.contents"]
        for _ in 0..<28 {
            if element.exists && element.isHittable && scroll.frame.contains(element.frame) {return}
            scroll.scroll(byDeltaX:0,deltaY:element.exists && element.frame.minY<scroll.frame.minY ? 240 : -240)
        }
        XCTAssertTrue(element.isHittable,app.debugDescription)
    }
    func openSaved(_ id:String) {
        let history=app.buttons["plans.history"];reveal(history);history.click()
        let open=app.buttons["plans.open.\(id)"];XCTAssertTrue(open.waitForExistence(timeout:5));open.click()
    }
    func quitReopen() {
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10))
        app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10));openPlans()
        XCTAssertFalse(app.buttons["restores.approve"].exists)
    }
    func prepare(_ label:String) {
        let field=app.textFields["restores.target"];reveal(field);field.click();field.typeKey("a",modifierFlags:.command);field.typeText(samples+"/"+label+" recovery target")
        let button=app.buttons["restores.prepare"];reveal(button);XCTAssertTrue(button.isEnabled);button.click()
        XCTAssertTrue(app.buttons["restores.approve"].waitForExistence(timeout:10),app.debugDescription)
    }
    func verifyExisting() {
        let button=app.buttons["restores.verify"];reveal(button);button.click()
        XCTAssertTrue(app.buttons["restores.confirmVerify"].waitForExistence(timeout:5));app.buttons["restores.confirmVerify"].click()
    }
    func shot(_ name:String) {let attachment=XCTAttachment(screenshot:app.windows.firstMatch.screenshot());attachment.name=name;attachment.lifetime = .keepAlways;add(attachment);print("GUARDIAN RESTORE EVIDENCE [\(name)]\n\(app.debugDescription)")}
    func test01CancelFreshApprovalRestoreWithoutOriginalsAndQuitReopen() throws {
        openSaved(healthyID);let snapshot=text("plans.hash")
        prepare("Healthy");XCTAssertTrue(text("restores.approvalTarget").contains("BeanieKit-restore-"));shot("Exact restore review without original access")
        app.buttons["restores.cancelApproval"].click();XCTAssertFalse(app.staticTexts["restores.state"].exists)
        quitReopen();openSaved(healthyID);XCTAssertFalse(app.staticTexts["restores.state"].exists)
        prepare("Healthy");app.buttons["restores.approve"].click();contains("restores.state","verified");contains("restores.evidence","2 restored file hashes")
        reveal(app.groups["restores.result"]);shot("Recovered from local copy with originals unavailable")
        XCTAssertFalse(app.buttons["restores.prepare"].isEnabled)
        quitReopen();openSaved(healthyID);contains("restores.state","verified");XCTAssertEqual(text("plans.hash"),snapshot)
        reveal(app.groups["restores.result"]);shot("Verified restore saved and reopened without approval or restart")
        XCTAssertFalse(app.buttons["restores.approve"].exists)
    }
    func test02DamagedRestoredBytesFailReadOnlyVerificationAndStayFailedAfterReopen() throws {
        openSaved(damagedID);contains("restores.state","restored");verifyExisting()
        contains("restores.state","failed");contains("restores.issue","checksumMismatch")
        reveal(app.groups["restores.result"]);shot("Damaged recovery fails verification without repair")
        quitReopen();openSaved(damagedID);contains("restores.state","failed");contains("restores.issue","checksumMismatch")
        XCTAssertFalse(app.buttons["restores.approve"].exists)
    }
    func test03QuitDuringRestoreNeverResumesAndExistingCheckWritesNothing() throws {
        openSaved(interruptedID);prepare("Interrupted");app.buttons["restores.approve"].click();contains("restores.state","running")
        quitReopen();openSaved(interruptedID);contains("restores.state","interrupted")
        verifyExisting();contains("restores.state","failed")
        reveal(app.groups["restores.result"]);shot("Interrupted restore remains incomplete after explicit read-only check")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:samples+"/Interrupted recovery target"),[])
        quitReopen();openSaved(interruptedID);contains("restores.state","failed")
        XCTAssertFalse(app.buttons["restores.approve"].exists)
    }
}
