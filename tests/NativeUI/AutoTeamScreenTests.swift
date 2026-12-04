import XCTest

@MainActor final class AutoTeamScreenTests: XCTestCase {
    // Skip macOS window restore, so a crash in an earlier run cannot show a "Reopen windows?" alert over the app.
    let app: XCUIApplication = { let a = XCUIApplication(); a.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-bk.roundtable.mode", "classic"]; return a }()
    let workspace = "__BEANIEKIT_UI_FIXTURE_ROOT__"
    var fixtureTitle: String { name.contains("test01") ? "UI fixture — local auto team" : "UI fixture — auto team" }
    override func setUpWithError() throws {
        continueAfterFailure = false; app.launchEnvironment["BEANIEKIT_ROOT"] = workspace; app.launch()
        XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 10))
        openFixture()
    }
    override func tearDownWithError() throws { app.terminate() }
    func openFixture() {
        let scroll = app.scrollViews["session.history"]
        func openList() {
            let button = app.buttons["Open saved…"]
            XCTAssertTrue(button.waitForExistence(timeout: 20))
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: button)
            XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: 20), .completed)
            button.click()
        }
        for attempt in 0..<3 { openList(); if scroll.waitForExistence(timeout: attempt == 2 ? 10 : 6) { break } }
        XCTAssertTrue(scroll.waitForExistence(timeout: 10))
        let label = "Open " + fixtureTitle
        let open = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", label, label + " and discard edits")).firstMatch
        XCTAssertTrue(scroll.buttons.firstMatch.waitForExistence(timeout: 10))
        func visible() -> Bool { open.exists && open.isHittable && scroll.frame.contains(open.frame) }
        // The last row can sit partly under the sheet's own buttons even at the end of the list; hittable is then enough.
        func reachable() -> Bool { visible() || (open.exists && open.isHittable && open.frame.midY < scroll.frame.maxY + 30) }
        for _ in 0..<40 where !visible() { scroll.scroll(byDeltaX: 0, deltaY: -150) }
        for _ in 0..<80 where !reachable() { scroll.scroll(byDeltaX: 0, deltaY: 150) }
        XCTAssertTrue(reachable(), app.debugDescription); open.click()
        XCTAssertTrue(app.buttons["team.open"].waitForExistence(timeout: 10))
    }
    func openBuilder(check: Bool = true) {
        let open = app.buttons["team.open"], content = app.scrollViews["roundtable.contents"]
        for _ in 0..<20 {
            if open.exists && open.isHittable && content.frame.contains(open.frame) { break }
            content.scroll(byDeltaX:0,deltaY:-180)
        }
        XCTAssertTrue(open.isHittable && content.frame.contains(open.frame),app.debugDescription)
        shot("Regular Roundtable — visible team builder launch control")
        tap(open); XCTAssertTrue(app.buttons["team.check"].waitForExistence(timeout: 5),app.debugDescription)
        if check { tap(app.buttons["team.check"]); XCTAssertTrue(app.staticTexts["team.catalogNote"].waitForExistence(timeout: 5)) }
    }
    func reveal(_ element: XCUIElement) {
        let scroll = app.scrollViews["team.contents"]
        for _ in 0..<20 { if element.exists && scroll.frame.contains(element.frame) && element.isHittable { break }; scroll.scroll(byDeltaX: 0, deltaY: -160) }
        XCTAssertTrue(element.isHittable, app.debugDescription)
    }
    /// Waits until the element exists and is hittable (not under the dock or still animating in), then clicks it.
    func tap(_ item: XCUIElement, timeout: TimeInterval = 20) {
        XCTAssertTrue(item.waitForExistence(timeout: timeout), app.debugDescription)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: item)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: timeout), .completed, "not hittable: \(item)")
        item.click()
    }
    func text(_ element: XCUIElement) -> String { element.value as? String ?? element.label }
    func shot(_ name: String) {
        let item = XCTAttachment(screenshot: app.windows.firstMatch.screenshot()); item.name = name; item.lifetime = .keepAlways; add(item)
        print("AUTO TEAM FIXTURE EVIDENCE [\(name)]\n\(app.debugDescription)")
    }
    func choose(_ picker: XCUIElement, prefix: String) {
        reveal(picker); picker.click()
        let option = app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@ OR label BEGINSWITH %@", prefix, prefix)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5), app.debugDescription); option.click()
    }
    func test00CodexOnlyDifferentModelsCustomizeSaveCancelAndReopenWithoutApproval() throws {
        openBuilder()
        tap(app.buttons["team.auto"])
        XCTAssertEqual(text(app.staticTexts["team.summary"]), "3 participants · 3 distinct requested models · 8 planned turns")
        for index in 0..<3 { XCTAssertTrue(text(app.staticTexts["team.member.\(index)"]).contains("gpt-fixture-\(index)")) }
        shot("Codex-only Auto team — three distinct requested models, eight planned turns")
        let discussion = app.checkBoxes["team.discussion"]
        XCTAssertEqual(discussion.value as? Int,1)
        discussion.click()
        XCTAssertEqual(text(app.staticTexts["team.summary"]),"3 participants · 3 distinct requested models · 5 planned turns")
        discussion.click()
        XCTAssertEqual(text(app.staticTexts["team.summary"]),"3 participants · 3 distinct requested models · 8 planned turns")
        tap(app.radioButtons["Customize team"])
        choose(app.popUpButtons["team.model.1"], prefix: "Claude · claude-sonnet-fixture-0")
        let focus = app.textFields["team.focus.1"]; reveal(focus); focus.click(); focus.typeKey("a", modifierFlags: .command); focus.typeText("Skeptical creative alternative")
        XCTAssertEqual(focus.value as? String, "Skeptical creative alternative")
        choose(app.popUpButtons["team.reviewer"], prefix: "1 · Codex")
        choose(app.popUpButtons["team.summarizer"], prefix: "2 · Claude")
        let database = URL(fileURLWithPath: workspace).appendingPathComponent("local-data/roundtable/sessions.sqlite")
        let before = try Data(contentsOf: database)
        tap(app.buttons["team.save"])
        let message = app.staticTexts["team.message"]
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "Team and session saved", "Team and session saved"), object: message)
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 10), .completed)
        XCTAssertNotEqual(try Data(contentsOf: database), before)
        tap(app.buttons["team.review"])
        XCTAssertTrue(app.buttons["team.approve"].waitForExistence(timeout: 10))
        XCTAssertTrue(text(app.staticTexts["team.reviewTurn.1"]).contains("claude-sonnet-fixture-0"))
        XCTAssertTrue(text(app.staticTexts["team.reviewTurn.6"]).contains("gpt-fixture-0"))
        XCTAssertTrue(text(app.staticTexts["team.reviewTurn.7"]).contains("claude-sonnet-fixture-0"))
        XCTAssertTrue(text(app.staticTexts["team.reviewSharing"]).contains("Peer discussion ON"))
        XCTAssertTrue(app.staticTexts["team.reviewSharing"].isHittable)
        shot("Customized mixed team exact approval — selected reviewer and summarizer")
        tap(app.buttons["team.cancelApproval"]); XCTAssertFalse(app.buttons["team.approve"].exists)
        tap(app.buttons["team.close"])
        XCTAssertFalse(runHeadingLabels().contains { $0.hasPrefix("team run · complete") }, "\(runHeadingLabels())")
        quitApp()
        app.launch(); XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 10)); openFixture(); openBuilder(check: false)
        XCTAssertFalse(app.buttons["team.review"].isEnabled); XCTAssertFalse(app.buttons["team.approve"].exists)
        XCTAssertEqual(app.textFields["team.focus.1"].value as? String, "Skeptical creative alternative")
        XCTAssertTrue(text(app.popUpButtons["team.model.1"]).contains("claude-sonnet-fixture-0"))
        shot("Saved custom team reopens without catalogue readiness or run approval")
        tap(app.buttons["team.close"])
    }
    /// Labels of static texts containing a slash (run headings read "… · 8/8 model turns"), lowercased. Panel titles are
    /// shown in capitals, and XCTest's label queries miss them (exact, [c], IN, BEGINSWITH and ENDSWITH all did), while a
    /// bare CONTAINS "/" finds them; so the heading is compared here, in the test.
    func runHeadingLabels() -> [String] {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "/")).allElementsBoundByIndex.map { $0.label.lowercased() }
    }
    func waitForRunHeading(timeout: TimeInterval = 10, _ match: (String) -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if runHeadingLabels().contains(where: { match($0) }) { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        } while Date() < deadline
        return false
    }
    /// ⌘Q. The fixture session is dirty after a team run, so the app asks to save it; Don't Save keeps the check that
    /// team results survive a quit on their own.
    func quitApp() {
        app.typeKey("q", modifierFlags: .command)
        let dontSave = app.buttons["quit.dontSave"]
        if dontSave.waitForExistence(timeout: 3) { dontSave.click() }
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10), app.debugDescription)
    }
    func test01LocalOnlyReuseIsHonestAndApprovedFixtureTeamResultsSurviveQuit() throws {
        openBuilder()
        tap(app.checkBoxes["team.provider.codex"]); tap(app.checkBoxes["team.provider.ollama"])
        tap(app.buttons["team.auto"])
        XCTAssertEqual(text(app.staticTexts["team.summary"]), "3 participants · 2 distinct requested models · 8 planned turns")
        XCTAssertTrue(app.staticTexts["team.reuse"].exists)
        shot("Local-only Auto team — two installed fixture choices, explicit model reuse")
        tap(app.buttons["team.review"]); XCTAssertTrue(app.buttons["team.approve"].waitForExistence(timeout: 10))
        for index in 0..<8 {
            XCTAssertTrue(text(app.staticTexts["team.reviewTurn.\(index)"]).contains("Local (Ollama)"))
            XCTAssertTrue(text(app.staticTexts["team.reviewLocal.\(index)"]).contains(String(repeating: "a", count: 64)))
        }
        // This test executable injects only the no-network AutoTeamFixtureClient.
        tap(app.buttons["team.approve"])
        let state = app.staticTexts["team.resultState"]
        XCTAssertTrue(state.waitForExistence(timeout: 10)); XCTAssertTrue(text(state).contains("complete"))
        XCTAssertTrue(text(state).contains("8/8")); XCTAssertFalse(app.buttons["team.approve"].exists)
        tap(app.buttons["team.close"])
        let heading = "team run · complete · 8/8 model turns"  // lowercased, like runHeadingLabels()
        XCTAssertTrue(waitForRunHeading { $0 == heading }, "run heading missing; labels with a slash: \(runHeadingLabels())")
        quitApp()
        app.launch(); XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 10)); openFixture()
        XCTAssertTrue(waitForRunHeading(timeout: 5) { $0 == heading }, "\(runHeadingLabels())")
        XCTAssertFalse(app.buttons["team.approve"].exists); XCTAssertFalse(app.buttons["live.approve"].exists)
        shot("Eight fixed fixture team replies reopened after normal Quit — no restored approval")
    }
}
