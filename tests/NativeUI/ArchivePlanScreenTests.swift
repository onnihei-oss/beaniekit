import XCTest

@MainActor final class ArchivePlanScreenTests: XCTestCase {
    // Skip macOS window restore, so a crash in an earlier run cannot show a "Reopen windows?" alert over the app.
    let app: XCUIApplication = { let a = XCUIApplication(bundleIdentifier: "local.beaniekit.guardian-plan-acceptance"); a.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-bk.roundtable.mode", "classic"]; return a }()
    let workspace = "__BEANIEKIT_UI_FIXTURE_ROOT__"
    let samples = "__GUARDIAN_PLAN_SAMPLES__"
    let changedID = "__GUARDIAN_CHANGED_PLAN_ID__"
    override func setUpWithError() throws {
        continueAfterFailure = false; app.launchEnvironment["BEANIEKIT_ROOT"] = workspace; app.launch()
        XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout: 10)); openPlans()
    }
    override func tearDownWithError() throws { app.terminate() }
    func openPlans() {
        app.buttons["bk.rail.guardian"].click()
        app.buttons["guardian.tab.archive"].click()
        XCTAssertTrue(app.buttons["plans.scan"].waitForExistence(timeout: 5))
    }
    func text(_ id: String) -> String { let element=app.staticTexts[id]; return element.value as? String ?? element.label }
    func contains(_ id: String, _ expected: String) {
        let wait=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value CONTAINS %@ OR label CONTAINS %@",expected,expected),object:app.staticTexts[id])
        XCTAssertEqual(XCTWaiter.wait(for:[wait],timeout:10),.completed,app.debugDescription)
    }
    func reveal(_ element: XCUIElement) {
        let scroll=app.scrollViews["plans.contents"]
        for _ in 0..<24 {
            if element.exists && element.isHittable && scroll.frame.contains(element.frame) { return }
            scroll.scroll(byDeltaX:0,deltaY:element.exists && element.frame.minY<scroll.frame.minY ? 200 : -200)
        }
        XCTAssertTrue(element.isHittable,app.debugDescription)
    }
    func type(_ id: String, _ value: String) {
        let field=app.textFields[id];reveal(field);field.click();field.typeKey("a",modifierFlags:.command);field.typeText(value)
    }
    func scan(_ folder: String) {
        type("plans.source", samples+"/"+folder);type("plans.destination",samples+"/Archive target")
        let button=app.buttons["plans.scan"];reveal(button);XCTAssertTrue(button.isEnabled);button.click()
        XCTAssertTrue(app.buttons["plans.reviewSave"].waitForExistence(timeout:10),app.debugDescription)
    }
    func recheck() {
        let button=app.buttons["plans.recheck"];reveal(button);button.click()
        XCTAssertTrue(app.buttons["plans.confirmCheck"].waitForExistence(timeout:5));app.buttons["plans.confirmCheck"].click()
    }
    func quitReopen() {
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10))
        app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10));openPlans()
    }
    func openSaved(_ id: String) {
        let history=app.buttons["plans.history"];reveal(history);history.click()
        let open=app.buttons["plans.open.\(id)"];XCTAssertTrue(open.waitForExistence(timeout:5));open.click()
    }
    func shot(_ name: String) { let item=XCTAttachment(screenshot:app.windows.firstMatch.screenshot());item.name=name;item.lifetime = .keepAlways;add(item);print("ARCHIVE PLAN EVIDENCE [\(name)]\n\(app.debugDescription)") }
    func test01ScanReviewSaveQuitReopenAndExplicitMatchingCheck() throws {
        scan("Capture samples");contains("plans.summary","2 candidates");contains("plans.clockNote","SAMPLE TIMELINE")
        let hash=text("plans.hash")
        let save=app.buttons["plans.reviewSave"];reveal(save);save.click()
        XCTAssertTrue(app.buttons["plans.confirmSave"].waitForExistence(timeout:5));shot("Read-only preview save grants no execution")
        app.buttons["plans.confirmSave"].click();contains("plans.message","saved locally")
        let id=try XCTUnwrap(text("plans.identity").split(separator:" ").last).description
        XCTAssertFalse(app.buttons["guardian.approve"].exists)
        quitReopen();XCTAssertFalse(app.staticTexts["plans.identity"].exists)
        openSaved(id);XCTAssertEqual(text("plans.hash"),hash);contains("plans.checkStatus","Not rechecked")
        contains("plans.summary","2 candidates");shot("Saved capture plan opens without rescanning or approval")
        recheck();contains("plans.checkStatus","matches")
        XCTAssertEqual(text("plans.hash"),hash)
        let zero=app.staticTexts["plans.noRemoval"];reveal(zero);XCTAssertTrue((zero.value as? String ?? zero.label).contains("removal-eligible bytes: 0"))
        quitReopen();openSaved(id);contains("plans.checkStatus","matches");XCTAssertEqual(text("plans.hash"),hash)
    }
    func test02StaleSavedPlanDetectsChangedSourceAndKeepsOriginalAfterReopen() {
        openSaved(changedID);let hash=text("plans.hash")
        contains("plans.checkStatus","Not rechecked")
        recheck();contains("plans.checkStatus","changed");XCTAssertEqual(text("plans.hash"),hash)
        let check=app.staticTexts["plans.checkStatus"];reveal(check);shot("Changed source blocks reliance on saved snapshot")
        quitReopen();openSaved(changedID);contains("plans.checkStatus","changed");XCTAssertEqual(text("plans.hash"),hash)
        XCTAssertFalse(app.buttons["guardian.approve"].exists)
    }
    func test03DownloadsProtectionAndCancelledSaveNeverPersistDraft() {
        let kind=app.popUpButtons["plans.kind"];reveal(kind);kind.click();app.menuItems["Downloads · installers and archives"].click()
        scan("Downloads samples");contains("plans.summary","2 candidates")
        let document=app.groups["plans.entry.document.pdf"];reveal(document);shot("Downloads preview protects originals and shows installer candidates")
        let save=app.buttons["plans.reviewSave"];reveal(save);save.click()
        XCTAssertTrue(app.buttons["plans.confirmSave"].waitForExistence(timeout:5));app.buttons["plans.cancelSave"].click()
        quitReopen();XCTAssertFalse(app.staticTexts["plans.identity"].exists)
        XCTAssertFalse(app.buttons["plans.confirmSave"].exists)
    }
}
