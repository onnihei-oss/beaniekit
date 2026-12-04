import XCTest

@MainActor final class GuardianLabScreenTests: XCTestCase {
    // Skip macOS window restore, so a crash in an earlier run cannot show a "Reopen windows?" alert over the app.
    let app: XCUIApplication = { let a = XCUIApplication(bundleIdentifier: "local.beaniekit.guardian-acceptance"); a.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-bk.roundtable.mode", "classic"]; return a }()
    var workspace: String { name.contains("test03") ? "__BEANIEKIT_GUARDIAN_INTERRUPTION_ROOT__" : "__BEANIEKIT_UI_FIXTURE_ROOT__" }
    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchEnvironment["BEANIEKIT_ROOT"] = workspace
        app.launchArguments += ["-bk.guardianDeveloperTools", "YES"]  // Settings › Developer switch
        app.launch()
        XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout: 10))
        guardian()
    }
    override func tearDownWithError() throws { app.terminate() }
    func guardian() { app.buttons["bk.rail.guardian"].click(); app.buttons["guardian.tab.lab"].click(); XCTAssertTrue(app.buttons["guardian.prepare"].waitForExistence(timeout: 5)) }
    func text(_ id: String) -> String { let value = app.staticTexts[id]; return value.value as? String ?? value.label }
    func contains(_ id: String, _ expected: String, timeout: TimeInterval = 10) {
        let wait = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", expected, expected), object: app.staticTexts[id])
        XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: timeout), .completed, app.debugDescription)
    }
    func reveal(_ element: XCUIElement) {
        let scroll = app.scrollViews["guardian.contents"]
        for _ in 0..<12 { if element.exists && element.isHittable && scroll.frame.contains(element.frame) { break }; scroll.scroll(byDeltaX: 0, deltaY: -180) }
        XCTAssertTrue(element.isHittable, app.debugDescription)
    }
    func prepare(damaged: Bool = false) {
        if damaged { app.popUpButtons["guardian.scenario"].click(); app.menuItems["Deliberately damaged archive"].click() }
        XCTAssertTrue(app.buttons["guardian.prepare"].isEnabled, app.debugDescription)
        app.buttons["guardian.prepare"].click(); XCTAssertTrue(app.buttons["guardian.review"].waitForExistence(timeout: 10), app.debugDescription)
    }
    func approve() { reveal(app.buttons["guardian.review"]); app.buttons["guardian.review"].click(); XCTAssertTrue(app.buttons["guardian.approve"].waitForExistence(timeout: 5)); app.buttons["guardian.approve"].click() }
    func shot(_ name: String) { let item = XCTAttachment(screenshot: app.windows.firstMatch.screenshot()); item.name = name; item.lifetime = .keepAlways; add(item); print("GUARDIAN EVIDENCE [\(name)]\n\(app.debugDescription)") }
    func test01HelpExactApprovalHealthyRestoreOwnerReviewAndQuitReopen() throws {
        app.buttons["butler.help"].click(); app.buttons["butler.show.reviewSample"].click()
        XCTAssertTrue(app.buttons["guardian.prepare"].exists); XCTAssertFalse(app.buttons["guardian.approve"].exists)
        app.buttons["butler.help"].click()
        prepare(); app.buttons["guardian.review"].click()
        XCTAssertTrue(app.buttons["guardian.approve"].waitForExistence(timeout: 5))
        shot("Exact local sample approval — originals retained")
        app.buttons["Cancel"].click()
        app.typeKey("q", modifierFlags: .command); XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        app.launch(); XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout: 10)); guardian()
        contains("guardian.status", "awaitingApproval"); XCTAssertFalse(app.buttons["guardian.approve"].exists)
        approve(); contains("guardian.status", "restoreVerified")
        XCTAssertTrue(text("guardian.status").contains("owner review pending"))
        let accept = app.buttons["guardian.accept"]; reveal(accept); shot("Verified restore with owner review pending"); accept.click()
        contains("guardian.status", "owner review accepted")
        app.typeKey("q", modifierFlags: .command); XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        app.launch(); XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout: 10)); guardian()
        contains("guardian.status", "owner review accepted"); XCTAssertFalse(app.buttons["guardian.approve"].exists)
        let zero=app.staticTexts["guardian.zeroRemoval"]; reveal(zero); XCTAssertTrue((zero.value as? String ?? zero.label).contains("reclaimed bytes: 0"))
        app.buttons["guardian.tab.archive"].click()
        XCTAssertTrue(app.buttons["Scan selected folder (read only)"].waitForExistence(timeout: 5)); XCTAssertFalse(app.buttons["Scan selected folder (read only)"].isEnabled)
    }
    func test02DamagedArchiveReportsActualFailureInButlerAndWorkshop() {
        prepare(damaged: true); approve(); contains("guardian.status", "failed"); contains("guardian.issue", "checksumMismatch")
        XCTAssertFalse(app.buttons["guardian.accept"].exists); contains("butler.status", "failed")
        shot("Checksum failure preserves originals and blocks owner acceptance")
        app.buttons["butler.help"].click(); app.buttons["butler.show.diagnostics"].click()
        contains("workshop.issue", "checksumMismatch"); shot("Workshop linked to the same failed sample job")
        app.buttons["workshop.guardian"].click(); contains("guardian.issue", "checksumMismatch")
    }
    func test03CancelThenReopenAndReconcileDoesNotRetryCopy() throws {
        XCTAssertTrue(FileManager.default.fileExists(atPath: URL(fileURLWithPath: workspace).appendingPathComponent("ui-copy-delay").path))
        let samples=URL(fileURLWithPath: workspace).appendingPathComponent("local-data/guardian-fixtures")
        let before=Set((try? FileManager.default.contentsOfDirectory(atPath: samples.path)) ?? [])
        prepare()
        let newIDs=Set(try FileManager.default.contentsOfDirectory(atPath: samples.path)).subtracting(before)
        XCTAssertEqual(newIDs.count,1)
        let interrupted=try XCTUnwrap(newIDs.first)
        let exactJob=samples.appendingPathComponent(interrupted)
        let archive=exactJob.appendingPathComponent("archive"), recovery=exactJob.appendingPathComponent("recovery")
        approve(); contains("guardian.status", "running")
        app.typeKey("q", modifierFlags: .command); XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        app.launch(); XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout: 10)); guardian()
        contains("guardian.status", "interrupted"); XCTAssertFalse(app.buttons["guardian.approve"].exists)
        let reconcile=app.buttons["guardian.reconcile"]; reveal(reconcile); reconcile.click()
        contains("guardian.issue", "did not prove a complete restore")
        contains("guardian.status", "unknown"); shot("Interrupted copy stays unknown after read-only reconciliation")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: archive.path).isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: recovery.path).isEmpty)
    }
}
