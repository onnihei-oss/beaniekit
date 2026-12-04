import XCTest

@MainActor
final class NativeScreenTests: XCTestCase {
    var app: XCUIApplication!
    let workspace = "__BEANIEKIT_UI_FIXTURE_ROOT__"
    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-bk.roundtable.mode", "classic"]  // no "Reopen windows?" alert after an earlier crash
        app.launchEnvironment["BEANIEKIT_ROOT"] = workspace
        if ["test14", "test15", "test16", "test17", "test18"].contains(where: { name.contains($0) }) { app.launchEnvironment["BEANIEKIT_FIXTURE_TABLE"] = "1" }
        if ["test15", "test16", "test17"].contains(where: { name.contains($0) }) { app.launchEnvironment["BEANIEKIT_FIXTURE_TABLE_PAUSE"] = "1" }
        app.launch()
        XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 20), app.debugDescription)
    }
    override func tearDownWithError() throws { app.terminate() }
    func replace(_ element: XCUIElement, _ value: String) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), app.debugDescription)
        element.click(); element.typeKey("a", modifierFlags: .command); element.typeText(value)
        XCTAssertEqual(element.value as? String, value, "Stop before approval if field entry failed")
    }
    func paths() {
        app.buttons["Show executables and limits"].click()
        replace(app.textFields["live.claude"], "/usr/bin/false")
        replace(app.textFields["live.codex"], "/usr/bin/false")
        XCTAssertEqual(app.textFields["live.claude"].value as? String, "/usr/bin/false")
        XCTAssertEqual(app.textFields["live.codex"].value as? String, "/usr/bin/false")
    }
    func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        print("UI EVIDENCE [\(name)]\n\(app.debugDescription)")
    }
    /// Waits for the control to exist and be hittable (the first launch is slow), then clicks it.
    func clickWhenHittable(_ item: XCUIElement, timeout: TimeInterval = 20) {
        XCTAssertTrue(item.waitForExistence(timeout: timeout), app.debugDescription)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: item)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: timeout), .completed, "not hittable: \(item)")
        item.click()
    }
    /// Scrolls the Roundtable screen until the control can be clicked.
    func revealOnRoundtable(_ item: XCUIElement) {
        let content = app.scrollViews["roundtable.contents"]
        XCTAssertTrue(item.waitForExistence(timeout: 10), app.debugDescription)
        // Fully inside the content area: a control on its edge can report hittable while the click lands on the dock below.
        func visible() -> Bool { item.isHittable && content.frame.contains(item.frame) }
        for _ in 0..<15 where !visible() { content.scroll(byDeltaX: 0, deltaY: -150) }
        for _ in 0..<15 where !visible() { content.scroll(byDeltaX: 0, deltaY: 150) }
        XCTAssertTrue(visible(), app.debugDescription)
    }
    func openFixture(_ title: String) {
        let history = app.scrollViews["session.history"]
        // The click can land while the window is still busy (first launch, or a sheet closing): retry up to twice.
        for attempt in 0..<3 {
            // The button sits at the top of the screen: scroll back up if an earlier step left the screen scrolled down.
            let content = app.scrollViews["roundtable.contents"], openSaved = app.buttons["Open saved…"]
            if openSaved.waitForExistence(timeout: 20) {
                for _ in 0..<15 where !(openSaved.isHittable && content.frame.contains(openSaved.frame)) { content.scroll(byDeltaX: 0, deltaY: 300) }
            }
            clickWhenHittable(openSaved)
            if history.waitForExistence(timeout: attempt == 2 ? 10 : 6) { break }
        }
        XCTAssertTrue(history.waitForExistence(timeout: 10), app.debugDescription)
        let label = "Open " + title
        let open = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", label, label + " and discard edits")).firstMatch
        // The list is lazy: wait for its first rows, then scroll until the target is built and visible.
        XCTAssertTrue(history.buttons.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        // Fully inside the list and hittable: a half-clipped row can take the click at its clipped edge.
        func visible() -> Bool { open.exists && open.isHittable && history.frame.contains(open.frame) }
        // The last row can sit partly under the sheet's own buttons even at the end of the list; hittable is then enough.
        func reachable() -> Bool { visible() || (open.exists && open.isHittable && open.frame.midY < history.frame.maxY + 30) }
        for _ in 0..<40 where !visible() { history.scroll(byDeltaX: 0, deltaY: -150) }
        for _ in 0..<80 where !reachable() { history.scroll(byDeltaX: 0, deltaY: 150) }
        XCTAssertTrue(reachable(), "row \(open.exists) \(open.frame) hittable \(open.isHittable) list \(history.frame) " + app.debugDescription)
        open.click()
        XCTAssertTrue(app.buttons["Save as new"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(app.textFields["Session title"].value as? String, title)
    }
    func test00QuestionAndNotesAcceptKeyboardFocus() {
        openFixture("UI fixture — editor focus")
        replace(app.textViews["Planning question"], "Focus preserves this exact question.")
        replace(app.textViews["Session notes"], "First line\nSecond line")
        app.buttons["Save session"].click()
        shot("Question and notes accept focus and preserve typed text")
    }
    func test01ApprovalCancelAndLongQuestion() {
        openFixture("UI fixture — approval cancelled")
        let question = "LOCAL UI TEST — no provider calls. " + String(repeating: "Preserve this exact planning question. ", count: 100)
        paths()
        app.buttons["live.review"].click()
        XCTAssertTrue(app.buttons["live.approve"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(app.staticTexts["live.reviewQuestion"].value as? String ?? app.staticTexts["live.reviewQuestion"].label, question)
        XCTAssertTrue(app.staticTexts["live.reviewLimits"].exists)
        XCTAssertTrue(app.staticTexts["live.reviewTokenLimit"].exists)
        XCTAssertTrue(app.buttons["live.approve"].isHittable)
        XCTAssertTrue(app.buttons["live.cancelApproval"].isHittable)
        shot("Long question — action buttons remain reachable")
        app.buttons["live.cancelApproval"].click()
        XCTAssertFalse(app.buttons["live.approve"].exists)
        XCTAssertFalse(app.buttons["live.cancelRun"].exists)
        app.buttons["live.review"].click()
        XCTAssertTrue(app.buttons["live.approve"].waitForExistence(timeout: 5))
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        XCTAssertFalse(app.buttons["live.approve"].exists)
        shot("Approval cancelled — no run")
    }
    func test02ApproveNonProviderFailureAndReopen() {
        openFixture("UI fixture — blocked auth")
        paths(); app.buttons["live.review"].click()
        XCTAssertTrue(app.buttons["live.approve"].waitForExistence(timeout: 5))
        let reviewedPaths = app.staticTexts["live.reviewExecutables"]
        XCTAssertEqual(reviewedPaths.value as? String ?? reviewedPaths.label, "Claude: /usr/bin/false\nCodex: /usr/bin/false")
        shot("Review exact question paths and limits")
        app.buttons["live.approve"].click()
        let failure = app.staticTexts.containing(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "claude subscription authentication check failed", "claude subscription authentication check failed")).firstMatch
        XCTAssertTrue(failure.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.buttons["live.approve"].exists)
        XCTAssertFalse(app.buttons["live.cancelRun"].exists)
        shot("Approval consumed — zero provider turns")
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 10))
        openFixture("UI fixture — blocked auth")
        XCTAssertTrue(failure.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["live.approve"].exists)
        shot("Failed result reopened without approval")
    }
    func test03SavedRealRepliesExpandAndReopen() {
        openFixture("UI fixture — saved real council")
        let roles = ["Independent product proposal", "Independent engineering proposal", "Critical review", "Decision brief"]
        for role in roles {
            let button = app.buttons["live.reply." + role]
            XCTAssertTrue(button.waitForExistence(timeout: 5), app.debugDescription)
            revealOnRoundtable(button); button.click()
        }
        XCTAssertFalse(app.buttons["live.approve"].exists)
        XCTAssertFalse(app.buttons["live.cancelRun"].exists)
        shot("Four saved real replies expanded — no new run")
        for role in roles.reversed() { app.buttons["live.reply." + role].click() }
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 10))
        openFixture("UI fixture — saved real council")
        XCTAssertTrue(app.buttons["live.reply.Decision brief"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["live.approve"].exists)
        XCTAssertFalse(app.buttons["live.cancelRun"].exists)
        shot("Saved council reopened after quit — fresh approval required")
    }
    func test04CancelRunningFixtureAndNormalQuit() {
        openFixture("UI fixture — cancel and quit")
        paths()
        func approve() {
            app.buttons["live.review"].click()
            XCTAssertTrue(app.buttons["live.approve"].waitForExistence(timeout: 5))
            let field = app.staticTexts["live.reviewExecutables"]
            XCTAssertEqual(field.value as? String ?? field.label, "Claude: /usr/bin/false\nCodex: /usr/bin/false")
            app.buttons["live.approve"].click()
            XCTAssertTrue(app.buttons["live.cancelRun"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["live.review"].isEnabled)
        }
        approve()
        shot("Paused local run — inputs locked and Cancel available")
        app.buttons["live.cancelRun"].click()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "Cancelled. An in-flight", "Cancelled. An in-flight")).firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["live.approve"].exists)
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
        XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 10))
        openFixture("UI fixture — cancel and quit")
        XCTAssertFalse(app.buttons["live.approve"].exists)
        XCTAssertFalse(app.buttons["live.cancelRun"].exists)
        XCTAssertEqual(app.staticTexts.containing(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "Cancelled. An in-flight", "Cancelled. An in-flight")).count, 2)
        shot("Normal Quit saved both cancellations — reopening grants no approval")
    }
    func test05DecisionCancelConfirmAndNormalQuitReopen() {
        openFixture("UI fixture — decision capture")
        app.buttons["decision.capture"].click()
        XCTAssertTrue(app.buttons["decision.confirm"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["decision.confirm"].isEnabled)
        replace(app.textViews["decision.choice"], "Discard this unconfirmed choice")
        app.buttons["decision.cancel"].click()
        XCTAssertFalse(app.buttons["decision.show"].exists)
        app.buttons["decision.capture"].click()
        replace(app.textViews["decision.choice"], "Build reviewed Markdown export next.")
        replace(app.textViews["decision.rationale"], "Keep planning durable.\nNo execution permission.")
        replace(app.textViews["decision.dissent"], "Streaming can wait.")
        replace(app.textViews["decision.nextSteps"], "Review exported text before sharing.")
        shot("Decision form — owner confirmation required")
        app.buttons["decision.confirm"].click()
        XCTAssertTrue(app.buttons["decision.show"].waitForExistence(timeout: 8), app.debugDescription)
        revealOnRoundtable(app.buttons["decision.show"]); app.buttons["decision.show"].click()
        revealOnRoundtable(app.staticTexts["decision.savedChoice"])
        XCTAssertEqual(app.staticTexts["decision.savedChoice"].value as? String ?? app.staticTexts["decision.savedChoice"].label, "Build reviewed Markdown export next.")
        XCTAssertFalse(app.buttons["live.approve"].exists)
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        app.launch()
        XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 10))
        openFixture("UI fixture — decision capture")
        revealOnRoundtable(app.buttons["decision.show"]); app.buttons["decision.show"].click()
        revealOnRoundtable(app.staticTexts["decision.savedChoice"])
        XCTAssertEqual(app.staticTexts["decision.savedChoice"].value as? String ?? app.staticTexts["decision.savedChoice"].label, "Build reviewed Markdown export next.")
        XCTAssertFalse(app.buttons["live.approve"].exists)
        shot("Confirmed decision reopened — no execution approval")
    }
    func test06ReviewedMarkdownExportSaveCancelAndContent() throws {
        openFixture("UI fixture — decisions and export")
        let destination = URL(fileURLWithPath: workspace).appendingPathComponent("reviewed-export.md")
        app.buttons["export.open"].click()
        let preview = app.staticTexts["export.preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        func text() -> String { preview.value as? String ?? preview.label }
        app.buttons["export.cancel"].click()
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        app.buttons["export.open"].click()
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertTrue(text().contains("Keep BeanieKit planning local."))
        XCTAssertFalse(text().contains("LOCAL_PRIVATE_NOTES_SENTINEL"))
        app.checkBoxes["export.notes"].click()
        XCTAssertTrue(text().contains("LOCAL_PRIVATE_NOTES_SENTINEL"))
        app.checkBoxes["export.notes"].click()
        app.checkBoxes["export.replies"].click()
        XCTAssertTrue(text().contains("Replies omitted by export choice."))
        app.checkBoxes["export.replies"].click()
        let reviewed = text()
        shot("Exact Markdown review — notes excluded and saved replies included")
        app.buttons["export.save"].click()
        let panel = app.dialogs["save-panel"]
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        panel.buttons["CancelButton"].click()
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertTrue(app.buttons["export.save"].exists)
        app.buttons["export.save"].click()
        app.typeKey("g", modifierFlags: [.command, .shift])
        let folder = panel.textFields["PathTextField"]
        XCTAssertTrue(folder.waitForExistence(timeout: 5), app.debugDescription)
        replace(folder, workspace)
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: panel.sheets["GoToWindow"])
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 5), .completed)
        let name = panel.textFields["saveAsNameTextField"]
        replace(name, "reviewed-export.md")
        panel.buttons["OKButton"].click()
        XCTAssertTrue(app.staticTexts["export.saved"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(try Data(contentsOf: destination), Data(reviewed.utf8))
        XCTAssertFalse(reviewed.contains("LOCAL_PRIVATE_NOTES_SENTINEL"))
        XCTAssertFalse(reviewed.contains("/usr/bin/false"))
        XCTAssertFalse(app.buttons["live.approve"].exists)
        shot("Markdown saved exactly as reviewed — no model calls")
        app.buttons["export.cancel"].click()
    }

    func test07SavedProposalsCompareExactlyAndReopenWithoutApproval() throws {
        openFixture("UI fixture — saved real council")
        let originalFile = URL(fileURLWithPath: workspace).appendingPathComponent("qa/live-evidence/native-live-result.json")
        let original = try JSONSerialization.jsonObject(with: Data(contentsOf: originalFile)) as! [String: Any]
        let turns = original["turns"] as! [[String: Any]]
        let database = URL(fileURLWithPath: workspace).appendingPathComponent("local-data/roundtable/sessions.sqlite")
        let before = try Data(contentsOf: database)
        func verify() {
            app.buttons["comparison.open"].click()
            let left = app.staticTexts["comparison.left.response"], right = app.staticTexts["comparison.right.response"]
            XCTAssertTrue(left.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertEqual(left.value as? String ?? left.label, turns[0]["response"] as? String)
            XCTAssertEqual(right.value as? String ?? right.label, turns[1]["response"] as? String)
            XCTAssertLessThan(left.frame.maxX, right.frame.minX)
            let question = app.staticTexts["comparison.question"]
            XCTAssertEqual(question.value as? String ?? question.label, original["question"] as? String)
            XCTAssertTrue(app.buttons["comparison.close"].isHittable)
            XCTAssertFalse(app.buttons["live.approve"].exists)
        }
        verify(); shot("Saved genuine independent proposals side by side — exact text and provenance")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        XCTAssertFalse(app.buttons["comparison.close"].exists)
        XCTAssertEqual(try Data(contentsOf: database), before, "Comparison must not save or alter session data")
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10)); app.launch()
        XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 10))
        openFixture("UI fixture — saved real council")
        verify(); shot("Saved proposal comparison reopened — fresh live approval still required")
        app.buttons["comparison.close"].click()
    }
    func test08ComparisonRunSelectionIndependentScrollingMissingAndEmpty() {
        openFixture("UI fixture — comparison")
        replace(app.textViews["Planning question"], "Unsaved new question must not replace the saved run question.")
        app.buttons["comparison.open"].click()
        let picker = app.popUpButtons["comparison.run"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertTrue((picker.value as? String ?? "").hasPrefix("Run 1"), app.debugDescription)
        func select(_ index: Int) {
            picker.click()
            app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@ OR label BEGINSWITH %@", "Run \(index) ·", "Run \(index) ·")).firstMatch.click()
        }
        select(2)
        let left = app.staticTexts["comparison.left.response"], right = app.staticTexts["comparison.right.response"]
        XCTAssertTrue((left.value as? String ?? left.label).contains("LOCAL LONG PRODUCT END"))
        XCTAssertTrue((right.value as? String ?? right.label).contains("LOCAL LONG ENGINEERING END"))
        XCTAssertTrue((app.staticTexts["comparison.right.state"].value as? String ?? app.staticTexts["comparison.right.state"].label).contains("failed"))
        XCTAssertEqual(app.staticTexts["comparison.question"].value as? String ?? app.staticTexts["comparison.question"].label, "LOCAL COMPARISON FIXTURE — long saved replies")
        let leftBefore = left.frame, rightBefore = right.frame
        app.scrollViews["comparison.left.scroll"].scroll(byDeltaX: 0, deltaY: -1500)
        XCTAssertLessThan(left.frame.minY, leftBefore.minY)
        XCTAssertEqual(right.frame, rightBefore, "Scrolling one proposal must not move the other")
        let leftAfter = left.frame
        app.scrollViews["comparison.right.scroll"].scroll(byDeltaX: 0, deltaY: -1500)
        XCTAssertLessThan(right.frame.minY, rightBefore.minY)
        XCTAssertEqual(left.frame, leftAfter)
        XCTAssertTrue(app.buttons["comparison.close"].isHittable)
        shot("Long partial saved proposals scroll independently with controls pinned")
        select(3)
        XCTAssertTrue(app.staticTexts["comparison.right.missing"].exists)
        XCTAssertFalse(app.staticTexts["comparison.right.response"].exists)
        shot("Missing independent proposal is explicit — no critique substitution")
        app.buttons["comparison.close"].click()
        XCTAssertEqual(app.textViews["Planning question"].value as? String, "Unsaved new question must not replace the saved run question.")
        XCTAssertFalse(app.buttons["live.approve"].exists)
        openFixture("UI fixture — editor focus")
        app.buttons["comparison.open"].click()
        XCTAssertTrue(app.staticTexts["comparison.empty"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.popUpButtons["comparison.run"].exists)
        shot("No saved replies — comparison remains local and does not start a run")
        app.buttons["comparison.close"].click()
    }
    func test09LocalReadinessIsMetadataOnlyAndRestoresNoApproval() throws {
        openFixture("UI fixture — editor focus")
        let question = app.textViews["Planning question"].value as? String
        let database = URL(fileURLWithPath: workspace).appendingPathComponent("local-data/roundtable/sessions.sqlite")
        let before = try Data(contentsOf: database)
        revealOnRoundtable(app.buttons["local.open"]); app.buttons["local.open"].click()
        let check = app.buttons["local.check"]
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["local.ollama"].value as? String ?? app.staticTexts["local.ollama"].label, "Not checked")
        XCTAssertFalse(app.buttons["local.review"].isEnabled)
        XCTAssertFalse(app.buttons["local.approve"].exists)
        check.click()
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: check)
        XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: 20), .completed)
        XCTAssertNotEqual(app.staticTexts["local.ollama"].value as? String ?? app.staticTexts["local.ollama"].label, "Not checked")
        XCTAssertFalse(app.buttons["local.review"].isEnabled, "No model was selected; metadata must never authorize inference")
        XCTAssertFalse(app.buttons["local.approve"].exists); XCTAssertFalse(app.buttons["live.approve"].exists)
        shot("Local AI readiness — metadata only and no model selected")
        app.buttons["local.close"].click()
        XCTAssertEqual(app.textViews["Planning question"].value as? String, question)
        XCTAssertEqual(try Data(contentsOf: database), before)
        revealOnRoundtable(app.buttons["local.open"]); app.buttons["local.open"].click()
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["local.ollama"].value as? String ?? app.staticTexts["local.ollama"].label, "Not checked")
        XCTAssertFalse(app.buttons["local.review"].isEnabled); XCTAssertFalse(app.buttons["local.approve"].exists)
        shot("Reopened local readiness — no checks or approval restored")
        app.buttons["local.close"].click()
    }
    func test10ProjectBriefSavesWithSessionAndReopensWithoutInclusionOrApproval() throws {
        openFixture("UI fixture — local brief")
        let question = app.textViews["Planning question"].value as? String
        replace(app.textViews["Session notes"], "Private fixture notes stay separate.")
        // Xcode's synthetic emoji entry can open macOS InputSource UI. Keep this
        // lifecycle fixture ASCII; core tests cover exact Unicode and UTF-8 bounds.
        let brief = "Already works: fresh approvals and saved sessions.\nMissing: saved local replies.\nConstraints: no model calls."
        let database = URL(fileURLWithPath: workspace).appendingPathComponent("local-data/roundtable/sessions.sqlite")
        let before = try Data(contentsOf: database)
        func reveal(_ element: XCUIElement) {
            let content = app.scrollViews["local.contents"]
            for _ in 0..<10 {
                if element.exists && content.frame.contains(element.frame) && element.isHittable { break }
                content.scroll(byDeltaX: 0, deltaY: -150)
            }
            XCTAssertTrue(element.isHittable, app.debugDescription)
        }
        func openBrief() {
            revealOnRoundtable(app.buttons["local.open"]); app.buttons["local.open"].click()
            XCTAssertTrue(app.buttons["local.check"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.staticTexts["local.ollama"].value as? String ?? app.staticTexts["local.ollama"].label, "Not checked")
            let edit = app.buttons["local.briefEdit"]; reveal(edit); edit.click()
            XCTAssertTrue(app.textViews["local.brief"].waitForExistence(timeout: 5))
        }
        func included() -> String {
            let value = app.checkBoxes["local.includeBrief"].value
            return value as? String ?? String(describing: value ?? "missing")
        }
        openBrief()
        XCTAssertEqual(included(), "0")
        let starter = app.buttons["local.briefStarter"]; reveal(starter); starter.click()
        let editor = app.textViews["local.brief"]
        XCTAssertTrue((editor.value as? String ?? "").contains("Already works:"))
        reveal(editor); replace(editor, brief)
        let toggle = app.checkBoxes["local.includeBrief"]; reveal(toggle); toggle.click()
        XCTAssertEqual(included(), "1")
        let save = app.buttons["local.briefSave"]; reveal(save); save.click()
        let status = app.staticTexts["local.briefStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(status.value as? String ?? status.label, "Brief and session saved locally.")
        XCTAssertNotEqual(try Data(contentsOf: database), before)
        let saved = try Data(contentsOf: database)
        shot("Project brief saved explicitly — inclusion is a separate temporary choice")
        reveal(editor); replace(editor, "UNSAVED BRIEF MUST NOT REOPEN")
        app.buttons["local.close"].click()
        XCTAssertEqual(app.textViews["Planning question"].value as? String, question)
        XCTAssertEqual(app.textViews["Session notes"].value as? String, "Private fixture notes stay separate.")
        openBrief()
        XCTAssertEqual(editor.value as? String, brief)
        XCTAssertEqual(included(), "0")
        XCTAssertFalse(app.buttons["local.approve"].exists)
        XCTAssertEqual(try Data(contentsOf: database), saved)
        app.buttons["local.close"].click()
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        app.launch(); XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 10))
        openFixture("UI fixture — local brief"); openBrief()
        XCTAssertEqual(editor.value as? String, brief)
        XCTAssertEqual(included(), "0")
        XCTAssertFalse(app.buttons["local.approve"].exists); XCTAssertFalse(app.buttons["live.approve"].exists)
        shot("Project brief reopened after normal Quit — no automatic inclusion or approval")
        app.buttons["local.close"].click()
    }
    func test12SavedLocalHistoryPreservesOriginalInputsAndUnsavedDraftWithoutApproval() throws {
        openFixture("UI fixture — local history")
        replace(app.textViews["Planning question"], "Unsaved current question remains untouched.")
        let database = URL(fileURLWithPath: workspace).appendingPathComponent("local-data/roundtable/sessions.sqlite")
        let before = try Data(contentsOf: database)
        revealOnRoundtable(app.buttons["local.history.open"]); app.buttons["local.history.open"].click()
        let reply = app.staticTexts["local.history.reply"]
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        XCTAssertTrue((reply.value as? String ?? reply.label).contains("LOCAL SAVED REPLY END"))
        XCTAssertEqual(app.staticTexts["local.history.question"].value as? String ?? app.staticTexts["local.history.question"].label, "LOCAL SAVED HISTORY FIXTURE: original question.")
        XCTAssertEqual(app.staticTexts["local.history.brief"].value as? String ?? app.staticTexts["local.history.brief"].label, "LOCAL SAVED BRIEF: preserve original context.")
        XCTAssertTrue((app.staticTexts["local.history.state"].value as? String ?? app.staticTexts["local.history.state"].label).contains("incomplete"))
        let usage = app.staticTexts["local.history.usage"].value as? String ?? app.staticTexts["local.history.usage"].label
        XCTAssertTrue(usage.contains("unknown")); XCTAssertTrue(usage.contains("256"))
        let scroll = app.scrollViews["local.history.contents"]
        scroll.scroll(byDeltaX: 0, deltaY: -1500)
        XCTAssertTrue(app.buttons["local.history.close"].isHittable)
        shot("Saved capped local fixture — exact original inputs, unknown usage, controls pinned")
        let picker = app.popUpButtons["local.history.selection"]; picker.click()
        let first = app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@ OR label BEGINSWITH %@", "1 · fixture:small", "1 · fixture:small")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5)); first.click()
        XCTAssertEqual(reply.value as? String ?? reply.label, "LOCAL SAVED COMPLETE REPLY; no model call.")
        XCTAssertTrue(app.staticTexts["No project brief was included."].exists)
        XCTAssertFalse(app.buttons["local.approve"].exists); XCTAssertFalse(app.buttons["live.approve"].exists)
        app.buttons["local.history.close"].click()
        XCTAssertEqual(app.textViews["Planning question"].value as? String, "Unsaved current question remains untouched.")
        XCTAssertEqual(try Data(contentsOf: database), before)
        openFixture("UI fixture — editor focus")
        revealOnRoundtable(app.buttons["local.history.open"]); app.buttons["local.history.open"].click()
        XCTAssertTrue(app.staticTexts["local.history.empty"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.popUpButtons["local.history.selection"].exists)
        shot("Empty saved local history — no inference or approval")
        app.buttons["local.history.close"].click()
    }
    func test13CustomizedTeamComparisonShowsFrozenFocusAndRequestedModelsWithoutInferringActualModels() throws {
        openFixture("UI fixture — saved auto team")
        replace(app.textViews["Planning question"], "Unsaved current question must not relabel a saved team.")
        let database = URL(fileURLWithPath: workspace).appendingPathComponent("local-data/roundtable/sessions.sqlite")
        let before = try Data(contentsOf: database)
        app.buttons["comparison.open"].click()
        XCTAssertTrue(app.buttons["comparison.close"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Participant 1 proposal"].exists); XCTAssertTrue(app.staticTexts["Participant 2 proposal"].exists)
        XCTAssertTrue(app.staticTexts["Sound design alternatives"].exists); XCTAssertTrue(app.staticTexts["Visual composition alternatives"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "requested: gpt-fixture-0", "requested: gpt-fixture-0")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "reported model: not reported", "reported model: not reported")).firstMatch.exists)
        XCTAssertEqual(app.staticTexts["comparison.left.response"].value as? String ?? app.staticTexts["comparison.left.response"].label,"AUTO TEAM SAVED FIXTURE ANSWER-0. No model called.")
        XCTAssertEqual(app.staticTexts["comparison.right.response"].value as? String ?? app.staticTexts["comparison.right.response"].label,"AUTO TEAM SAVED FIXTURE ANSWER-1. No model called.")
        shot("Saved custom team comparison — frozen focuses and requested models, actual model unknown")
        app.buttons["comparison.close"].click()
        XCTAssertEqual(app.textViews["Planning question"].value as? String,"Unsaved current question must not relabel a saved team.")
        XCTAssertEqual(try Data(contentsOf: database),before)
        XCTAssertFalse(app.buttons["team.approve"].exists); XCTAssertFalse(app.buttons["live.approve"].exists)
    }
    func test11ProjectBriefApprovalShowsExactIncludedTextAndCanBeCancelledWithoutGeneration() throws {
        openFixture("UI fixture — local brief")
        let question = app.textViews["Planning question"].value as? String
        let database = URL(fileURLWithPath: workspace).appendingPathComponent("local-data/roundtable/sessions.sqlite")
        let before = try Data(contentsOf: database)
        revealOnRoundtable(app.buttons["local.open"]); app.buttons["local.open"].click()
        let check = app.buttons["local.check"]
        XCTAssertTrue(check.waitForExistence(timeout: 5)); check.click()
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: check)
        XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: 20), .completed)
        let cloud = app.staticTexts["local.cloud"]
        guard (cloud.value as? String ?? cloud.label) == "Server reports cloud disabled." else {
            throw XCTSkip("Exact native brief approval requires an existing local-only daemon; no server/model is installed or started by this test.")
        }
        let installed = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@", "qwen2.5:3b ·", "qwen2.5:3b ·")).firstMatch
        guard installed.exists else { throw XCTSkip("No installed qwen2.5:3b metadata; this test never downloads weights.") }
        let content = app.scrollViews["local.contents"]
        func reveal(_ element: XCUIElement) {
            for _ in 0..<12 {
                if element.exists && content.frame.contains(element.frame) && element.isHittable { break }
                content.scroll(byDeltaX: 0, deltaY: -150)
            }
            XCTAssertTrue(element.isHittable, app.debugDescription)
        }
        let picker = app.popUpButtons["local.model"]; reveal(picker); picker.click()
        let option = app.menuItems["qwen2.5:3b"]
        XCTAssertTrue(option.waitForExistence(timeout: 5), app.debugDescription)
        option.click()
        let edit = app.buttons["local.briefEdit"]
        // Edit is above the selected model after scrolling; return to the top first.
        content.scroll(byDeltaX: 0, deltaY: 600); reveal(edit); edit.click()
        let editor = app.textViews["local.brief"]
        let brief = "Already works: fresh approvals.\nMissing: local history. ää ``` $(touch never)"
        reveal(editor); replace(editor, brief)
        let include = app.checkBoxes["local.includeBrief"]; reveal(include); include.click()
        let review = app.buttons["local.review"]; reveal(review); review.click()
        let approve = app.buttons["local.approve"]
        XCTAssertTrue(approve.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(app.staticTexts["local.reviewQuestion"].value as? String ?? app.staticTexts["local.reviewQuestion"].label, question)
        XCTAssertEqual(app.staticTexts["local.reviewBrief"].value as? String ?? app.staticTexts["local.reviewBrief"].label, brief)
        shot("Exact optional project brief in local approval — no generation")
        app.buttons["local.cancelApproval"].click()
        XCTAssertFalse(approve.exists); XCTAssertFalse(app.staticTexts["local.reply"].exists)
        content.scroll(byDeltaX: 0, deltaY: 600); reveal(editor)
        replace(editor, String(repeating: "x", count: 2049))
        XCTAssertFalse(app.buttons["local.briefSave"].isEnabled)
        XCTAssertFalse(review.isEnabled, "Oversized included context cannot reach approval")
        replace(editor, "Changed brief, reviewed separately.")
        reveal(review); review.click()
        XCTAssertTrue(approve.waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts["local.reviewBrief"].value as? String ?? app.staticTexts["local.reviewBrief"].label, "Changed brief, reviewed separately.")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        reveal(include); include.click()
        reveal(review); review.click()
        XCTAssertTrue(approve.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["No project brief included."].exists)
        app.buttons["local.cancelApproval"].click()
        XCTAssertFalse(app.staticTexts["local.reply"].exists)
        XCTAssertEqual(try Data(contentsOf: database), before)
        app.buttons["local.close"].click()
    }
    // MARK: Table (protocol v2) interface, fixture mode: scripted provider, no model or Keychain access

    func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    /// Drags the window's top-left corner so the bottom-right one stays put (a corner on the screen edge can hit the Dock).
    func resizeWindow(to size: CGSize) {
        let window = app.windows.firstMatch
        let frame = window.frame
        let origin = window.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: 3, dy: 3)).press(forDuration: 0.3,
            thenDragTo: origin.withOffset(CGVector(dx: frame.width - size.width + 3, dy: frame.height - size.height + 3)))
    }
    /// The table is the Table side of the Roundtable switch. Open it, check the fixture banner, and type nothing yet.
    func expandTable() {
        let row = element("bk.roundtable.switch").buttons["Table"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        if row.value as? String != "Selected" { row.click() }
        XCTAssertTrue(app.buttons["table.suggest"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(element("table.disclosure").exists, "the table screen has no disclosure")
        XCTAssertTrue(element("table.fixtureBanner").exists, "fixture mode always shows its banner")
        // The run history lives in the result panel, which sits inline only from 1180 pt wide.
        if !element("table.history").exists { resizeWindow(to: CGSize(width: 1400, height: 920)) }
        XCTAssertTrue(element("table.history").waitForExistence(timeout: 10), app.debugDescription)
    }

    /// Scrolls the Table screen until the control sits fully inside it, then returns it.
    @discardableResult func revealOnTable(_ item: XCUIElement) -> XCUIElement {
        let content = app.scrollViews["table.screen"]
        XCTAssertTrue(item.waitForExistence(timeout: 10), app.debugDescription)
        // The question and Convene sit in the composer pinned under the scroll: hittable is enough there.
        func visible() -> Bool { item.isHittable && (["table.brief", "table.suggest", "table.convene", "table.preflight", "table.blocker", "table.openrouter.connect"].contains(item.identifier) || content.frame.contains(item.frame)) }
        for _ in 0..<15 where !visible() { content.scroll(byDeltaX: 0, deltaY: -150) }
        for _ in 0..<15 where !visible() { content.scroll(byDeltaX: 0, deltaY: 150) }
        XCTAssertTrue(visible(), app.debugDescription)
        return item
    }

    func historyRowCount() -> Int {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "table.history.row.")).count
    }

    func conveneAndApprove(_ brief: String) -> Date {
        expandTable()
        let started = Date()
        // The question sits in the composer pinned under the scroll, always in view: no reveal step in the timed part.
        replace(app.textViews["table.brief"], brief)
        // Keyboard only from here: shift-command-return suggests a table, command-return convenes, return approves.
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [.command, .shift])
        XCTAssertTrue(element("table.preflight").waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["table.chair.0"].exists)
        XCTAssertTrue((app.buttons["table.chair.0"].label).hasPrefix("Chair 1, "), app.buttons["table.chair.0"].label)
        XCTAssertTrue(app.buttons["table.chair.3"].label.contains("empty"), app.buttons["table.chair.3"].label)
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: .command)
        XCTAssertTrue(app.buttons["table.approve"].waitForExistence(timeout: 15), app.debugDescription)
        let seconds = Date().timeIntervalSince(started)
        print("TABLE TYPING TO CONVENE SECONDS: \(String(format: "%.1f", seconds))")
        XCTAssertLessThanOrEqual(seconds, 15, "typing to the approval sheet took \(String(format: "%.1f", seconds)) s")
        XCTAssertEqual(app.staticTexts["table.approvalQuestion"].value as? String ?? app.staticTexts["table.approvalQuestion"].label, brief)
        shot("Table approval sheet: frozen question, seats, caps")
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        return started
    }

    func runStateText() -> String {
        let state = element("table.runState")
        return state.value as? String ?? state.label
    }

    func test14TableConveneKeyboardOnly() {
        openFixture("UI fixture — decisions and export")
        _ = conveneAndApprove("Plan the first playable of a small puzzle game in two weeks.")
        XCTAssertTrue(element("table.stage.draft").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(element("table.runState").waitForExistence(timeout: 10), app.debugDescription)
        // The fixture can finish before this read; what matters is that a live run is never shown as interrupted.
        XCTAssertTrue(["The table is at work", "Finished"].contains(runStateText()), "a live run is never labelled interrupted: \(runStateText())")
        XCTAssertTrue(element("table.result").waitForExistence(timeout: 60), app.debugDescription)
        XCTAssertEqual(runStateText(), "Finished")
        XCTAssertTrue(element("table.receipt").exists, app.debugDescription)
        XCTAssertTrue(element("table.marginNote.0").exists, "the two strongest drafts disagree in the fixture")
        XCTAssertTrue(app.buttons["table.confirmDecision"].exists)
        XCTAssertTrue(app.buttons["table.copy"].exists); XCTAssertTrue(app.buttons["table.save"].exists); XCTAssertTrue(app.buttons["table.export"].exists)
        for stage in ["draft", "review", "challenge", "edit", "audit"] { XCTAssertTrue(element("table.stage." + stage).exists, stage) }
        XCTAssertFalse(app.buttons["table.approve"].exists, "the approval is consumed")
        shot("Table result with margin note and receipt")
        // Fixture output is scripted: it can be neither confirmed as a decision nor saved to the project.
        XCTAssertFalse(app.buttons["table.confirmDecision"].isEnabled)
        XCTAssertFalse(app.buttons["table.save"].isEnabled)
        XCTAssertTrue(element("table.fixtureRefusal").exists)
        XCTAssertTrue(element("table.fixtureBanner").exists)
    }

    func test15TableResultShowsMarginNoteAndPauseResume() {
        openFixture("UI fixture — decisions and export")
        _ = conveneAndApprove("Plan the first playable of a small puzzle game in two weeks.")
        let wait = app.buttons["table.pause.wait"]
        XCTAssertTrue(wait.waitForExistence(timeout: 60), app.debugDescription)
        XCTAssertTrue(app.buttons["table.pause.drop"].exists); XCTAssertTrue(app.buttons["table.pause.swap"].exists)
        shot("Pause sheet: wait, continue without the seat, or swap")
        wait.click()
        XCTAssertTrue(element("table.result").waitForExistence(timeout: 60), app.debugDescription)
        XCTAssertEqual(runStateText(), "Finished")
        XCTAssertTrue(element("table.marginNote.0").exists, app.debugDescription)
        XCTAssertTrue(element("table.receipt").exists)
        shot("Resumed table finished with a margin note")
    }

    func test16TableHistoryShowsAnOlderRunReadOnly() {
        openFixture("UI fixture — comparison")
        _ = conveneAndApprove("Plan the first playable of a small puzzle game in two weeks.")
        let wait = app.buttons["table.pause.wait"]
        XCTAssertTrue(wait.waitForExistence(timeout: 60), app.debugDescription)
        wait.click()
        XCTAssertTrue(element("table.result").waitForExistence(timeout: 60), app.debugDescription)
        let before = historyRowCount()
        XCTAssertGreaterThanOrEqual(before, 1, "the finished run is listed")
        // A second run of the same brief and table.
        let convene = app.buttons["table.convene"]
        XCTAssertTrue(convene.waitForExistence(timeout: 10)); XCTAssertTrue(convene.isEnabled)
        convene.click()
        let approve = app.buttons["table.approve"]
        XCTAssertTrue(approve.waitForExistence(timeout: 15), app.debugDescription)
        approve.click()
        XCTAssertTrue(wait.waitForExistence(timeout: 60), app.debugDescription)
        wait.click()
        let newest = app.buttons["table.history.row.\(before + 1)"]
        XCTAssertTrue(newest.waitForExistence(timeout: 60), app.debugDescription)
        XCTAssertEqual(historyRowCount(), before + 1, "two runs are listed after the second run")
        XCTAssertTrue(element("table.result").waitForExistence(timeout: 60))
        XCTAssertFalse(element("table.olderRun").exists, "the newest run is not read-only")
        let older = app.buttons["table.history.row.\(before)"]
        XCTAssertTrue(older.exists); XCTAssertTrue(older.label.hasPrefix("Run \(before), finished"), older.label)
        for _ in 0..<12 where !older.isHittable { app.scrollViews["table.screen"].scroll(byDeltaX: 0, deltaY: 400) }
        older.click()
        XCTAssertTrue(element("table.olderRun").waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(element("table.result").exists, "the older run's result is shown")
        XCTAssertTrue(element("table.receipt").exists)
        XCTAssertFalse(app.buttons["table.pauseRun"].exists); XCTAssertFalse(app.buttons["table.resume"].exists)
        XCTAssertFalse(app.buttons["table.pause.wait"].exists, "an older run never reopens the pause sheet")
        shot("Table history: an older run shown read-only")
        for _ in 0..<12 where !newest.isHittable { app.scrollViews["table.screen"].scroll(byDeltaX: 0, deltaY: 400) }
        newest.click()
        XCTAssertTrue(waitGone(element("table.olderRun")), app.debugDescription)
    }

    func waitGone(_ item: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: item)
        return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
    }

    func test17PauseOnFailureShowsPlainTextDetailsAndThreeChoices() {
        openFixture("UI fixture — decision capture")
        _ = conveneAndApprove("Plan the first playable of a small puzzle game in two weeks.")
        let message = element("table.pauseMessage")
        XCTAssertTrue(message.waitForExistence(timeout: 60), app.debugDescription)
        let sentence = message.value as? String ?? message.label
        XCTAssertFalse(sentence.isEmpty); XCTAssertTrue(sentence.contains("stage"), "the plain sentence names the stage: \(sentence)")
        let action = element("table.pauseMessage.action")
        XCTAssertTrue(action.exists); XCTAssertFalse((action.value as? String ?? action.label).isEmpty)
        // The technical text stays behind Details until it is opened.
        // The opened text is exposed as a static text under the disclosure's own id.
        let detail = app.sheets.staticTexts["table.pauseMessage.details"]
        XCTAssertFalse(detail.exists, "technical text is hidden at first")
        let details = app.sheets.disclosureTriangles["table.pauseMessage.details"]
        XCTAssertTrue(details.exists, app.debugDescription)
        XCTAssertEqual(String(describing: details.value ?? ""), "0", "Details starts closed")
        // The disclosure's frame is reported wider than what is drawn: press where the triangle and its label are drawn.
        let sheet = app.sheets.firstMatch
        var result = XCTWaiter.Result.timedOut
        for dx in [26.0, 48.0, 70.0] where result != .completed {
            sheet.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: dx, dy: details.frame.midY - sheet.frame.minY)).click()
            result = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 1"), object: details)], timeout: 3)
        }
        XCTAssertEqual(result, .completed, "Details did not open")
        XCTAssertTrue(detail.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse((detail.value as? String ?? detail.label).isEmpty)
        let wait = app.buttons["table.pause.wait"], drop = app.buttons["table.pause.drop"], swap = app.buttons["table.pause.swap"]
        XCTAssertTrue(wait.exists); XCTAssertTrue(drop.exists); XCTAssertTrue(swap.exists)
        XCTAssertTrue(wait.isEnabled)
        XCTAssertFalse(swap.isEnabled, "no model is picked yet")
        shot("Pause sheet: plain sentence, action, details and the three choices")
        if drop.isEnabled { drop.click() } else { wait.click() }
        XCTAssertTrue(element("table.result").waitForExistence(timeout: 60), app.debugDescription)
        XCTAssertEqual(runStateText(), "Finished")
        XCTAssertTrue(element("table.receipt").exists, app.debugDescription)
    }

    func test18SeatPickerExplainsBlockedModelsAndShowsLocalControls() {
        openFixture("UI fixture — blocked auth")
        expandTable()
        revealOnTable(app.buttons["table.suggest"]).click()
        XCTAssertTrue(element("table.preflight").waitForExistence(timeout: 15), app.debugDescription)
        func openChairPicker() {
            revealOnTable(app.buttons["table.chair.0"]).click()
            XCTAssertTrue(element("table.local.recheck").waitForExistence(timeout: 10), app.debugDescription)
        }
        let blocked = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "table.model.", "Turn on Same family"))
        openChairPicker()
        // Let the registry and local checks finish so every row has its final state.
        XCTAssertTrue(blocked.firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        let model = blocked.firstMatch
        let id = model.identifier
        XCTAssertFalse(model.isEnabled, "a model from a seated family is disabled with Same family off")
        let reason = element(id + ".reason")
        XCTAssertTrue(reason.exists, app.debugDescription)
        XCTAssertTrue((reason.value as? String ?? reason.label).contains("Turn on Same family"))
        // The Local section and the Claude CLI line.
        XCTAssertTrue(app.buttons["table.local.recheck"].exists)
        XCTAssertTrue((element("table.claudePath").value as? String ?? element("table.claudePath").label).contains("Claude CLI:"))
        shot("Seat picker: blocked model with its reason, Local check again, Claude CLI line")
        app.popovers.buttons["Done"].firstMatch.click()
        XCTAssertTrue(waitGone(element("table.local.recheck")), app.debugDescription)
        let same = app.checkBoxes["table.sameFamily"]
        revealOnTable(same).click()
        XCTAssertEqual(String(describing: same.value ?? ""), "1")
        openChairPicker()
        let again = app.buttons[id]
        XCTAssertTrue(again.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(again.isEnabled, "with Same family on the same model can be seated")
        XCTAssertFalse(element(id + ".reason").exists)
        shot("Seat picker: the same model enabled after Same family is ticked")
    }
}
