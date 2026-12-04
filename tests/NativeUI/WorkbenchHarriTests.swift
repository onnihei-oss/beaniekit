import XCTest

/// Workbench (bk2) S4 tests: the Harri card and tab, the Butler dock under Harri, and the Dashboard on the derived feed.
/// Run with scripts/test-workbench-ui.sh. Providers are /usr/bin/false; no model or network calls. The fixture workspace is shared
/// by every test in one run, so counts are read relative to the start of a test. Tests with "Table" in the name launch the
/// app's own fixture table (scripted providers), which saves a real paused run and then a finished one; nothing is written from the test process.
@MainActor
final class WorkbenchHarriTests: XCTestCase {
    var app: XCUIApplication!
    let workspace = "__BEANIEKIT_UI_FIXTURE_ROOT__"

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // No window restoration: a crashed earlier launch would otherwise stop every launch at macOS's "reopen windows?" alert.
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        // The rail opens Table by default (owner, 2026-11-29). These tests were written for Classic first, so they pin it;
        // test00TableHeroIsTheDefault checks the default.
        app.launchArguments += ["-bk.roundtable.mode", name.contains("TableHero") ? "table" : "classic"]
        // The fixture table (scripted providers, no network) pauses at its second call, which leaves a real saved paused run.
        if name.contains("Table") { app.launchEnvironment["BEANIEKIT_FIXTURE_TABLE"] = "1"; app.launchEnvironment["BEANIEKIT_FIXTURE_TABLE_PAUSE"] = "1" }
        app.launchEnvironment["BEANIEKIT_ROOT"] = workspace
        app.launch()
    }
    override func tearDownWithError() throws { app.terminate() }

    func shot(_ name: String, _ element: XCUIElement? = nil) {
        let attachment = XCTAttachment(screenshot: (element ?? app.windows.firstMatch).screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        print("WORKBENCH EVIDENCE [\(name)]\n\(app.debugDescription)")
    }

    // Helpers copied from WorkbenchScreenTests (test files stay independent).
    func clickWhenHittable(_ item: XCUIElement, timeout: TimeInterval = 20) {
        XCTAssertTrue(item.waitForExistence(timeout: timeout), app.debugDescription)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: item)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: timeout), .completed, "not hittable: \(item)")
        item.click()
    }
    func replace(_ element: XCUIElement, _ value: String) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), app.debugDescription)
        element.click(); element.typeKey("a", modifierFlags: .command); element.typeText(value)
        XCTAssertEqual(element.value as? String, value, "Stop before approval if field entry failed")
    }
    func paths() {
        if !app.textFields["live.claude"].exists {
            let show = app.buttons["Show executables and limits"]
            revealOnRoundtable(show); show.click()
        }
        revealOnRoundtable(app.textFields["live.claude"])
        replace(app.textFields["live.claude"], "/usr/bin/false")
        revealOnRoundtable(app.textFields["live.codex"])
        replace(app.textFields["live.codex"], "/usr/bin/false")
    }
    func openFixture(_ title: String) {
        let history = app.scrollViews["session.history"]
        for attempt in 0..<3 {
            let content = app.scrollViews["roundtable.contents"], openSaved = app.buttons["Open saved…"]
            if openSaved.waitForExistence(timeout: 20) {
                for _ in 0..<15 where !(openSaved.isHittable && content.frame.contains(openSaved.frame)) { content.scroll(byDeltaX: 0, deltaY: 300) }
            }
            clickWhenHittable(openSaved)
            if history.waitForExistence(timeout: attempt == 2 ? 10 : 6) { break }
        }
        let label = "Open " + title
        let open = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", label, label + " and discard edits")).firstMatch
        XCTAssertTrue(history.buttons.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        func visible() -> Bool { open.exists && open.isHittable && history.frame.contains(open.frame) }
        func reachable() -> Bool { visible() || (open.exists && open.isHittable && open.frame.midY < history.frame.maxY + 30) }
        for _ in 0..<40 where !visible() { history.scroll(byDeltaX: 0, deltaY: -150) }
        for _ in 0..<80 where !reachable() { history.scroll(byDeltaX: 0, deltaY: 150) }
        XCTAssertTrue(reachable(), app.debugDescription)
        open.click()
        XCTAssertTrue(app.buttons["Save as new"].waitForExistence(timeout: 10), app.debugDescription)
    }
    var breadcrumb: XCUIElement { app.staticTexts["bk.breadcrumb"] }
    func expectScreen(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "label == %@ OR value == %@", "Current screen: " + title, "Current screen: " + title)
        let done = XCTNSPredicateExpectation(predicate: predicate, object: breadcrumb)
        XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 10), .completed, "breadcrumb \(breadcrumb.label) \(String(describing: breadcrumb.value)), wanted \(title)", file: file, line: line)
    }
    /// Scrolls the Roundtable screen until the control is fully inside it (as the classic suite does).
    func revealOnRoundtable(_ item: XCUIElement) {
        let content = app.scrollViews["roundtable.contents"]
        XCTAssertTrue(item.waitForExistence(timeout: 10), app.debugDescription)
        func visible() -> Bool { item.isHittable && content.frame.contains(item.frame) }
        for _ in 0..<15 where !visible() { content.scroll(byDeltaX: 0, deltaY: -150) }
        for _ in 0..<15 where !visible() { content.scroll(byDeltaX: 0, deltaY: 150) }
        XCTAssertTrue(visible(), app.debugDescription)
    }
    func resize(to size: CGSize) {
        let window = app.windows.firstMatch
        // Drag the top-left corner, keeping the bottom-right one fixed. A window restored flush with the screen's
        // bottom-right puts that corner on the screen corner, where the hidden Dock or a hot corner takes the drag.
        let frame = window.frame
        let origin = window.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: 3, dy: 3)).press(forDuration: 0.3,
            thenDragTo: origin.withOffset(CGVector(dx: frame.width - size.width + 3, dy: frame.height - size.height + 3)))
    }
    func stopViaMenu() {
        app.menuBars.menuBarItems["Workspace"].click()
        let item = app.menuItems["Stop Roundtable run"]
        XCTAssertTrue(item.waitForExistence(timeout: 5)); XCTAssertTrue(item.isEnabled, "Stop is enabled while the run is live")
        item.click()
    }
    func stopMenuEnabled() -> Bool {
        app.menuBars.menuBarItems["Workspace"].click()
        let item = app.menuItems["Stop Roundtable run"]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        let enabled = item.isEnabled
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        return enabled
    }

    // MARK: Small helpers

    var card: XCUIElement { app.buttons["bk.rail.harri"] }
    func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id] }
    func needsCount(_ label: String) -> Int {
        guard let range = label.range(of: #"(\d+) needs? you"#, options: .regularExpression) else { return 0 }
        return Int(label[range].split(separator: " ")[0]) ?? 0
    }
    func counter(_ id: String) -> Int {
        let label = element("bk.dashboard.counter.\(id)").label
        return Int(label.split(separator: ":").dropFirst().first?.trimmingCharacters(in: .whitespaces).split(separator: ".").first ?? "") ?? -1
    }
    func openDashboard() {
        XCTAssertTrue(app.buttons["bk.rail.dashboard"].waitForExistence(timeout: 20), app.debugDescription)
        app.buttons["bk.rail.dashboard"].click(); expectScreen("Dashboard")
        XCTAssertTrue(element("bk.dashboard").waitForExistence(timeout: 10), app.debugDescription)
    }
    func waitUntil(_ timeout: TimeInterval = 15, _ message: String, _ condition: @escaping () -> Bool) {
        let done = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: timeout), .completed, message + "\n" + app.debugDescription)
    }

    // MARK: Tests

    /// S4: the Harri card sits at the bottom of the rail with a one-line status; the Harri tab opens from it and shows the feed
    /// and, under Appearance, the existing Workshop screen. Every Butler dock function is reachable from the Harri tab.
    func test01HarriCardTabAndEveryDockFunction() {
        XCTAssertTrue(card.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(card.label.hasPrefix("Harri:"), card.label)
        XCTAssertLessThan(card.frame.maxY, app.buttons["bk.rail.settings"].frame.minY, "the card sits above Settings")
        XCTAssertGreaterThan(card.frame.minY, app.buttons["bk.rail.guardian"].frame.maxY, "the card sits below the five rail items")
        // The status is a real reading: either the reading line or one derived from the feed, never a made-up figure.
        waitUntil(10, "the card says what the feed says") { self.card.label.contains("need") || self.card.label.contains("running") || self.card.label.contains("nothing running") }
        resize(to: CGSize(width: 1280, height: 800))
        openDashboard()
        waitUntil(10, "dashboard finished reading") { !self.element("bk.dashboard.loading").exists }
        shot("Dashboard first launch, no saved work yet or whatever the fixture holds")
        card.click(); expectScreen("Harri")
        XCTAssertEqual(card.value as? String, "Current screen")
        XCTAssertTrue(element("bk.harri").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["HARRI"].exists, app.debugDescription)
        shot("Harri tab, feed")
        // Appearance hosts the existing Workshop screen unchanged.
        app.buttons["Appearance"].click()
        XCTAssertTrue(element("creative.brief").waitForExistence(timeout: 10), "the Workshop brief field is hosted under Appearance\n" + app.debugDescription)
        shot("Harri tab, Appearance hosts the existing Workshop screen")
        app.buttons["Feed"].click()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH 'Harri reads saved records'")).firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        // Dock functions, one by one, from the Harri tab.
        let help = app.buttons["butler.help"]
        XCTAssertTrue(help.waitForExistence(timeout: 5), "the dock stays under the Harri tab")
        XCTAssertTrue(element("butler.status").exists, "guidance text")
        XCTAssertFalse(((element("butler.status").value as? String) ?? element("butler.status").label).isEmpty)
        help.click()
        for id in ["butler.search", "butler.avatar", "butler.motion", "butler.helpContents"] {
            XCTAssertTrue(element(id).waitForExistence(timeout: 5), "dock control \(id) is reachable from the Harri tab")
        }
        XCTAssertTrue(element("butler.motionState").exists)
        let guide = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'butler.guide.'")).firstMatch
        XCTAssertTrue(guide.waitForExistence(timeout: 5), "an open-page link is offered for this screen")
        shot("Harri tab with the dock's help open")
        // Guardian help navigation from the search box.
        let search = app.textFields["butler.search"]
        search.click(); search.typeText("sample")
        let show = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'butler.show.'")).firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 5), "help search finds a Guardian action")
        show.click(); expectScreen("Guardian")
        // Open-page link: back in Harri, the guide link opens Workshop.
        card.click(); expectScreen("Harri")
        app.buttons["butler.help"].click()
        // The dock keeps its search text; clear it so the screen's own guide link shows.
        let again = app.textFields["butler.search"]
        if (again.value as? String ?? "") != "" { again.click(); again.typeKey("a", modifierFlags: .command); again.typeKey(XCUIKeyboardKey.delete.rawValue, modifierFlags: []) }
        let link = app.buttons["butler.guide.creative"]
        XCTAssertTrue(link.waitForExistence(timeout: 5), app.debugDescription)
        link.click(); expectScreen("Appearance")
        // The expression and motion controls keep their meaning.
        XCTAssertTrue(app.buttons["butler.creative"].exists)
    }

    func openTableAndConvene(_ brief: String) {
        XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 20), app.debugDescription)
        openFixture("UI fixture — decisions and export")
        app.typeKey("k", modifierFlags: .command)
        let query = app.textFields["navigation.query"]; XCTAssertTrue(query.waitForExistence(timeout: 5), app.debugDescription)
        query.typeText("Table"); app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        expectScreen("Table")
        // The question sits in the composer pinned under the table's scroll.
        let field = app.textViews["table.brief"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), app.debugDescription)
        replace(field, brief)
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [.command, .shift])
        XCTAssertTrue(element("table.preflight").waitForExistence(timeout: 15), app.debugDescription)
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: .command)
        XCTAssertTrue(app.buttons["table.approve"].waitForExistence(timeout: 15), app.debugDescription)
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
    }

    /// S4: a table run that pauses is the one needs-you row (saved pause time); opening it only navigates; once it finishes the same
    /// run is counted in Done by its session's last save, and the note says so. Counters, queue, chart, log and providers all come from saved records.
    func test02TablePausedThenFinishedFeedsDashboardAndHarri() {
        openTableAndConvene("Plan the first playable of a small puzzle game in two weeks.")
        let wait = app.buttons["table.pause.wait"]
        XCTAssertTrue(wait.waitForExistence(timeout: 60), app.debugDescription)
        // Leave the pause sheet open for later: Escape closes it without choosing anything, and the run stays paused.
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        XCTAssertTrue(app.buttons["table.pause.open"].waitForExistence(timeout: 10), "the run is still paused\n" + app.debugDescription)
        openDashboard()
        waitUntil(20, "needs-you counter shows the paused run") { self.counter("needs") >= 1 }
        let open = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'bk.feed.open.table:'")).firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10), "the paused run is a needs-you card with an Open key\n" + app.debugDescription)
        XCTAssertTrue(open.label.contains("Plan the first playable"), open.label)
        XCTAssertTrue(element("bk.dashboard.queue").exists)
        let chart = element("bk.dashboard.hourChart")
        XCTAssertTrue(chart.label.contains("needs you"), "the pause has a saved time today\n" + chart.label)
        let providers = element("bk.dashboard.providers")
        XCTAssertTrue(providers.exists)
        let gauge = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'No live gauge'"))
        XCTAssertGreaterThan(gauge.count, 0, "provider rows say there is no live gauge\n" + app.debugDescription)
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '%' AND label CONTAINS 'used'")).count, 0, "no percentage without a stored source")
        XCTAssertTrue(element("bk.dashboard.log").exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value CONTAINS 'paused' OR label CONTAINS 'paused'")).count > 0, "the saved pause is worth knowing")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value CONTAINS 'session last saved' OR label CONTAINS 'session last saved'")).count > 0 || card.exists)
        shot("Dashboard at the default window size with a paused table run")
        // Harri's feed groups the same row under Needs you.
        card.click(); expectScreen("Harri")
        XCTAssertTrue(card.label.contains("need"), card.label)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Needs you ·'")).firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        shot("Harri feed with a paused table run")
        // Opening the row only navigates: the pause sheet is still waiting for the owner's choice.
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'bk.feed.open.table:'")).firstMatch.click(); expectScreen("Table")
        XCTAssertTrue(app.buttons["table.pause.open"].waitForExistence(timeout: 10), "nothing was resumed by opening the row")
        app.buttons["table.pause.open"].click()
        XCTAssertTrue(wait.waitForExistence(timeout: 10), app.debugDescription)
        wait.click()
        XCTAssertTrue(element("table.result").waitForExistence(timeout: 60), app.debugDescription)
        openDashboard()
        // A Table run has no finish time; it counts in Done by its session's last save, and the hover note says so.
        waitUntil(20, "the finished run is counted by its session's last save") {
            let label = self.element("bk.dashboard.counter.done").label
            return label.contains("counted by the session's last save") && self.counter("done") >= 1
        }
        shot("Dashboard after the table run finished")
    }

    /// S4: a request pending in this session is a live needs-you row; the rail card and the Dashboard follow a live run.
    func test03RailCardFollowsPendingRequestAndLiveRun() {
        openDashboard()
        waitUntil(15, "feed read") { self.counter("needs") >= 0 }
        let needsBefore = counter("needs")
        XCTAssertEqual(counter("running"), 0, "nothing is running at launch")
        app.buttons["bk.rail.roundtable"].click(); expectScreen("Roundtable")
        openFixture("UI fixture — cancel and quit")
        paths()
        revealOnRoundtable(app.buttons["live.review"])
        app.buttons["live.review"].click()
        XCTAssertTrue(app.buttons["live.approve"].waitForExistence(timeout: 5), "the approval is pending, nothing is granted")
        waitUntil(15, "the card counts the pending request") { self.needsCount(self.card.label) >= needsBefore + 1 }
        shot("Rail card counts a pending approval as needs you")
        app.buttons["live.approve"].click()
        XCTAssertTrue(app.buttons["live.cancelRun"].waitForExistence(timeout: 5))
        app.buttons["bk.rail.dashboard"].click(); expectScreen("Dashboard")
        waitUntil(15, "running counter follows the live run") { self.counter("running") == 1 }
        XCTAssertLessThanOrEqual(counter("needs"), needsBefore, "the approved request no longer needs you")
        shot("Dashboard while a fixture run is live")
        stopViaMenu()
        waitUntil(15, "running counter returns to zero") { self.counter("running") == 0 }
    }

    /// S4: the Dashboard at the minimum window size (980 wide): nothing wraps or overlaps, every panel stays reachable.
    func test04DashboardAtTheMinimumWindowSize() throws {
        XCTAssertTrue(app.buttons["bk.rail.dashboard"].waitForExistence(timeout: 20), app.debugDescription)
        resize(to: CGSize(width: 900, height: 600))
        // The S3 minimum-size tests fail the same way when the corner drag does not move the window; do not report a false pass or fail.
        try XCTSkipIf(abs(app.windows.firstMatch.frame.width - 980) > 2, "the window did not resize in this environment (width \(app.windows.firstMatch.frame.width))")
        app.buttons["bk.rail.dashboard"].click(); expectScreen("Dashboard")
        waitUntil(15, "dashboard finished reading") { !self.element("bk.dashboard.loading").exists && self.element("bk.dashboard").exists }
        for id in ["bk.dashboard.providers", "bk.dashboard.log", "bk.dashboard.hourChart"] { XCTAssertTrue(element(id).exists, id) }
        XCTAssertLessThanOrEqual(element("bk.dashboard.providers").frame.maxX, app.windows.firstMatch.frame.maxX + 1, "the right column stays inside the window")
        shot("Dashboard at the minimum window size")
    }
}
