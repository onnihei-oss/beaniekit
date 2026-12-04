import XCTest

/// Workbench (bk2) screen tests. Run with scripts/test-workbench-ui.sh; the fixture workspace and
/// production binary are the same as the classic native suite. Providers are /usr/bin/false.
@MainActor
final class WorkbenchScreenTests: XCTestCase {
    var app: XCUIApplication!
    let workspace = "__BEANIEKIT_UI_FIXTURE_ROOT__"

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // No window restoration: a crashed earlier launch would otherwise stop every launch at macOS's "reopen windows?" alert.
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        // The rail opens Table by default (owner, 2026-11-29). These tests were written for the Roundtable's Classic mode first, so they pin it;
        // test00TableHeroIsTheDefault checks the default.
        app.launchArguments += ["-bk.roundtable.mode", name.contains("TableHero") ? "table" : "classic"]
        app.launchEnvironment["BEANIEKIT_ROOT"] = workspace
        app.launch()
    }
    override func tearDownWithError() throws { app.terminate() }

    func shot(_ name: String, _ element: XCUIElement? = nil) {
        let attachment = XCTAttachment(screenshot: (element ?? app.windows.firstMatch).screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        print("WORKBENCH EVIDENCE [\(name)]\n\(app.debugDescription)")
    }


    // Helpers shared with the classic suite's flow (copied, not imported: test files stay independent).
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

    func openGallery() -> XCUIElement {
        app.typeKey(",", modifierFlags: .command)
        // M7: Settings › Notifications has one switch per kind, all off until the owner turns one on.
        let notifications = app.buttons["Notifications"]
        XCTAssertTrue(notifications.waitForExistence(timeout: 10), app.debugDescription)
        notifications.click()
        for kind in ["runFinished", "approvalWaiting", "cleanupFinished", "checkFinished"] {
            let toggle = app.checkBoxes["bk.settings.notify.\(kind)"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 5), "missing notification switch \(kind)")
            XCTAssertEqual(toggle.value as? Int, 0, "\(kind) starts off")
        }
        let developer = app.buttons["Developer"]
        XCTAssertTrue(developer.waitForExistence(timeout: 10), app.debugDescription)
        developer.click()
        let open = app.buttons["bk.settings.gallery"]
        XCTAssertTrue(open.waitForExistence(timeout: 5), app.debugDescription)
        open.click()
        let gallery = app.windows["Component gallery"]
        XCTAssertTrue(gallery.waitForExistence(timeout: 10), app.debugDescription)
        return gallery
    }

    /// S2: the bundled fonts register, every LED state has words, and the gallery renders.
    func test01GalleryFontsAndStates() {
        let gallery = openGallery()
        for file in ["AtkinsonHyperlegibleNext-Regular", "AtkinsonHyperlegibleNext-Medium", "AtkinsonHyperlegibleNext-Bold",
                     "AtkinsonHyperlegibleMono-Regular", "AtkinsonHyperlegibleMono-Medium", "BeaniePixelExt-Regular"] {
            let row = gallery.descendants(matching: .any)["bk.font.\(file)"]
            XCTAssertTrue(row.waitForExistence(timeout: 5), "missing font row \(file)")
            XCTAssertEqual(row.label, "\(file) registered")
        }
        for words in ["Needs you", "Running", "Roundtable", "Stopped or failed", "Finished", "Waiting its turn", "Not connected", "Reachable, nothing running"] {
            XCTAssertTrue(gallery.descendants(matching: .any).matching(NSPredicate(format: "label == %@", words)).firstMatch.exists, "no LED labelled \(words)")
        }
        // Keys are reachable and the disabled key says so.
        XCTAssertTrue(gallery.buttons["Primary"].isEnabled)
        XCTAssertFalse(gallery.buttons["Disabled"].isEnabled)
        shot("Gallery top: fonts, keys, LEDs", gallery)
        gallery.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -700)
        shot("Gallery middle: stage bar, counters, surfaces, states", gallery)
        gallery.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -1400)
        XCTAssertTrue(gallery.descendants(matching: .any)["bk.statusLine"].exists, app.debugDescription)
        shot("Gallery end: states and status line", gallery)
    }

    /// S3: the rail opens each hosted screen; Studio is an empty tab; the rail marks the owner of Table.
    func test02RailRoutesAndStudio() {
        XCTAssertTrue(app.buttons["bk.rail.dashboard"].waitForExistence(timeout: 20), app.debugDescription)
        expectScreen("Roundtable")
        XCTAssertEqual(app.buttons["bk.rail.roundtable"].value as? String, "Current screen")
        for (rail, title) in [("dashboard", "Dashboard"), ("work", "Work"), ("guardian", "Guardian"), ("roundtable", "Roundtable")] {
            app.buttons["bk.rail.\(rail)"].click()
            expectScreen(title)
            XCTAssertEqual(app.buttons["bk.rail.\(rail)"].value as? String, "Current screen", rail)
            XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout: 5), "Butler dock stays under every hosted screen")
            shot("Workbench \(title)")
        }
        // Studio is hidden until it is built (owner decision of 2026-11-28).
        XCTAssertFalse(app.buttons["bk.rail.studio"].exists)
        // Table is reached from the Roundtable screen and belongs to the Roundtable rail item.
        app.buttons["bk.rail.roundtable"].click(); expectScreen("Roundtable")
        app.typeKey("k", modifierFlags: .command)
        let query = app.textFields["navigation.query"]; XCTAssertTrue(query.waitForExistence(timeout: 5), app.debugDescription)
        query.typeText("Table"); app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        expectScreen("Table")
        XCTAssertEqual(app.buttons["bk.rail.roundtable"].value as? String, "Current screen")
        shot("Workbench Table hosted under Roundtable")
    }

    /// S3: existing shortcuts keep their meaning (⌘1/2/3, ⌘K), the finder key in the bar works, nothing is rebound.
    func test03ShortcutsAndFinder() {
        XCTAssertTrue(app.buttons["bk.rail.dashboard"].waitForExistence(timeout: 20), app.debugDescription)
        app.typeKey("1", modifierFlags: .command); expectScreen("Dashboard")
        app.typeKey("2", modifierFlags: .command); expectScreen("Roundtable")
        app.typeKey("3", modifierFlags: .command); expectScreen("Appearance")
        XCTAssertNil(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'bk.rail.' AND value == 'Current screen'")).allElementsBoundByIndex.first, "Workshop has no rail item")
        app.buttons["bk.findScreen"].click()
        let query = app.textFields["navigation.query"]; XCTAssertTrue(query.waitForExistence(timeout: 5), app.debugDescription)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        XCTAssertFalse(query.waitForExistence(timeout: 1))
        // The rail is inert while the finder is open (navigation guard kept).
        app.typeKey("k", modifierFlags: .command); XCTAssertTrue(query.waitForExistence(timeout: 5))
        query.typeText("Guardian"); app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        expectScreen("Guardian")
    }

    /// S3: real traffic lights centred in the 52 pt bar; controls in the bar take clicks; the bar does not wrap.
    func test04TitleBarChromeAndNarrowWindow() {
        let window = app.windows.firstMatch
        XCTAssertTrue(app.buttons["bk.rail.dashboard"].waitForExistence(timeout: 20), app.debugDescription)
        let close = window.buttons[XCUIIdentifierCloseWindow]
        XCTAssertTrue(close.exists)
        let centre = close.frame.midY - window.frame.minY
        XCTAssertEqual(centre, 26, accuracy: 4, "traffic lights should sit centred in the 52 pt title bar, got \(centre)")
        let project = window.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Project: '")).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertLessThan(project.frame.midY - window.frame.minY, 52, "project picker sits in the title bar")
        project.click()
        XCTAssertTrue(app.menuItems["project.earlier"].waitForExistence(timeout: 5), "a click in the title bar reaches the picker")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        resize(to: CGSize(width: 1280, height: 800))
        XCTAssertEqual(window.frame.width, 1280, accuracy: 2, "window resized to 1280 wide")
        XCTAssertEqual(window.frame.height, 800, accuracy: 2, "window resized to 800 high")
        shot("Workbench Roundtable at 1280 x 800")
        // Scrolled content must stop at the bar: no screen text under the title bar.
        let content = app.scrollViews["roundtable.contents"]
        for _ in 0..<6 { content.scroll(byDeltaX: 0, deltaY: -300) }
        let bar = window.frame.minY + 52
        let under = app.staticTexts.allElementsBoundByIndex.filter { $0.isHittable && $0.frame.minY < bar - 4 && $0.frame.maxY > window.frame.minY && $0.identifier != "bk.breadcrumb" && content.frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.maxY - 1)) }
        XCTAssertTrue(under.isEmpty, "hittable screen text under the title bar: \(under.map(\.label))")
        shot("Workbench Roundtable scrolled, bar stays clean")
        resize(to: CGSize(width: 900, height: 600))
        XCTAssertEqual(window.frame.width, 980, accuracy: 2, "minimum width stays 980")
        XCTAssertLessThanOrEqual(window.frame.height, minimumWorkbenchHeight + 2, "the Workbench minimum does not grow")
        let find = app.buttons["bk.findScreen"]
        XCTAssertTrue(find.isHittable, "finder key stays on the bar at 980 wide")
        XCTAssertLessThan(find.frame.maxY - window.frame.minY, 53, "the title bar does not wrap")
        XCTAssertTrue(app.descendants(matching: .any)["bk.statusLine"].exists)
        app.buttons["bk.rail.dashboard"].click(); expectScreen("Dashboard")
        shot("Workbench Dashboard at 980 x 700")
        app.buttons["bk.rail.roundtable"].click(); expectScreen("Roundtable")
        shot("Workbench Roundtable at 980 x 700")
    }

    /// Smallest height measured in S3 (2026-11-24): 752. The spec says 980 × 700 (DEFERRED row 11). This guards against further growth.
    var minimumWorkbenchHeight: CGFloat { 752 }
    func test08MinimumSizeWorkbench() {
        let window = app.windows.firstMatch
        XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 20), app.debugDescription)
        resize(to: CGSize(width: 900, height: 600))
        print("MINIMUM WINDOW workbench: \(window.frame.size)")
        for (name, element) in [("content", app.descendants(matching: .any)["bk.content"]), ("scroll", app.scrollViews["roundtable.contents"]),
                                ("help", app.buttons["butler.help"]), ("status", app.descendants(matching: .any)["bk.statusLine"]),
                                ("settings", app.buttons["bk.rail.settings"]), ("guardian", app.buttons["bk.rail.guardian"])] where element.exists {
            print("FRAME \(name): \(element.frame) window \(window.frame)")
        }
        XCTAssertEqual(window.frame.width, 980, accuracy: 2)
        XCTAssertLessThanOrEqual(window.frame.height, minimumWorkbenchHeight + 2)
    }

    /// S3, rule 4: Stop and Quit keep their meaning in the Workbench.
    func test05StopAndQuitWorkbench() {
        XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.buttons["bk.rail.dashboard"].exists, "the Workbench is showing")
        XCTAssertFalse(stopMenuEnabled(), "Stop is disabled while nothing runs")
        XCTAssertFalse(app.buttons["bk.stopRoundtable"].exists)
        openFixture("UI fixture — cancel and quit")
        // The fixture workspace is shared by every test in one run, so count only this test's cancellations.
        let cancelledTexts = { self.app.staticTexts.containing(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "Cancelled. An in-flight", "Cancelled. An in-flight")).count }
        let before = cancelledTexts()
        paths()
        func approve() {
            revealOnRoundtable(app.buttons["live.review"])
            app.buttons["live.review"].click()
            XCTAssertTrue(app.buttons["live.approve"].waitForExistence(timeout: 5))
            app.buttons["live.approve"].click()
            XCTAssertTrue(app.buttons["live.cancelRun"].waitForExistence(timeout: 5))
        }
        approve()
        let key = app.buttons["bk.stopRoundtable"]
        XCTAssertTrue(key.waitForExistence(timeout: 5), "the title bar shows Stop while the run is live")
        shot("Workbench Stop key while a fixture run is live")
        stopViaMenu()
        let first = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in cancelledTexts() == before + 1 }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [first], timeout: 10), .completed, app.debugDescription)
        XCTAssertFalse(stopMenuEnabled())
        XCTAssertFalse(app.buttons["bk.stopRoundtable"].exists)
        approve()
        app.buttons["bk.stopRoundtable"].click()
        let second = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in cancelledTexts() == before + 2 }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [second], timeout: 10), .completed, "the title bar Stop cancels like the menu item")
        approve()
        // Owner decision, 2026-12-01: ⌘Q during a run asks first. Keep running leaves the run going.
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.buttons["quit.keepRunning"].waitForExistence(timeout: 5), app.debugDescription)
        shot("Quit during a run asks first")
        app.buttons["quit.keepRunning"].click()
        XCTAssertTrue(app.buttons["live.cancelRun"].waitForExistence(timeout: 5), "Keep running leaves the run going")
        XCTAssertEqual(app.state, .runningForeground)
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.buttons["quit.stopRun"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["quit.stopRun"].click()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 15), "Normal Quit must cancel and save the local run")
        app.launch()
        XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 20))
        openFixture("UI fixture — cancel and quit")
        XCTAssertFalse(app.buttons["live.approve"].exists)
        XCTAssertFalse(app.buttons["live.cancelRun"].exists)
        XCTAssertEqual(cancelledTexts() - before, 3, "every cancellation is saved; reopening grants no approval")
    }
}
