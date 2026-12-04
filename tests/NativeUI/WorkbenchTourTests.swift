import XCTest

/// Workbench (bk2 S7) screenshot tour: every rail screen at 1280 × 800, 1440 × 860 and 980 × 700 (the Workbench stops
/// at its measured minimum height, DEFERRED row 11), then one fixture table run's result at the same three sizes, and
/// the classic shell for comparison. Run with scripts/test-workbench-ui.sh. Fixture workspace, providers /usr/bin/false,
/// the scripted table fixture; no models, no Keychain. The assertions only check that each screen opened.
@MainActor
final class WorkbenchTourTests: XCTestCase {
    var app: XCUIApplication!
    let workspace = "__BEANIEKIT_UI_FIXTURE_ROOT__"
    let sizes: [(String, CGSize)] = [("1280x800", CGSize(width: 1280, height: 800)),
                                     ("1440x860", CGSize(width: 1440, height: 860)),
                                     ("980x700", CGSize(width: 980, height: 700))]

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // No window restoration: a crashed earlier launch would otherwise stop every launch at macOS's "reopen windows?" alert.
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        // The rail opens Table by default (owner, 2026-11-29). These tests were written for Classic first, so they pin it;
        // test00TableHeroIsTheDefault checks the default.
        app.launchArguments += ["-bk.roundtable.mode", name.contains("TableHero") ? "table" : "classic"]
        app.launchEnvironment["BEANIEKIT_ROOT"] = workspace
        app.launchEnvironment["BEANIEKIT_FIXTURE_TABLE"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 30), app.debugDescription)
    }
    override func tearDownWithError() throws { app.terminate() }

    // MARK: Helpers (copied, not imported: test files stay independent)

    func shot(_ name: String, _ element: XCUIElement? = nil) {
        let attachment = XCTAttachment(screenshot: (element ?? app.windows.firstMatch).screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id] }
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
    var breadcrumb: XCUIElement { app.staticTexts["bk.breadcrumb"] }
    func expectScreen(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "label == %@ OR value == %@", "Current screen: " + title, "Current screen: " + title)
        let done = XCTNSPredicateExpectation(predicate: predicate, object: breadcrumb)
        XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 10), .completed, "breadcrumb \(breadcrumb.label), wanted \(title)", file: file, line: line)
    }
    func resize(to size: CGSize) {
        let window = app.windows.firstMatch
        // Drag the top-left corner, keeping the bottom-right one fixed (see LESSONS: the screen corner takes the drag).
        let frame = window.frame
        let origin = window.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: 3, dy: 3)).press(forDuration: 0.3,
            thenDragTo: origin.withOffset(CGVector(dx: frame.width - size.width + 3, dy: frame.height - size.height + 3)))
    }
    /// Resizes and reports the size reached, so a shot's name carries the real size, never the wished one.
    func sizeLabel(_ wanted: CGSize) -> String {
        resize(to: wanted)
        let frame = app.windows.firstMatch.frame
        XCTAssertEqual(frame.width, wanted.width, accuracy: 2, "window width")
        return "\(Int(frame.width.rounded()))x\(Int(frame.height.rounded()))"
    }
    @discardableResult func revealOnTable(_ item: XCUIElement) -> XCUIElement {
        let content = app.scrollViews["table.screen"]
        XCTAssertTrue(item.waitForExistence(timeout: 10), app.debugDescription)
        // The question and Convene sit in the composer pinned under the scroll: hittable is enough there.
        func visible() -> Bool { item.isHittable && (["table.brief", "table.suggest", "table.convene", "table.preflight", "table.blocker", "table.openrouter.connect"].contains(item.identifier) || content.frame.contains(item.frame)) }
        for _ in 0..<20 where !visible() { content.scroll(byDeltaX: 0, deltaY: -200) }
        for _ in 0..<20 where !visible() { content.scroll(byDeltaX: 0, deltaY: 200) }
        XCTAssertTrue(visible(), app.debugDescription)
        return item
    }
    func modeSwitch(_ title: String) -> XCUIElement { element("bk.roundtable.switch").buttons[title] }
    func openPanelIfHidden() {
        if element("table.panel").exists { return }
        let key = app.buttons["bk.roundtable.panelKey"]
        if key.exists { key.click() }
        XCTAssertTrue(element("table.panel").waitForExistence(timeout: 5), app.debugDescription)
    }

    // MARK: Tour

    /// Every rail screen, Roundtable on both sides of its switch, and the Settings window, at each size.
    func test01EveryScreenAtThreeSizes() {
        XCTAssertTrue(app.buttons["bk.rail.dashboard"].waitForExistence(timeout: 20), app.debugDescription)
        for (index, (_, size)) in sizes.enumerated() {
            let label = sizeLabel(size)
            let prefix = "Tour \(index + 1) \(label)"
            for (rail, title) in [("dashboard", "Dashboard"), ("work", "Work"), ("roundtable", "Roundtable"),
                                  ("guardian", "Guardian"), ("harri", "Harri")] {
                app.buttons["bk.rail.\(rail)"].click(); expectScreen(title)
                shot("\(prefix) \(title)")
            }
            app.buttons["bk.rail.roundtable"].click(); expectScreen("Roundtable")
            clickWhenHittable(modeSwitch("Table")); expectScreen("Table")
            XCTAssertTrue(element("table.screen").waitForExistence(timeout: 10), app.debugDescription)
            shot("\(prefix) Table before a run")
            clickWhenHittable(modeSwitch("Classic")); expectScreen("Roundtable")
            app.typeKey("k", modifierFlags: .command)
            let query = app.textFields["navigation.query"]
            XCTAssertTrue(query.waitForExistence(timeout: 5), app.debugDescription)
            shot("\(prefix) Screen finder")
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        }
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows.element(boundBy: 0)
        XCTAssertTrue(app.buttons["Developer"].waitForExistence(timeout: 10), app.debugDescription)
        if app.buttons["Engine"].exists { app.buttons["Engine"].click() }
        shot("Tour Settings window", settings)
        app.buttons["Developer"].click()
        shot("Tour Settings Developer", settings)
    }

    /// One fixture table run to its result, then the result at each size (panel inline from 1180 wide, a key below).
    func test02TableResultAtThreeSizes() {
        app.buttons["bk.rail.roundtable"].click(); expectScreen("Roundtable")
        clickWhenHittable(modeSwitch("Table")); expectScreen("Table")
        let field = app.textViews["table.brief"]
        revealOnTable(field)
        replace(field, "Plan the first playable of a small puzzle game in two weeks.")
        revealOnTable(app.buttons["table.suggest"]).click()
        XCTAssertTrue(element("table.preflight").waitForExistence(timeout: 15), app.debugDescription)
        revealOnTable(app.buttons["table.convene"]).click()
        XCTAssertTrue(app.buttons["table.approve"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["table.approve"].click()
        XCTAssertTrue(element("table.result").waitForExistence(timeout: 120), app.debugDescription)
        for (index, (_, size)) in sizes.enumerated() {
            let label = sizeLabel(size)
            openPanelIfHidden()
            shot("Result \(index + 1) \(label) Table result")
            app.buttons["bk.rail.dashboard"].click(); expectScreen("Dashboard")
            shot("Result \(index + 1) \(label) Dashboard after a run")
            app.buttons["bk.rail.harri"].click(); expectScreen("Harri")
            shot("Result \(index + 1) \(label) Harri after a run")
            app.buttons["bk.rail.roundtable"].click(); expectScreen("Roundtable")
            clickWhenHittable(modeSwitch("Table")); expectScreen("Table")
        }
    }
}
