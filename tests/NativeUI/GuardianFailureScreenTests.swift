import XCTest

@MainActor final class GuardianFailureScreenTests: XCTestCase {
    // Skip macOS window restore, so a crash in an earlier run cannot show a "Reopen windows?" alert over the app.
    let app: XCUIApplication = { let a = XCUIApplication(bundleIdentifier: "local.beaniekit.guardian-failure-acceptance"); a.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-bk.roundtable.mode", "classic"]; return a }()
    let workspace = "__BEANIEKIT_UI_FIXTURE_ROOT__"
    let samples = "__GUARDIAN_PLAN_SAMPLES__"
    let healthyID = "__GUARDIAN_FAILURE_HEALTHY_ID__"
    let diskFullID = "__GUARDIAN_FAILURE_DISKFULL_ID__"
    let interruptedID = "__GUARDIAN_FAILURE_INTERRUPTED_ID__"
    override func setUpWithError() throws {
        continueAfterFailure = false; app.launchEnvironment["BEANIEKIT_ROOT"] = workspace; app.launch()
        XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10)); openPlans()
    }
    override func tearDownWithError() throws { app.terminate() }
    func openPlans() {
        app.activate()
        let navigation=app.buttons["bk.rail.guardian"];XCTAssertTrue(navigation.waitForExistence(timeout:10));navigation.click()
        let mode=app.buttons["guardian.tab.archive"];XCTAssertTrue(mode.waitForExistence(timeout:10),app.debugDescription);mode.click()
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
        XCTAssertFalse(app.buttons["restores.approve"].exists);XCTAssertFalse(app.buttons["copies.approve"].exists)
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
    func copyReview() {
        let button=app.buttons["copies.review"];reveal(button);XCTAssertTrue(button.isEnabled);button.click()
        XCTAssertTrue(app.buttons["copies.approve"].waitForExistence(timeout:5))
    }
    func partialSize(_ folder:String,_ prefix:String)->Int? {
        let target=URL(fileURLWithPath:samples).appendingPathComponent(folder)
        guard let paths=try? FileManager.default.contentsOfDirectory(at:target,includingPropertiesForKeys:nil),let batch=paths.first(where:{$0.lastPathComponent.hasPrefix(prefix)}) else{return nil}
        return try? batch.appendingPathComponent("nested/capture-0.mp4").resourceValues(forKeys:[.fileSizeKey]).fileSize
    }
    func test01MaximumBatchCopyRestoreAndQuitReopen() {
        openSaved(healthyID);let snapshot=text("plans.hash")
        copyReview();shot("64 MiB exact copy review");app.buttons["copies.cancelApproval"].click()
        XCTAssertFalse(app.staticTexts["copies.state"].exists)
        copyReview();app.buttons["copies.approve"].click();contains("copies.state","verified");contains("copies.evidence","4 file hashes")
        quitReopen();openSaved(healthyID);contains("copies.state","verified");XCTAssertEqual(text("plans.hash"),snapshot)
        prepare("Healthy");shot("64 MiB exact restore review");app.buttons["restores.approve"].click()
        contains("restores.state","verified");contains("restores.evidence","4 restored file hashes")
        quitReopen();openSaved(healthyID);contains("restores.state","verified");XCTAssertEqual(text("plans.hash"),snapshot)
        reveal(app.groups["restores.result"]);shot("Maximum batch verified and reopened without approval")
    }
    func test02DiskFullAfterRealPrefixKeepsFailedCopyAcrossQuitReopen() {
        openSaved(diskFullID);copyReview();app.buttons["copies.approve"].click()
        contains("copies.state","failed");contains("copies.issue","ran out of space")
        XCTAssertEqual(partialSize("Disk full copy target","BeanieKit-copy-"),65536)
        reveal(app.groups["copies.result"]);shot("Injected disk full after real partial write")
        quitReopen();openSaved(diskFullID);contains("copies.state","failed");contains("copies.issue","ran out of space")
        XCTAssertEqual(partialSize("Disk full copy target","BeanieKit-copy-"),65536)
        XCTAssertFalse(app.buttons["copies.review"].isEnabled)
    }
    func test03QuitAfterRealRestorePrefixNeverResumesOrRepairs() {
        openSaved(interruptedID);prepare("Interrupted");app.buttons["restores.approve"].click();contains("restores.state","running")
        let ready=XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in self.partialSize("Interrupted recovery target","BeanieKit-restore-")==65536 },object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:10),.completed,"Never reached actual partial bytes")
        quitReopen();openSaved(interruptedID);contains("restores.state","interrupted")
        XCTAssertEqual(partialSize("Interrupted recovery target","BeanieKit-restore-"),65536)
        verifyExisting();contains("restores.state","failed");contains("restores.issue","incompleteEvidence")
        reveal(app.groups["restores.result"]);shot("Real partial restore retained after Quit and read-only check")
        quitReopen();openSaved(interruptedID);contains("restores.state","failed")
        XCTAssertEqual(partialSize("Interrupted recovery target","BeanieKit-restore-"),65536)
    }
}
