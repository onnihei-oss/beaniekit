import XCTest

/// Workbench (bk2 S5) Roundtable tests. Run with scripts/test-workbench-ui.sh. The fixture workspace, the production
/// binary and the table fixture (scripted provider, no models, no Keychain) are the same as the classic native suite.
@MainActor
final class WorkbenchRoundtableTests: XCTestCase {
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
        app.launchEnvironment["BEANIEKIT_ROOT"] = workspace
        app.launchEnvironment["BEANIEKIT_FIXTURE_TABLE"] = "1"
        // Tests with "Pause" in the name get the scripted quota pause at call 2; "Slow" ones get slow calls so a run can be watched.
        if name.contains("Pause") { app.launchEnvironment["BEANIEKIT_FIXTURE_TABLE_PAUSE"] = "1" }
        if name.contains("Slow") { app.launchEnvironment["BEANIEKIT_FIXTURE_TABLE_DELAY_MS"] = "900" }
        // Tests with "CodeContext" in the name get the code-context fixture folder instead of the file picker.
        if name.contains("CodeContext") { app.launchEnvironment["BEANIEKIT_FIXTURE_CODE_CONTEXT"] = "1" }
        app.launch()
        XCTAssertTrue(app.buttons["bk.rail.roundtable"].waitForExistence(timeout: 30), app.debugDescription)
    }
    override func tearDownWithError() throws { app.terminate() }

    // MARK: Helpers (copied, not imported: test files stay independent)

    func shot(_ name: String, _ element: XCUIElement? = nil) {
        let attachment = XCTAttachment(screenshot: (element ?? app.windows.firstMatch).screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        print("ROUNDTABLE EVIDENCE [\(name)]")
    }
    func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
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
    func waitGone(_ item: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: item)], timeout: timeout) == .completed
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
    var breadcrumb: XCUIElement { app.staticTexts["bk.breadcrumb"] }
    func expectScreen(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "label == %@ OR value == %@", "Current screen: " + title, "Current screen: " + title)
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: breadcrumb)], timeout: 10), .completed,
                       "breadcrumb \(breadcrumb.label), wanted \(title)", file: file, line: line)
    }
    func revealOnRoundtable(_ item: XCUIElement) {
        let content = app.scrollViews["roundtable.contents"]
        XCTAssertTrue(item.waitForExistence(timeout: 10), app.debugDescription)
        func visible() -> Bool { item.isHittable && content.frame.contains(item.frame) }
        for _ in 0..<15 where !visible() { content.scroll(byDeltaX: 0, deltaY: -150) }
        for _ in 0..<15 where !visible() { content.scroll(byDeltaX: 0, deltaY: 150) }
        XCTAssertTrue(visible(), app.debugDescription)
    }
    /// Scrolls the Table view's main column until the control sits fully inside it.
    @discardableResult func revealOnTable(_ item: XCUIElement) -> XCUIElement {
        let content = app.scrollViews["table.screen"]
        XCTAssertTrue(item.waitForExistence(timeout: 10), app.debugDescription)
        // The question and Convene sit in the composer pinned under the scroll: hittable is enough there.
        func visible() -> Bool { item.isHittable && (["table.brief", "table.suggest", "table.convene", "table.preflight", "table.blocker", "table.openrouter.connect",
                                                      "table.addCodeFiles", "table.addCodeFolder", "table.codeContext.summary", "table.codeContext.review",
                                                      "table.codeContext.clear"].contains(item.identifier) || content.frame.contains(item.frame)) }
        for _ in 0..<20 where !visible() { content.scroll(byDeltaX: 0, deltaY: -200) }
        for _ in 0..<20 where !visible() { content.scroll(byDeltaX: 0, deltaY: 200) }
        XCTAssertTrue(visible(), app.debugDescription)
        return item
    }
    func paths() {
        if !app.textFields["live.claude"].exists { let show = app.buttons["Show executables and limits"]; revealOnRoundtable(show); show.click() }
        revealOnRoundtable(app.textFields["live.claude"]); replace(app.textFields["live.claude"], "/usr/bin/false")
        revealOnRoundtable(app.textFields["live.codex"]); replace(app.textFields["live.codex"], "/usr/bin/false")
    }
    /// Opens a saved fixture session on the Classic side (the same flow as the other suites).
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

    // MARK: Roundtable-specific helpers

    func modeSwitch(_ title: String) -> XCUIElement { element("bk.roundtable.switch").buttons[title] }
    func goToTable() {
        app.buttons["bk.rail.roundtable"].click(); expectScreen("Roundtable")
        clickWhenHittable(modeSwitch("Table")); expectScreen("Table")
        XCTAssertTrue(element("table.screen").waitForExistence(timeout: 10), app.debugDescription)
    }
    func setTableWindow() { resize(to: CGSize(width: 1400, height: 920)) }
    /// The result panel is inline from 1180 pt wide; below that a key shows it as an overlay.
    func openPanelIfHidden() {
        if element("table.panel").exists { return }
        let key = app.buttons["bk.roundtable.panelKey"]
        if key.exists { key.click() }
        XCTAssertTrue(element("table.panel").waitForExistence(timeout: 5), app.debugDescription)
    }
    func runStateText() -> String { let s = element("table.runState"); return s.value as? String ?? s.label }
    func stageLabel(_ stage: String) -> String { element("table.stage.\(stage)").label }
    func historyRowCount() -> Int { app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "table.history.row.")).count }

    /// Types the question, seats a table, convenes, and approves with the existing sheet's own button.
    func conveneAndApprove(_ brief: String) {
        let field = app.textViews["table.brief"]
        revealOnTable(field)
        replace(field, brief)
        revealOnTable(app.buttons["table.suggest"]).click()
        XCTAssertTrue(element("table.preflight").waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(element("table.chair.0").label.hasPrefix("Chair 1, "), element("table.chair.0").label)
        revealOnTable(app.buttons["table.convene"]).click()
        XCTAssertTrue(app.buttons["table.approve"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(app.staticTexts["table.approvalQuestion"].value as? String ?? app.staticTexts["table.approvalQuestion"].label, brief)
        app.buttons["table.approve"].click()
    }
    let question = "Plan the first playable of a small puzzle game in two weeks."

    // MARK: Tests

    /// The table is the Roundtable hero: the rail opens Table, the switch lists Table first, and the seats come before
    /// the question.
    func test00TableHeroIsTheDefault() {
        app.buttons["bk.rail.roundtable"].click(); expectScreen("Table")
        XCTAssertTrue(element("table.screen").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(modeSwitch("Table").value as? String, "Selected")
        XCTAssertLessThan(modeSwitch("Table").frame.minX, modeSwitch("Classic").frame.minX, "Table is listed first")
        let seat = element("table.chair.0"), brief = element("table.brief")
        XCTAssertTrue(seat.waitForExistence(timeout: 10) && brief.exists, app.debugDescription)
        XCTAssertLessThan(seat.frame.minY, brief.frame.minY, "the seats come before the question")
        XCTAssertTrue(element("table.fixtureBanner").exists, "fixture mode always shows its banner")
        shot("Roundtable opens on the table")
        clickWhenHittable(modeSwitch("Classic")); expectScreen("Roundtable")
        XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 10), "Classic stays one click away")
    }

    /// The switch: Classic is unchanged; Table follows the route and the breadcrumb.
    func test01SwitchBetweenClassicAndTable() {
        app.buttons["bk.rail.roundtable"].click(); expectScreen("Roundtable")
        XCTAssertTrue(element("bk.roundtable.switch").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(modeSwitch("Classic").value as? String, "Selected")
        XCTAssertEqual(modeSwitch("Table").value as? String, "Not selected")
        XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 10), "Classic shows the saved-session flow")
        XCTAssertTrue(app.buttons["roundtable.openTable"].exists, "the classic hand-off to the table is unchanged")
        shot("Roundtable Classic with the switch")
        clickWhenHittable(modeSwitch("Table")); expectScreen("Table")
        XCTAssertEqual(modeSwitch("Table").value as? String, "Selected")
        XCTAssertTrue(element("table.screen").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(element("table.fixtureBanner").exists, "fixture mode always shows its banner")
        XCTAssertEqual(app.buttons["bk.rail.roundtable"].value as? String, "Current screen", "Table belongs to the Roundtable rail item")
        for id in ["table.stage.charter", "table.stage.draft", "table.stage.review", "table.stage.gate", "table.stage.challenge",
                   "table.stage.evidence", "table.stage.edit", "table.stage.audit", "table.stage.fix"] {
            XCTAssertTrue(element(id).exists, "the stage bar shows the engine's stage \(id)")
        }
        XCTAssertEqual(stageLabel("draft"), "Draft: not started")
        XCTAssertFalse(element("table.claims").exists, "no claims panel before the edit stage")
        XCTAssertFalse(element("table.screenFace").label.contains("challenge round"), "no challenge round counter before a challenge")
        for absent in ["Findings", "Plan", "Prompt", "Send findings to Work", "Add a note for both"] {
            XCTAssertFalse(app.buttons[absent].exists, "\(absent) is not built")
            XCTAssertFalse(app.staticTexts[absent].exists, "\(absent) is not built")
        }
        shot("Roundtable Table before a run")
        // The column runs on below the window: a static cue says so, and it goes once the last row is in view.
        let more = element("table.moreBelow")
        XCTAssertTrue(more.waitForExistence(timeout: 5), "a cue says more of the Table is below")
        for _ in 0..<12 where more.exists { app.scrollViews["table.screen"].scroll(byDeltaX: 0, deltaY: -500) }
        XCTAssertTrue(waitGone(more, timeout: 5), "the cue goes once the last row has scrolled into view")
        // Classic again through the switch, and through the classic hand-off button.
        clickWhenHittable(modeSwitch("Classic")); expectScreen("Roundtable")
        XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 10))
        revealOnRoundtable(app.buttons["roundtable.openTable"]); app.buttons["roundtable.openTable"].click(); expectScreen("Table")
        XCTAssertEqual(modeSwitch("Table").value as? String, "Selected")
    }

    /// A fixture table through every stage to a result with claims, margin notes and the receipt.
    func test02TableRunReachesResultWithClaimsAndReceiptSlow() {
        setTableWindow()
        app.buttons["bk.rail.roundtable"].click(); expectScreen("Roundtable")
        openFixture("UI fixture — decisions and export")
        clickWhenHittable(modeSwitch("Table")); expectScreen("Table")
        let before = historyRowCount()
        conveneAndApprove(question)
        // While the table works: Pause and Cancel are there, a stage is working, and no spend figure is live.
        XCTAssertTrue(element("table.pauseRun").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(element("table.cancel").exists)
        XCTAssertEqual(runStateText(), "The table is at work")
        let working = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'table.stage.' AND label ENDSWITH 'working now'")).firstMatch
        XCTAssertTrue(working.waitForExistence(timeout: 10), "a stage reads working now while a call runs")
        // The status line says Claude is in the live run: running now while its call is in flight, otherwise seated.
        let claudeRunning = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Claude: running now' OR label BEGINSWITH 'Claude: in a live run'")).firstMatch
        XCTAssertTrue(claudeRunning.waitForExistence(timeout: 5), "status line: Claude is in the live run")
        XCTAssertFalse(element("table.claims").exists, "claims appear only after the edit stage")
        openPanelIfHidden()
        XCTAssertTrue(element("table.budget").exists)
        XCTAssertFalse(element("table.receipt").exists, "the receipt appears when the run ends, not before")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'spent'")).firstMatch.exists, "no live spent-so-far figure")
        shot("Roundtable Table running with the stage bar marching")
        // Through to the result.
        XCTAssertTrue(element("table.result").waitForExistence(timeout: 120), app.debugDescription)
        XCTAssertEqual(runStateText(), "Finished")
        XCTAssertTrue(waitGone(claudeRunning, timeout: 10), "after the run the status line is back to the on-disk facts")
        for stage in ["charter", "draft", "review", "gate", "challenge", "edit", "audit"] {
            XCTAssertTrue(stageLabel(stage).hasSuffix("done"), "\(stage): \(stageLabel(stage))")
        }
        XCTAssertTrue(stageLabel("evidence").contains("skipped"), "the engine skips evidence: \(stageLabel("evidence"))")
        XCTAssertTrue(element("table.screenFace").label.contains("challenge round 1 of "), "the fixture drafters disagree, so a challenge round was held: \(element("table.screenFace").label)")
        // Claims panel: the four real marks by their own names, dissent as margin notes.
        openPanelIfHidden()
        XCTAssertTrue(element("table.claims").waitForExistence(timeout: 10), app.debugDescription)
        for mark in ["verifiedSource", "reasoned", "agreedUnverified", "notVerified"] { XCTAssertTrue(element("table.claims.\(mark)").exists, mark) }
        XCTAssertTrue(element("table.claims.reasoned").label.hasPrefix("Reasoned"))
        XCTAssertTrue(element("table.claims.agreedUnverified").label.hasPrefix("Agreed, not verified"))
        XCTAssertTrue(element("table.marginNote.0").exists, "the two strongest drafts disagree in the fixture")
        XCTAssertTrue(element("table.claims.margin").exists)
        XCTAssertTrue(element("table.receipt").exists, "the receipt replaces the caps after the run")
        XCTAssertTrue(element("table.receipt").label.contains("calls"), element("table.receipt").label)
        XCTAssertTrue(app.buttons["table.copy"].exists); XCTAssertTrue(app.buttons["table.export"].exists)
        XCTAssertFalse(app.buttons["table.confirmDecision"].isEnabled, "fixture output cannot be confirmed")
        XCTAssertFalse(app.buttons["table.save"].isEnabled, "fixture output cannot be saved to the project")
        XCTAssertTrue(element("table.fixtureRefusal").exists)
        XCTAssertFalse(app.buttons["table.approve"].exists, "the approval is consumed")
        XCTAssertEqual(historyRowCount(), before + 1, "the run is listed in the history")
        shot("Roundtable Table result with claims, margin note and receipt")
        for id in ["table.stage.fix"] { XCTAssertTrue(element(id).exists) }
        let scroll = app.scrollViews["table.screen"]
        for _ in 0..<4 { scroll.scroll(byDeltaX: 0, deltaY: -500) }
        shot("Roundtable Table result document")
    }

    /// The scripted quota pause: the existing sheet appears with its three choices; Wait carries the run to the end.
    func test03PauseSheetThenResumeToTheEnd() {
        setTableWindow()
        app.buttons["bk.rail.roundtable"].click(); expectScreen("Roundtable")
        openFixture("UI fixture — decisions and export")
        clickWhenHittable(modeSwitch("Table")); expectScreen("Table")
        conveneAndApprove(question)
        let wait = app.buttons["table.pause.wait"]
        XCTAssertTrue(wait.waitForExistence(timeout: 60), app.debugDescription)
        XCTAssertTrue(app.buttons["table.pause.drop"].exists); XCTAssertTrue(app.buttons["table.pause.swap"].exists)
        shot("Roundtable Table paused: the existing pause sheet")
        // Decide later keeps the pause visible in the bar and the stage that stopped reads as stopped.
        app.buttons["table.pause.later"].click()
        XCTAssertTrue(waitGone(wait))
        XCTAssertEqual(runStateText(), "Paused: a seat needs a decision")
        XCTAssertTrue(element("table.pause.open").waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'table.stage.' AND label ENDSWITH 'stopped'")).firstMatch.exists, "the stopped stage says stopped")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'table.stage.' AND label ENDSWITH 'working now'")).firstMatch.exists)
        shot("Roundtable Table paused, decision postponed")
        element("table.pause.open").click()
        XCTAssertTrue(wait.waitForExistence(timeout: 10)); wait.click()
        XCTAssertTrue(element("table.result").waitForExistence(timeout: 90), app.debugDescription)
        XCTAssertEqual(runStateText(), "Finished")
        XCTAssertTrue(element("table.marginNote.0").exists)
    }

    /// Pause and Resume by the owner, then Cancel: the controls are the existing ones with the existing words.
    func test04OwnerHoldsThenResumesAndCancelsSlow() {
        setTableWindow()
        app.buttons["bk.rail.roundtable"].click(); expectScreen("Roundtable")
        openFixture("UI fixture — comparison")
        clickWhenHittable(modeSwitch("Table")); expectScreen("Table")
        conveneAndApprove(question)
        let pause = element("table.pauseRun")
        XCTAssertTrue(pause.waitForExistence(timeout: 10), app.debugDescription)
        pause.click()
        let resume = app.buttons["table.resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 60), app.debugDescription)
        XCTAssertEqual(runStateText(), "Paused by you")
        XCTAssertFalse(element("table.pauseRun").exists)
        shot("Roundtable Table paused by the owner")
        resume.click()
        XCTAssertTrue(element("table.cancel").waitForExistence(timeout: 10), "the resumed run can be cancelled")
        element("table.cancel").click()
        XCTAssertTrue(waitGone(element("table.cancel"), timeout: 30), app.debugDescription)
        XCTAssertEqual(runStateText(), "Cancelled")
        XCTAssertFalse(app.buttons["table.pauseRun"].exists)
        XCTAssertFalse(element("table.result").exists)
        XCTAssertTrue(element("table.runSummary").waitForExistence(timeout: 10), "a cancelled run says what stopped it and what to do")
        // Static text carries its words in `value` on macOS, sometimes in `label`.
        let summary = element("table.runSummary")
        let words = summary.label + " " + ((summary.value as? String) ?? "")
        XCTAssertTrue(words.contains("You cancelled this run."), words)
        // A call the Cancel cut off is "stopped by you" on the receipt, never a failed call.
        if element("table.receipt").exists {
            let receipt = element("table.receipt").label
            XCTAssertFalse(receipt.contains("failed: "), receipt)
        }
        shot("Roundtable Table cancelled")
    }

    /// History lists runs; an older run is read-only; the newest is live again after clicking it.
    func test05HistoryShowsAnOlderRunReadOnly() {
        setTableWindow()
        app.buttons["bk.rail.roundtable"].click(); expectScreen("Roundtable")
        openFixture("UI fixture — comparison")
        clickWhenHittable(modeSwitch("Table")); expectScreen("Table")
        let before = historyRowCount()
        conveneAndApprove(question)
        XCTAssertTrue(element("table.result").waitForExistence(timeout: 90), app.debugDescription)
        openPanelIfHidden()
        XCTAssertEqual(historyRowCount(), before + 1)
        revealOnTable(app.buttons["table.convene"]).click()
        XCTAssertTrue(app.buttons["table.approve"].waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["table.approve"].click()
        let newest = app.buttons["table.history.row.\(before + 2)"]
        XCTAssertTrue(newest.waitForExistence(timeout: 90), app.debugDescription)
        XCTAssertTrue(waitGone(element("table.cancel"), timeout: 90))
        XCTAssertEqual(historyRowCount(), before + 2, "two runs are listed after the second run")
        XCTAssertFalse(element("table.olderRun").exists, "the newest run is not read-only")
        let older = app.buttons["table.history.row.\(before + 1)"]
        XCTAssertTrue(older.label.hasPrefix("Run \(before + 1), finished"), older.label)
        older.click()
        XCTAssertTrue(element("table.olderRun").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(element("table.result").exists, "the older run's result is shown")
        XCTAssertFalse(app.buttons["table.pauseRun"].exists); XCTAssertFalse(app.buttons["table.resume"].exists)
        shot("Roundtable Table history: an older run shown read-only")
        newest.click()
        XCTAssertTrue(waitGone(element("table.olderRun")), app.debugDescription)
    }

    /// Classic still opens in the Workbench and reruns its fixture flow with the same approval and the same saved data.
    func test06ClassicStillRunsItsFixtureFlow() {
        app.buttons["bk.rail.roundtable"].click(); expectScreen("Roundtable")
        XCTAssertEqual(modeSwitch("Classic").value as? String, "Selected")
        openFixture("UI fixture — cancel and quit")
        let cancelled = { self.app.staticTexts.containing(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "Cancelled. An in-flight", "Cancelled. An in-flight")).count }
        let before = cancelled()
        paths()
        revealOnRoundtable(app.buttons["live.review"]); app.buttons["live.review"].click()
        XCTAssertTrue(app.buttons["live.approve"].waitForExistence(timeout: 5), "the approval sheet is the existing one")
        shot("Roundtable Classic approval sheet")
        app.buttons["live.approve"].click()
        XCTAssertTrue(app.buttons["live.cancelRun"].waitForExistence(timeout: 5), app.debugDescription)
        shot("Roundtable Classic with a fixture run live")
        app.buttons["live.cancelRun"].click()
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in cancelled() == before + 1 }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [saved], timeout: 15), .completed, "the cancellation is saved as before")
        XCTAssertFalse(app.buttons["live.approve"].exists)
    }

    /// Minimum window: the Table view fits, and the result panel is behind its key below 1180 pt.
    func test07MinimumWindowSize() {
        app.buttons["bk.rail.roundtable"].click(); expectScreen("Roundtable")
        clickWhenHittable(modeSwitch("Table")); expectScreen("Table")
        resize(to: CGSize(width: 1280, height: 800))
        resize(to: CGSize(width: 900, height: 600))
        let window = app.windows.firstMatch
        XCTAssertEqual(window.frame.width, 980, accuracy: 2, "minimum width stays 980")
        XCTAssertTrue(element("table.screen").waitForExistence(timeout: 10))
        XCTAssertFalse(element("table.panel").exists, "below 1180 the result panel is hidden")
        let key = app.buttons["bk.roundtable.panelKey"]
        XCTAssertTrue(key.waitForExistence(timeout: 5), "a key shows the panel")
        shot("Roundtable Table at the minimum window size")
        key.click()
        XCTAssertTrue(element("table.panel").waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(element("table.budget").exists)
        XCTAssertTrue(app.buttons["bk.roundtable.panelClose"].exists, "the overlay panel has its own close key")
        shot("Roundtable Table at the minimum window size, result panel open")
        key.click()
        XCTAssertTrue(waitGone(element("table.panel")))
    }

    // MARK: Code context

    func text(_ id: String) -> String {
        let item = element(id)
        if let value = item.value as? String, !value.isEmpty { return value }
        return item.label
    }
    /// Scrolls the code-context sheet until the item exists and is inside it (macOS hides off-screen rows from XCTest).
    func revealInSheet(_ id: String) {
        let scroll = app.scrollViews["table.codeContext.scroll"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 15), app.debugDescription)
        let item = element(id)
        for _ in 0..<20 where !(item.exists && scroll.frame.intersects(item.frame)) { scroll.scroll(byDeltaX: 0, deltaY: -200) }
        XCTAssertTrue(item.waitForExistence(timeout: 5), "\(id) not found in the sheet: \(app.debugDescription)")
    }
    func scrollSheetToTop() { let scroll = app.scrollViews["table.codeContext.scroll"]; for _ in 0..<10 { scroll.scroll(byDeltaX: 0, deltaY: 400) } }
    func seatTableWithQuestion() {
        setTableWindow()
        goToTable()
        let field = app.textViews["table.brief"]
        revealOnTable(field); replace(field, question)
        revealOnTable(app.buttons["table.suggest"]).click()
        XCTAssertTrue(element("table.preflight").waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(text("table.codeContext.summary"), "Code context: none")
    }

    /// Folder mode on the fixture folder: the exact numbered pack, what was left out and why, who receives it, the size
    /// and token line and the storage note; search; then a fixture run whose result lists the shared files.
    func test08CodeContextFolderReachesTheSharedFilesList() {
        seatTableWithQuestion()
        revealOnTable(app.buttons["table.addCodeFolder"]).click()
        XCTAssertTrue(element("table.codeContext.sheet").waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(element("table.codeContext.text").waitForExistence(timeout: 15), app.debugDescription)
        let pack = text("table.codeContext.text")
        XCTAssertTrue(pack.hasPrefix("CODE CONTEXT\n"), pack)
        XCTAssertTrue(pack.contains("Scope: the whole project folder, 3 files, every one in full."), pack)
        XCTAssertTrue(pack.contains("BEGIN FILE main.gd · lines 1–10 of 10 · sha256 "), pack)
        XCTAssertTrue(pack.contains("\n  1| extends Node\n  2| class_name Game\n"), pack)
        XCTAssertTrue(pack.contains("\n  1| END FILE main.gd\n"), "a file's own END FILE line stays numbered")
        XCTAssertTrue(pack.hasSuffix("\nEND CODE CONTEXT"), pack)
        XCTAssertTrue(text("table.codeContext.folderStatus").contains("The whole folder fits: 3 files"), text("table.codeContext.folderStatus"))
        let leftOut = text("table.codeContext.leftOut")
        for line in [".env: secret check: .env file", "notes.txt: secret check: line 1 looks like a GitHub token", "art/icon.png: binary file type"] {
            XCTAssertTrue(leftOut.contains(line), leftOut)
        }
        revealInSheet("table.codeContext.recipient.0")
        let recipients = (0..<6).map { "table.codeContext.recipient.\($0)" }.filter { element($0).exists }.map(text)
        XCTAssertTrue(recipients.contains { $0.contains("subscription") }, "\(recipients)")
        XCTAssertTrue(recipients.contains { $0.contains("zero data retention") }, "OpenRouter seats show their retention status: \(recipients)")
        revealInSheet("table.codeContext.size")
        let size = text("table.codeContext.size")
        XCTAssertTrue(size.contains("bytes as sent") && size.contains("tokens per call") && size.contains("calls"), size)
        revealInSheet("table.codeContext.storage")
        XCTAssertTrue(text("table.codeContext.storage").contains("local-data/roundtable/team-turns/"))
        revealInSheet("table.codeContext.search")
        shot("Code context sheet, folder mode")
        let search = element("table.codeContext.search")
        search.click(); search.typeText("func")
        XCTAssertTrue(element("table.codeContext.matches").waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(text("table.codeContext.matches"), "3 lines match")
        XCTAssertTrue(text("table.codeContext.text").contains("func _ready():"), text("table.codeContext.text"))
        XCTAssertFalse(text("table.codeContext.text").contains("class_name Game"), "the search shows only the matching lines")
        shot("Code context sheet, search")
        app.buttons["table.codeContext.use"].click()
        XCTAssertTrue(waitGone(element("table.codeContext.sheet")), app.debugDescription)
        XCTAssertTrue(text("table.codeContext.summary").hasPrefix("Code context: whole folder, 3 files · "), text("table.codeContext.summary"))
        XCTAssertTrue(text("table.preflight").contains("code context ~"), text("table.preflight"))
        revealOnTable(app.buttons["table.convene"]).click()
        XCTAssertTrue(app.buttons["table.approve"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(text("table.approvalContext").contains("sent with every call"), text("table.approvalContext"))
        shot("Approval with code context")
        app.buttons["table.approve"].click()
        XCTAssertTrue(element("table.result").waitForExistence(timeout: 120), app.debugDescription)
        let shared = element("table.sharedFiles")
        revealOnTable(shared)
        XCTAssertTrue(text("table.sharedFiles").contains("main.gd · lines 1–10 of 10 · sha256 "), text("table.sharedFiles"))
        XCTAssertTrue(text("table.sharedFiles").contains("ui/menu.gd · lines 1–5 of 5"), text("table.sharedFiles"))
        XCTAssertEqual(text("table.codeContext.summary").hasPrefix("Code context: whole folder"), true, "the context stays for the next run")
        shot("Result lists the shared files")
    }

    /// Picked files: both files with relative labels, a line range narrows the exact text, Use, Review, Remove.
    func test09CodeContextPickedFilesRangeReviewAndRemove() {
        seatTableWithQuestion()
        revealOnTable(app.buttons["table.addCodeFiles"]).click()
        XCTAssertTrue(element("table.codeContext.sheet").waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(element("table.codeContext.file.0").waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(element("table.codeContext.file.1").exists)
        revealInSheet("table.codeContext.text")
        var pack = text("table.codeContext.text")
        XCTAssertTrue(pack.contains("BEGIN FILE main.gd · lines 1–10 of 10") && pack.contains("BEGIN FILE ui/menu.gd · lines 1–5 of 5"), pack)
        XCTAssertTrue(pack.contains("Scope: 2 owner-picked files, not the whole project."), pack)
        scrollSheetToTop()
        let first = element("table.codeContext.first.0")
        XCTAssertTrue(first.waitForExistence(timeout: 5), app.debugDescription)
        first.click(); first.typeKey("a", modifierFlags: .command); first.typeText("6\r")
        XCTAssertTrue(element("table.codeContext.sheet").exists, "Return in a line field does not use the context")
        let narrowed = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "BEGIN FILE main.gd · lines 6–10 of 10", "BEGIN FILE main.gd · lines 6–10 of 10")
        revealInSheet("table.codeContext.text")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: narrowed, object: element("table.codeContext.text"))], timeout: 10), .completed,
                       text("table.codeContext.text"))
        pack = text("table.codeContext.text")
        XCTAssertFalse(pack.contains("  1| extends Node"), "lines outside the range are not shared")
        XCTAssertTrue(pack.contains("In full: main.gd (lines 6–10), ui/menu.gd"), pack)
        shot("Code context sheet, picked files with a range")
        app.buttons["table.codeContext.use"].click()
        XCTAssertTrue(waitGone(element("table.codeContext.sheet")), app.debugDescription)
        XCTAssertTrue(text("table.codeContext.summary").hasPrefix("Code context: 2 files · "), text("table.codeContext.summary"))
        revealOnTable(app.buttons["table.codeContext.review"]).click()
        XCTAssertTrue(element("table.codeContext.sheet").waitForExistence(timeout: 10))
        revealInSheet("table.codeContext.text")
        XCTAssertTrue(text("table.codeContext.text").contains("lines 6–10 of 10"), "Review reopens what is set")
        app.buttons["table.codeContext.remove"].click()
        XCTAssertTrue(waitGone(element("table.codeContext.sheet")), app.debugDescription)
        XCTAssertEqual(text("table.codeContext.summary"), "Code context: none")
        XCTAssertFalse(text("table.preflight").contains("code context"), text("table.preflight"))
    }
}
