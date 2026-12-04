import XCTest
import AppKit

@MainActor final class CreativeScreenTests: XCTestCase {
    // Skip macOS window restore, so a crash in an earlier run cannot show a "Reopen windows?" alert over the app.
    let app: XCUIApplication = { let a = XCUIApplication(bundleIdentifier: "local.beaniekit.creative-acceptance"); a.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-bk.roundtable.mode", "classic"]; return a }()
    let workspace = "__BEANIEKIT_UI_FIXTURE_ROOT__"
    override func setUpWithError() throws {
        continueAfterFailure = false; app.launchEnvironment["BEANIEKIT_ROOT"] = workspace
        if name.contains("AutomaticWorker") || name.contains("AutomaticFailure") || name.contains("AutomaticCancel") { app.launchEnvironment["BEANIEKIT_FIXTURE_DELAY"] = "12" }
        if name.contains("AutomaticFailure") { app.launchEnvironment["BEANIEKIT_FIXTURE_FAILURE"] = "1" }
        if name.contains("test36") { app.launchEnvironment["BEANIEKIT_FIXTURE_TEAM_LATE"] = "1" }
        if name.contains("test37") { app.launchEnvironment["BEANIEKIT_FIXTURE_TEAM_REJECT"] = "1" }
        if name.contains("test40") { app.launchEnvironment["BEANIEKIT_FIXTURE_CLAUDE_RESULT"] = "1" }
        if name.contains("test43") { app.launchEnvironment["BEANIEKIT_FIXTURE_VARIANT_SAVE_DELAY"] = "1" }
        if name.contains("test45") { app.launchEnvironment["BEANIEKIT_FIXTURE_REPAIR_LOCAL_BUILD"] = "1" }
        // test41-46 need a database seeded before launch. scripts/test-creative-ui.sh seeds it only when
        // BEANIEKIT_TEST_LOCAL_VARIANTS or BEANIEKIT_TEST_LOCAL_BUILDS is set, and writes that mode's check
        // action to local-seed-mode beside the workspace. In any other run these tests skip, not fail.
        let seedModes = ["test41": ("check", "BEANIEKIT_TEST_LOCAL_VARIANTS=1"), "test42": ("check-fail", "BEANIEKIT_TEST_LOCAL_VARIANTS=fail"),
                         "test43": ("check", "BEANIEKIT_TEST_LOCAL_VARIANTS=1"), "test44": ("check-build", "BEANIEKIT_TEST_LOCAL_BUILDS=1"),
                         "test45": ("check-build-fail", "BEANIEKIT_TEST_LOCAL_BUILDS=fail"), "test46": ("check-build-cancel", "BEANIEKIT_TEST_LOCAL_BUILDS=cancel")]
        if let seed = seedModes.first(where: { name.contains($0.key) })?.value {
            let (needed, setting) = seed
            let mode = (try? String(contentsOfFile: workspace + "/../local-seed-mode", encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            try XCTSkipUnless(mode == needed, "Needs a seeded database: run \(setting) bash scripts/test-creative-ui.sh with -only-testing for this test")
        }
        if name.contains("test23") { app.launchEnvironment["BEANIEKIT_FIXTURE_TEAM_DELAY"] = "8" }
        if name.contains("test02") { app.launchEnvironment["BEANIEKIT_FIXTURE_TEAM_DELAY"] = "1" }
        if name.contains("AutomaticLocal") { app.launchEnvironment["BEANIEKIT_FIXTURE_LOCAL_DELAY"] = "6" }
        if name.contains("AutomaticLocalCapped") { app.launchEnvironment["BEANIEKIT_FIXTURE_LOCAL_CAP"] = "1" }
        if name.contains("AutomaticWorkerReduced") || name.contains("StageReduced") { app.launchEnvironment["BEANIEKIT_TEST_REDUCE_MOTION"] = "1" }
        if name.contains("test60") {app.launchEnvironment["BEANIEKIT_FIXTURE_MULTI_FLAT"]="1"}
        if name.contains("test52") { app.launchEnvironment["BEANIEKIT_FIXTURE_BUILD_SAVE_FAILURE"] = "1" }
        if name.contains("test50") { app.launchEnvironment["BEANIEKIT_FIXTURE_SOURCE_SAVE_FAILURE"] = "1" }
        if name.contains("test49") { app.launchEnvironment["BEANIEKIT_FIXTURE_SOURCE_DELAY"] = "1" }
        app.launch()
        XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout: 10))
        restoreDefaultWindowSize()
        shot("Native shell before Creative navigation")
        if name.contains("test56") || name.contains("test57") {
            // This case tests project/source handoff. Start through the native
            // shortcut; bottom-button pointer coverage stays in other cases.
            app.typeKey("3",modifierFlags:.command)
        } else {
            XCTAssertTrue(app.buttons["butler.creative"].isHittable, app.debugDescription)
            app.buttons["butler.creative"].click()
        }
        XCTAssertTrue(app.scrollViews["creative.contents"].waitForExistence(timeout: 5))
        reveal(app.buttons["creative.review"])
    }
    override func tearDownWithError() throws { app.terminate() }
    func shot(_ name: String) {
        let item = XCTAttachment(screenshot: app.windows.firstMatch.screenshot()); item.name = name; item.lifetime = .keepAlways; add(item)
        print("CREATIVE FIXTURE EVIDENCE [\(name)]\n\(app.windows.firstMatch.debugDescription)")
    }
    // Compare actual named portrait pixels, independent of changing AX text.
    func stagePixels(_ name: String) throws -> Data {
        let screenshot=app.images["stage.portrait"].screenshot()
        let item=XCTAttachment(screenshot:screenshot);item.name=name;item.lifetime = .keepAlways;add(item)
        let image=try XCTUnwrap(NSBitmapImageRep(data:screenshot.pngRepresentation)?.cgImage)
        var bytes=[UInt8](repeating:0,count:image.width*image.height*4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context=try XCTUnwrap(CGContext(data:buffer.baseAddress,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:image.width*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))
        }
        return Data(bytes)
    }
    /// Waits until the element exists and is hittable (not under the dock or still animating in), then clicks it.
    func tap(_ item: XCUIElement, timeout: TimeInterval = 20) {
        XCTAssertTrue(item.waitForExistence(timeout: timeout), app.debugDescription)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: item)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: timeout), .completed, "not hittable: \(item)")
        item.click()
    }
    func reveal(_ element: XCUIElement, scrollID: String = "creative.contents") {
        let scroll = app.scrollViews[scrollID]
        for _ in 0..<24 {
            if element.exists && element.isHittable && scroll.frame.contains(element.frame) { return }
            scroll.scroll(byDeltaX: 0, deltaY: element.exists && element.frame.minY < scroll.frame.minY ? 240 : -240)
        }
        XCTAssertTrue(element.isHittable, app.debugDescription)
    }
    /// Resizes the window by `change` (negative shrinks) by dragging its top-left corner.
    /// The window opens flush with the screen's bottom-right, where the hidden Dock and a hot
    /// corner take a bottom-right drag, so that drag never resized it (bk2 LESSONS, DEFERRED 34).
    func resizeWindow(by change: CGVector) {
        let start = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 3, dy: 3))
        start.press(forDuration: 0.3, thenDragTo: start.withOffset(CGVector(dx: -change.dx, dy: -change.dy)))
    }
    /// macOS keeps the window size between launches, so a test that shrinks the window (19, 54) left
    /// every later test in the same run at 980 × 740. There a sheet covers the Appearance brief (test 39)
    /// and the patch view is too short for `reveal` to settle (test 56). Each test starts at the size a
    /// fresh run opens at.
    func restoreDefaultWindowSize() {
        let frame = app.windows.firstMatch.frame
        let change = CGVector(dx: 1280 - frame.width, dy: 860 - frame.height)
        guard abs(change.dx) > 1 || abs(change.dy) > 1 else { return }
        resizeWindow(by: change)
    }
    /// What is already in the execution folders. One full run shares a single workspace, so earlier
    /// tests may have created these; a test proves it created nothing by comparing before and after.
    func executionSnapshot(_ paths: [String] = ["local-data/ui-worker", "local-data/roundtable/team-turns"]) -> [String: [String]] {
        Dictionary(uniqueKeysWithValues: paths.map { path in
            (path, ((try? FileManager.default.contentsOfDirectory(atPath: workspace + "/" + path)) ?? []).sorted())
        })
    }
    func contains(_ element: XCUIElement, _ text: String) {
        let wait = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", text, text), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: 15), .completed, app.debugDescription)
    }
    /// ⌘Q. Since M14 a Roundtable session with unsaved edits asks Save / Don't Save / Cancel before quitting.
    /// Don't Save keeps the earlier behaviour (unsaved session edits were dropped on quit); `save: true` is for a test
    /// that then checks the edits survived.
    func quitApp(save: Bool = false) {
        app.typeKey("q", modifierFlags: .command)
        let answer = app.buttons[save ? "quit.save" : "quit.dontSave"]
        if answer.waitForExistence(timeout: 3) { answer.click() }
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10), app.debugDescription)
    }
    /// Harri's dock at rest. The Workbench dock shows a reaction (`butler.reaction`) only while something is happening;
    /// at rest it shows the screen's guidance (`butler.status`) in its place. The Classic dock said "Ready when you are".
    func atRest() {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.descendants(matching: .any)["butler.reaction"])
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 15), .completed, app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["butler.task"].exists)
        let status = app.staticTexts["butler.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse((status.value as? String ?? status.label).isEmpty)
    }
    /// Saved Roundtable sessions. The Classic Dashboard's "Resume <title>" buttons went with the Classic shell; the
    /// Workbench lists saved sessions in Roundtable's Open saved… sheet. Opens that list and returns the session's button.
    /// With unsaved edits in the current draft the button says it discards them.
    func savedSession(_ title: String, discarding: Bool = false) -> XCUIElement {
        if !app.scrollViews["session.history"].exists {
            app.typeKey("2", modifierFlags: .command); routeIs("The Roundtable")
            let list = app.buttons["Open saved…"]; reveal(list, scrollID: "roundtable.contents"); tap(list)
            XCTAssertTrue(app.scrollViews["session.history"].waitForExistence(timeout: 5), app.debugDescription)
        }
        let open = app.buttons["Open " + title + (discarding ? " and discard edits" : "")]
        XCTAssertTrue(open.waitForExistence(timeout: 5), app.debugDescription)
        return open
    }
    /// Opens a saved Roundtable session from the Open saved… list (the Workbench's replacement for Dashboard Resume).
    func resumeSaved(_ title: String, discarding: Bool = false) {
        savedSession(title, discarding: discarding).click(); workElementGone(app.scrollViews["session.history"])
    }
    func closeSavedList() {
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: []); workElementGone(app.scrollViews["session.history"])
    }
    func folders() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: workspace).appendingPathComponent("local-data/creative-kits"), includingPropertiesForKeys: nil)) ?? []
    }
    func test02CreativePurposeExactApprovalFixtureResultsAndSavedTeam() throws {
        let open = app.buttons["creative.team"]; reveal(open); open.click()
        XCTAssertTrue(app.buttons["team.starter"].waitForExistence(timeout: 5))
        app.buttons["team.starter"].click()
        XCTAssertTrue(app.sheets.buttons.matching(NSPredicate(format: "label == %@", "Replace planning question")).firstMatch.waitForExistence(timeout: 5)); app.sheets.buttons.matching(NSPredicate(format: "label == %@", "Replace planning question")).firstMatch.click()
        app.buttons["team.check"].click(); app.buttons["team.auto"].click()
        contains(app.staticTexts["team.summary"], "3 participants · 3 distinct requested models · 8 planned turns")
        XCTAssertEqual(app.checkBoxes["team.discussion"].value as? Int, 1)
        let review = app.buttons["team.review"]; XCTAssertTrue(review.isEnabled); review.click()
        XCTAssertTrue(app.buttons["team.approve"].waitForExistence(timeout: 10))
        reaction("Waiting for your approval")
        contains(app.staticTexts["butler.sheetReaction.teamApproval"],"Waiting for your approval")
        contains(app.staticTexts["team.reviewTurn.0"], "Art direction")
        contains(app.staticTexts["team.reviewTurn.1"], "Harri")
        contains(app.staticTexts["team.reviewTurn.2"], "Native SwiftUI")
        contains(app.staticTexts["team.reviewTurn.3"], "Peer response 1")
        contains(app.staticTexts["team.reviewLimits"], "8 planned model turns")
        contains(app.staticTexts["team.reviewSharing"], "Peer discussion ON")
        shot("Creative team — exact question, focuses, requested models and limits")
        app.typeKey("k",modifierFlags:.command);app.typeKey("1",modifierFlags:.command)
        XCTAssertFalse(app.textFields["navigation.query"].exists)
        XCTAssertTrue(app.buttons["team.approve"].exists)
        contains(app.staticTexts["team.reviewQuestion"], "Refine BeanieKit's native Mac Workbench and Harri")
        contains(app.staticTexts["team.reviewLimits"], "8 planned model turns")
        app.buttons["team.cancelApproval"].click(); XCTAssertFalse(app.buttons["team.approve"].exists)
        app.buttons["team.review"].click(); XCTAssertTrue(app.buttons["team.approve"].waitForExistence(timeout: 10))
        // This separate executable admits only fixed in-memory replies, with no provider client.
        app.buttons["team.approve"].click()
        reaction("Working on your approved action")
        contains(app.staticTexts["team.resultState"], "complete")
        contains(app.staticTexts["team.resultState"], "8/8 model turns")
        contains(app.staticTexts["team.resultState"], "8 replies received")
        contains(app.staticTexts["team.outcomeTitle"], "Discussion complete")
        reaction("Action completed")
        shot("Creative team fixture completes — fixed text, no live model")
        app.buttons["team.viewReplies"].click()
        XCTAssertTrue(app.scrollViews["roundtable.contents"].waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["team.open"].waitForExistence(timeout: 5))
        shot("Roundtable uses the same native workshop theme")
        quitApp()
        app.launch(); XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout: 10)); app.buttons["Open saved…"].click()
        let saved = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Open Untitled Roundtable", "Open Untitled Roundtable and discard edits")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5)); saved.click()
        reveal(app.buttons["team.open"], scrollID: "roundtable.contents"); app.buttons["team.open"].click(); XCTAssertTrue(app.buttons["team.check"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["team.review"].isEnabled); XCTAssertFalse(app.buttons["team.approve"].exists)
        XCTAssertEqual(app.checkBoxes["team.discussion"].value as? Int, 1)
        shot("Creative focuses reopen — readiness and approval must be renewed")
        app.buttons["team.close"].click()
    }
    func test03CompactWideLongBriefAndKeyboard() throws {
        let window = app.windows.firstMatch
        resizeWindow(by: CGVector(dx: 280, dy: 120))
        shot("Creative Studio — wide native layout")
        let wide = window.frame
        XCTAssertGreaterThan(wide.width, 1100)
        // Shrink to a compact width whatever the wide width turned out to be on this screen.
        resizeWindow(by: CGVector(dx: min(-420, 960 - wide.width), dy: -260))
        XCTAssertLessThan(window.frame.width, wide.width)
        XCTAssertLessThanOrEqual(window.frame.width, 1000)
        shot("Creative Studio — compact native layout")
        let field = app.textViews["creative.brief"]; reveal(field); field.click(); field.typeKey("a", modifierFlags: .command)
        field.typeText(String(repeating: "UI and Butler. ", count: 160))
        XCTAssertFalse(app.buttons["creative.review"].isEnabled)
        field.typeKey("a", modifierFlags: .command); field.typeText("A calm readable UI and Butler, with keyboard access.")
        XCTAssertTrue(app.buttons["creative.review"].isEnabled)
        app.buttons["creative.review"].click(); XCTAssertTrue(app.buttons["creative.approve"].waitForExistence(timeout: 5))
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        XCTAssertFalse(app.buttons["creative.approve"].exists)
        XCTAssertTrue(app.buttons["butler.help"].isHittable)
        shot("Compact layout — edited brief and keyboard-cancelled review")
    }
    func test04ExistingRoutesAndBoundedContextualHelpRemainReachable() {
        // The Workbench dock shows each screen's one-line guidance; the longer note is its hover text, which XCTest cannot read.
        for (route, hint) in [("Dashboard", "Plan in Roundtable"), ("Work", "review its changes"), ("Toolbox", "local tools are present"), ("Storage Guardian", "go to the Trash, with Undo"), ("Workshop", "Customize the look")] {
            go(route)
            contains(app.staticTexts["butler.status"], hint)
            XCTAssertTrue(app.windows.firstMatch.frame.contains(app.buttons["butler.help"].frame))
        }
        app.buttons["butler.help"].click()
        let search = app.textFields["butler.search"]; XCTAssertTrue(search.waitForExistence(timeout: 5)); search.click(); search.typeText("diagnostics")
        XCTAssertTrue(app.buttons["butler.show.diagnostics"].isHittable); app.buttons["butler.show.diagnostics"].click()
        XCTAssertTrue(app.staticTexts["No saved sample job. Prepare one in Guardian to collect real local evidence."].waitForExistence(timeout: 5))
        shot("Shared native workshop — registered contextual help stays reachable")
        app.buttons["Close"].click() // Diagnostics is a sheet; nothing behind it takes clicks while it is open.
        app.buttons["butler.help"].click(); app.buttons["butler.creative"].click()
        reveal(app.buttons["creative.review"])
        XCTAssertTrue(app.buttons["creative.review"].exists)
    }


    func test07WorkerRemainsFixtureOnlyWithRetroApprovalSheet() throws {
        let before = (try? FileManager.default.contentsOfDirectory(atPath: workspace + "/local-data/ui-worker")) ?? []
        reveal(app.buttons["worker.models"]); app.buttons["worker.models"].click()
        let fixture = app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "Fixed implementation fixture", "Fixed implementation fixture")).firstMatch
        XCTAssertTrue(fixture.waitForExistence(timeout: 5))
        reveal(app.buttons["worker.reviewRun"]); app.buttons["worker.reviewRun"].click()
        XCTAssertTrue(app.buttons["worker.approve"].waitForExistence(timeout: 5))
        shot("Retro worker approval — fixed model, fresh one-use permission")
        app.buttons["worker.cancelApproval"].click()
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: workspace + "/local-data/ui-worker")) ?? [], before)
        reveal(app.buttons["worker.reviewRun"]); app.buttons["worker.reviewRun"].click()
        XCTAssertTrue(app.buttons["worker.approve"].waitForExistence(timeout: 5)); app.buttons["worker.approve"].click()
        let state = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND (value == %@ OR label == %@)", "worker.state.", "awaitingBuild", "awaitingBuild")).firstMatch
        for _ in 0..<15 {
            if state.exists { break }
            app.scrollViews["creative.contents"].scroll(byDeltaX: 0, deltaY: -240)
            if state.waitForExistence(timeout: 1) { break }
        }
        XCTAssertTrue(state.exists)
        let id = String(state.identifier.dropFirst("worker.state.".count))
        let folder = URL(fileURLWithPath: workspace).appendingPathComponent("local-data/ui-worker/" + id)
        let data = try Data(contentsOf: folder.appendingPathComponent("stage-request.json"))
        let record = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((record["model"] as? [String: Any])?["model"] as? String, "gpt-worker-fixture")
        XCTAssertEqual(record["tokens"] as? Int, 42)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("UIWorkerPreview.app").path))
        XCTAssertFalse(app.buttons["worker.approve"].exists)
        shot("Retro worker fixture result — separate build permission still needed")
    }



    func reaction(_ text: String) { contains(app.staticTexts["butler.reaction"], text) }
    func prepareWorkerApproval() {
        reveal(app.buttons["worker.models"]); app.buttons["worker.models"].click()
        reveal(app.buttons["worker.reviewRun"]); app.buttons["worker.reviewRun"].click()
        XCTAssertTrue(app.buttons["worker.approve"].waitForExistence(timeout: 10))
    }
    func test10AutomaticKitApprovalCancelSuccessAndReopen() throws {
        atRest()
        let count = folders().count
        app.buttons["creative.review"].click(); XCTAssertTrue(app.buttons["creative.approve"].waitForExistence(timeout: 5))
        reaction("Waiting for your approval")
        shot("Real kit approval — automatic patient expression; original PNG in review")
        app.buttons["creative.cancel"].click(); atRest(); XCTAssertEqual(folders().count,count)
        app.buttons["creative.review"].click(); XCTAssertTrue(app.buttons["creative.approve"].waitForExistence(timeout: 5)); app.buttons["creative.approve"].click()
        reaction("Action completed"); XCTAssertEqual(folders().count,count+1)
        shot("Real local kit success — automatic delighted expression")
        quitApp()
        app.launch(); XCTAssertTrue(app.buttons["butler.creative"].waitForExistence(timeout:10)); app.buttons["butler.creative"].click()
        atRest(); XCTAssertFalse(app.buttons["creative.approve"].exists)
        shot("Reopened saved kit — no success replay or approval restored")
    }
    func test12AutomaticFailureIsConcernedAndDoesNotCelebrateOrRetry() throws {
        prepareWorkerApproval(); app.buttons["worker.approve"].click(); reaction("Working on your approved action")
        reaction("Needs your attention")
        contains(app.staticTexts["butler.task"],"inspect saved result")
        XCTAssertFalse(app.buttons["worker.approve"].exists)
        shot("Injected fixed worker error — concerned Butler; no automatic retry")
    }
    func test13AutomaticCancelIsStoppedAndDoesNotCelebrate() throws {
        prepareWorkerApproval(); app.buttons["worker.approve"].click(); reaction("Working on your approved action")
        reveal(app.buttons["worker.cancelRun"]); app.buttons["worker.cancelRun"].click()
        reaction("Stopped · no automatic retry")
        XCTAssertFalse(app.buttons["worker.approve"].exists)
        shot("Cancelled fixed worker — stopped reaction; no success")
    }

    func prepareLocalApproval() {
        tap(app.buttons["bk.rail.roundtable"]);routeIs("The Roundtable")
        let question=app.textViews["Planning question"];reveal(question,scrollID:"roundtable.contents")
        question.click();question.typeKey("a",modifierFlags:.command);question.typeText("LOCAL HISTORY UI FIXTURE: what should BeanieKit build next?")
        reveal(app.buttons["local.open"],scrollID:"roundtable.contents");app.buttons["local.open"].click()
        XCTAssertTrue(app.buttons["local.check"].waitForExistence(timeout:5));app.buttons["local.check"].click()
        let picker=app.popUpButtons["local.model"];reveal(picker,scrollID:"local.contents");picker.click();app.menuItems["fixture:small"].click()
        reveal(app.buttons["local.review"],scrollID:"local.contents");app.buttons["local.review"].click()
        XCTAssertTrue(app.buttons["local.approve"].waitForExistence(timeout:5));reaction("Waiting for your approval")
    }
    func test15AutomaticLocalReplyAndSheetDismissal() throws {
        prepareLocalApproval();app.buttons["local.approve"].click();reaction("Working on your approved action")
        reaction("Action completed");XCTAssertTrue(app.staticTexts["local.reply"].exists)
        contains(app.staticTexts["butler.sheetReaction.local"],"Action completed")
        shot("Fixed local reply — automatic success, explicit save still required")
        app.buttons["local.close"].click();atRest()
        XCTAssertFalse(app.buttons["local.approve"].exists)
    }
    func test16AutomaticLocalCappedReplyNeverCelebrates() throws {
        prepareLocalApproval();app.buttons["local.approve"].click();reaction("Working on your approved action")
        reaction("Needs your attention");contains(app.staticTexts["butler.task"],"inspect partial output")
        contains(app.staticTexts["butler.sheetReaction.local"],"Needs your attention")
        reveal(app.staticTexts["local.limitReached"],scrollID:"local.contents")
        XCTAssertTrue(app.staticTexts["local.limitReached"].exists)
        shot("Capped fixed local output — concerned reaction, incomplete warning preserved")
        app.buttons["local.close"].click();atRest()
    }


    func test19CompactPixelNavigationAndVisibleControls() throws {
        let window = app.windows.firstMatch
        resizeWindow(by: CGVector(dx: -420, dy: -150))
        XCTAssertLessThanOrEqual(window.frame.width,1000)
        let label = app.buttons["bk.rail.guardian"]
        XCTAssertTrue(label.isHittable)
        XCTAssertTrue(window.frame.contains(label.frame))
        XCTAssertTrue(window.frame.contains(app.buttons["butler.help"].frame))
        app.scrollViews["creative.contents"].scroll(byDeltaX:0,deltaY:1800)
        shot("Final compact pixel shell — explicit icon spacing and visible Butler help")
        reveal(app.buttons["creative.review"])
        XCTAssertTrue(app.buttons["creative.review"].isHittable)
    }

    /// The Classic Dashboard's Resume buttons, and their Keep editing / Open saved session alert, went with the Classic
    /// shell. The Workbench Dashboard shows saved records only; saved sessions reopen from Roundtable's Open saved… list,
    /// which says it discards the draft's unsaved edits. Navigation and New Roundtable still keep the unsaved draft.
    func test20DashboardResumeCommandsAndUnsavedProtection() throws {
        app.typeKey("2",modifierFlags:.command)
        let title=app.textFields["Session title"]
        XCTAssertTrue(title.waitForExistence(timeout:5));title.click();title.typeKey("a",modifierFlags:.command);title.typeText("Dashboard native acceptance")
        app.typeKey("s",modifierFlags:.command)
        contains(app.staticTexts["Saved locally"],"Saved locally")
        title.click();title.typeKey("a",modifierFlags:.command);title.typeText("Unsaved dashboard edits")
        app.typeKey("1",modifierFlags:.command);routeIs("Dashboard")
        app.typeKey("2",modifierFlags:.command);routeIs("The Roundtable")
        XCTAssertEqual(title.value as? String,"Unsaved dashboard edits")
        app.typeKey("n",modifierFlags:.command)
        XCTAssertTrue(app.buttons["Keep editing"].waitForExistence(timeout:5));app.windows.buttons["Keep editing"].firstMatch.click()
        XCTAssertEqual(title.value as? String,"Unsaved dashboard edits")
        _ = savedSession("Dashboard native acceptance",discarding:true)
        XCTAssertTrue(app.staticTexts["Your current draft has unsaved edits. Close this list and save first to keep them."].exists,app.debugDescription)
        closeSavedList();XCTAssertEqual(title.value as? String,"Unsaved dashboard edits")
        resumeSaved("Dashboard native acceptance",discarding:true)
        XCTAssertTrue(title.waitForExistence(timeout:5));contains(title,"Dashboard native acceptance");XCTAssertEqual(title.value as? String,"Dashboard native acceptance")
        XCTAssertFalse(app.buttons["team.approve"].exists);XCTAssertFalse(app.buttons["worker.approve"].exists)
        app.typeKey("o",modifierFlags:.command)
        XCTAssertTrue(app.scrollViews["session.history"].waitForExistence(timeout:5));app.typeKey(XCUIKeyboardKey.escape.rawValue,modifierFlags:[])
        app.typeKey("1",modifierFlags:.command);routeIs("Dashboard")
        shot("Workbench Dashboard — saved records; sessions reopen from Roundtable's saved list")
        quitApp();app.launch()
        XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10))
        XCTAssertTrue(savedSession("Dashboard native acceptance").exists);closeSavedList()
        XCTAssertFalse(app.buttons["team.approve"].exists)
        shot("Saved session is listed after normal Quit and reopen")
    }


    func test22ProjectStarterReviewCancelCreateSaveQuitAndReopen() throws {
        app.typeKey("2",modifierFlags:.command)
        let title=app.textFields["Session title"]
        XCTAssertTrue(title.waitForExistence(timeout:5));title.click();title.typeKey("a",modifierFlags:.command);title.typeText("Private draft kept on cancel")
        openProjectDetails()
        XCTAssertTrue(app.scrollViews["projects.contents"].waitForExistence(timeout:5))
        let task=app.textViews["projects.task"];reveal(task,scrollID:"projects.contents");task.click();task.typeText("Make the Butler gestures feel attached and natural")
        reveal(app.buttons["projects.review"],scrollID:"projects.contents");app.buttons["projects.review"].click()
        XCTAssertTrue(app.buttons["projects.cancel"].waitForExistence(timeout:5),app.debugDescription);XCTAssertTrue(app.staticTexts["projects.unsavedWarning"].exists)
        XCTAssertTrue(app.scrollViews["projects.reviewQuestion"].staticTexts.containing(NSPredicate(format:"value CONTAINS %@ OR label CONTAINS %@","Make the Butler","Make the Butler")).firstMatch.exists)
        shot("Project starter exact question — local save, unsaved edits warning, no run permission")
        app.buttons["projects.cancel"].click();app.typeKey("2",modifierFlags:.command)
        XCTAssertEqual(title.value as? String,"Private draft kept on cancel")
        openProjectDetails()
        // View-local task edits are intentionally ephemeral; project files are never inferred.
        let editor=app.textViews["projects.task"];reveal(editor,scrollID:"projects.contents");editor.click();editor.typeKey("a",modifierFlags:.command);editor.typeText("Improve the retro menu hierarchy")
        reveal(app.buttons["projects.review"],scrollID:"projects.contents");app.buttons["projects.review"].click();XCTAssertTrue(app.buttons["projects.create"].waitForExistence(timeout:5));app.buttons["projects.create"].click()
        XCTAssertTrue(title.waitForExistence(timeout:10));XCTAssertEqual(title.value as? String,"BeanieKit · Improve the retro menu hierarchy")
        contains(app.textViews["Planning question"],"Acceptance gate from the profile")
        XCTAssertFalse(app.buttons["team.approve"].exists);XCTAssertFalse(app.buttons["worker.approve"].exists)
        XCTAssertTrue(savedSession("BeanieKit · Improve the retro menu hierarchy").exists);shot("Project starter saved — real record, no model activity");closeSavedList()
        quitApp();app.launch()
        XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10))
        resumeSaved("BeanieKit · Improve the retro menu hierarchy")
        XCTAssertTrue(title.waitForExistence(timeout:5));XCTAssertEqual(title.value as? String,"BeanieKit · Improve the retro menu hierarchy")
        XCTAssertFalse(app.buttons["team.approve"].exists)
        shot("Project starter after Quit and reopen — saved question, no restored approval")
    }

    func test23StopApprovedFixtureTeamFromDashboardAfterNavigation() throws {
        let open=app.buttons["creative.team"];reveal(open);open.click()
        XCTAssertTrue(app.buttons["team.starter"].waitForExistence(timeout:5));app.buttons["team.starter"].click()
        let replace=app.sheets.buttons.matching(NSPredicate(format:"label == %@","Replace planning question")).firstMatch
        XCTAssertTrue(replace.waitForExistence(timeout:5));replace.click()
        app.buttons["team.check"].click();app.buttons["team.auto"].click();app.buttons["team.review"].click()
        XCTAssertTrue(app.buttons["team.approve"].waitForExistence(timeout:5));app.buttons["team.approve"].click()
        reaction("Working on your approved action")
        app.buttons["team.close"].click();app.typeKey("1",modifierFlags:.command);routeIs("Dashboard")
        // The Workbench shows the Workspace menu's Stop as a title-bar key while a run is live (the Classic Dashboard had its own).
        XCTAssertTrue(app.buttons["bk.stopRoundtable"].waitForExistence(timeout:5),app.debugDescription);XCTAssertTrue(app.buttons["bk.stopRoundtable"].isEnabled)
        app.menuBarItems["Workspace"].click()
        let stop=app.menuItems["Stop Roundtable run"]
        XCTAssertTrue(stop.isEnabled);stop.click()
        reaction("Stopped")
        XCTAssertFalse(app.buttons["team.approve"].exists);workElementGone(app.buttons["bk.stopRoundtable"])
        shot("Native Workspace Stop from Dashboard — cancelled approved fixture, no further turns")
        app.menuBarItems["Workspace"].click();XCTAssertFalse(app.menuItems["Stop Roundtable run"].isEnabled);app.typeKey(XCUIKeyboardKey.escape.rawValue,modifierFlags:[])
    }

    func test24ButlerOffersRelevantEnglishHelpAndOnlyNavigates() throws {
        app.buttons["butler.help"].click()
        XCTAssertTrue(app.buttons["butler.guide.creative"].waitForExistence(timeout:5))
        let search=app.textFields["butler.search"];search.click();search.typeText("project work")
        let starter=app.buttons["butler.guide.projects"]
        XCTAssertTrue(starter.waitForExistence(timeout:5));starter.click()
        XCTAssertTrue(app.scrollViews["projects.contents"].waitForExistence(timeout:5));XCTAssertFalse(app.scrollViews["butler.helpContents"].exists)
        XCTAssertFalse(app.buttons["projects.create"].exists);XCTAssertFalse(app.buttons["team.approve"].exists)
        app.buttons["project.detailsClose"].click();workElementGone(app.scrollViews["projects.contents"]) // project details is a sheet
        app.buttons["butler.help"].click();search.click();search.typeKey("a",modifierFlags:.command);search.typeText("compare saved")
        XCTAssertTrue(app.buttons["butler.guide.compare"].waitForExistence(timeout:5));app.buttons["butler.guide.compare"].click()
        XCTAssertTrue(app.scrollViews["roundtable.contents"].waitForExistence(timeout:5));XCTAssertFalse(app.buttons["team.approve"].exists)
        shot("Butler app-wide guidance — relevant English shortcuts, navigation only")
    }

    func test25ProjectMemorySaveSelectCancelCreateQuitReopenAndDefaultOff() throws {
        openProjectDetails()
        let edit=app.buttons["memory.edit"];reveal(edit,scrollID:"projects.contents");XCTAssertTrue(edit.isEnabled);edit.click()
        let goals=app.textViews["memory.editor.goals"]
        XCTAssertTrue(goals.waitForExistence(timeout:5));goals.click();goals.typeText("MEMORY GOAL: preserve the beige retro PC and readable controls")
        let assumptions=app.textViews["memory.editor.assumptions"];reveal(assumptions,scrollID:"memory.editorContents");assumptions.click();assumptions.typeText("PRIVATE ASSUMPTION: unmeasured energy use")
        shot("Project memory editor — separate owner goals and unverified assumptions")
        app.buttons["memory.save"].click();XCTAssertTrue(app.staticTexts["memory.savedRevision"].waitForExistence(timeout:8))
        edit.click();XCTAssertTrue(goals.waitForExistence(timeout:5));contains(goals,"MEMORY GOAL")
        goals.click();goals.typeKey("a",modifierFlags:.command);goals.typeText("UNSAVED MEMORY EDIT")
        app.buttons["memory.cancel"].click();let discard=app.windows.buttons["Discard edits"];XCTAssertTrue(discard.waitForExistence(timeout:5));discard.click()
        app.buttons["memory.selection"].click()
        let include=app.checkBoxes["memory.include.goals"];reveal(include,scrollID:"projects.contents");XCTAssertEqual(include.value as? Int,0);include.click()
        let task=app.textViews["projects.task"];reveal(task,scrollID:"projects.contents");task.click();task.typeText("Plan the next useful workspace improvement")
        reveal(app.buttons["projects.review"],scrollID:"projects.contents");app.buttons["projects.review"].click()
        XCTAssertTrue(app.buttons["projects.create"].waitForExistence(timeout:5));XCTAssertTrue(app.staticTexts["projects.contextNotice"].exists)
        let question=app.scrollViews["projects.reviewQuestion"].staticTexts.firstMatch
        let text=question.value as? String ?? question.label
        XCTAssertTrue(text.contains("MEMORY GOAL"));XCTAssertFalse(text.contains("PRIVATE ASSUMPTION"));XCTAssertFalse(text.contains("UNSAVED MEMORY EDIT"))
        shot("Project memory exact selection — full question, sharing notice, no model permission")
        app.buttons["projects.cancel"].click();reveal(app.buttons["projects.review"],scrollID:"projects.contents");app.buttons["projects.review"].click();XCTAssertTrue(app.buttons["projects.create"].waitForExistence(timeout:5));app.buttons["projects.create"].click()
        XCTAssertTrue(app.textViews["Planning question"].waitForExistence(timeout:8));contains(app.textViews["Planning question"],"MEMORY GOAL")
        XCTAssertFalse(app.buttons["team.approve"].exists)
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10))
        openProjectDetails();reveal(app.buttons["memory.selection"],scrollID:"projects.contents");app.buttons["memory.selection"].click()
        reveal(include,scrollID:"projects.contents");XCTAssertEqual(include.value as? Int,0)
        contains(app.staticTexts["memory.selectionSummary"],"No memory selected")
        shot("Project memory after Quit and reopen — saved data, sharing defaults off")
    }

    func test26ImportSavedDecisionRetainsDissentAndSourceInReviewedContext() throws {
        app.typeKey("2",modifierFlags:.command)
        let title=app.textFields["Session title"];XCTAssertTrue(title.waitForExistence(timeout:5));title.click();title.typeKey("a",modifierFlags:.command);title.typeText("Memory source decision")
        let question=app.textViews["Planning question"];question.click();question.typeKey("a",modifierFlags:.command);question.typeText("Should Butler keep his matching robotic hand?")
        reveal(app.buttons["decision.capture"],scrollID:"roundtable.contents");app.buttons["decision.capture"].click()
        let choice=app.textViews["decision.choice"];XCTAssertTrue(choice.waitForExistence(timeout:5));choice.click();choice.typeText("MEMORY DECISION: keep matching complete-character arms")
        let dissent=app.textViews["decision.dissent"];reveal(dissent,scrollID:"decision.contents");dissent.click();dissent.typeText("DISSENT: transition smoothness still needs inspection")
        app.buttons["decision.confirm"].click();XCTAssertTrue(app.buttons["decision.show"].waitForExistence(timeout:8))
        openProjectDetails();reveal(app.buttons["memory.edit"],scrollID:"projects.contents");app.buttons["memory.edit"].click()
        reveal(app.buttons["memory.import"],scrollID:"memory.editorContents");app.buttons["memory.import"].click()
        XCTAssertTrue(app.popUpButtons["memory.sourceSession"].waitForExistence(timeout:5));app.popUpButtons["memory.sourceSession"].click();app.menuItems["Memory source decision"].click()
        XCTAssertTrue(app.popUpButtons["memory.sourceDecision"].waitForExistence(timeout:5));app.popUpButtons["memory.sourceDecision"].click();app.menuItems["MEMORY DECISION: keep matching complete-character arms"].click()
        let review=app.scrollViews["memory.importReview"].staticTexts.firstMatch
        let original=review.value as? String ?? review.label
        XCTAssertTrue(original.contains("DISSENT:"));XCTAssertTrue(original.contains("Should Butler keep"));XCTAssertTrue(original.contains("Decision ID:"))
        shot("Import a saved owner decision — original question, dissent and source retained")
        app.buttons["memory.addDecision"].click();XCTAssertTrue(app.buttons["memory.save"].waitForExistence(timeout:5));app.buttons["memory.save"].click()
        XCTAssertTrue(app.buttons["memory.selection"].waitForExistence(timeout:8));app.buttons["memory.selection"].click()
        let imported=app.checkBoxes.matching(NSPredicate(format:"identifier BEGINSWITH %@","memory.includeDecision.")).firstMatch
        reveal(imported,scrollID:"projects.contents");XCTAssertEqual(imported.value as? Int,0);imported.click()
        let task=app.textViews["projects.task"];reveal(task,scrollID:"projects.contents");task.click();task.typeText("Continue the confirmed character direction")
        reveal(app.buttons["projects.review"],scrollID:"projects.contents");app.buttons["projects.review"].click();XCTAssertTrue(app.buttons["projects.create"].waitForExistence(timeout:5))
        let reviewed=app.scrollViews["projects.reviewQuestion"].staticTexts.firstMatch
        let text=reviewed.value as? String ?? reviewed.label
        XCTAssertTrue(text.contains("MEMORY DECISION"));XCTAssertTrue(text.contains("DISSENT:"));XCTAssertTrue(text.contains("Memory source decision"));XCTAssertFalse(text.contains("MEMORY GOAL"));XCTAssertFalse(text.contains("PRIVATE ASSUMPTION"))
        app.buttons["projects.create"].click();XCTAssertTrue(app.textViews["Planning question"].waitForExistence(timeout:8));contains(app.textViews["Planning question"],"DISSENT:")
        XCTAssertFalse(app.buttons["team.approve"].exists);XCTAssertFalse(app.buttons["worker.approve"].exists)
        shot("Saved project continuation — selected decision and dissent, no restored approval")
    }

    func test27OversizedMemorySelectionBlocksReviewAndProfileSwitchClearsSharing() throws {
        openProjectDetails();reveal(app.buttons["memory.edit"],scrollID:"projects.contents");app.buttons["memory.edit"].click()
        let goals=app.textViews["memory.editor.goals"];XCTAssertTrue(goals.waitForExistence(timeout:5));if goals.value as? String != String(repeating:"Goal context. ",count:280) {goals.click();goals.typeKey("a",modifierFlags:.command);goals.typeText(String(repeating:"Goal context. ",count:280))}
        let decisions=app.textViews["memory.editor.decisions"];reveal(decisions,scrollID:"memory.editorContents");if decisions.value as? String != String(repeating:"Owner decision. ",count:240) {decisions.click();decisions.typeKey("a",modifierFlags:.command);decisions.typeText(String(repeating:"Owner decision. ",count:240))}
        app.buttons["memory.save"].click();XCTAssertTrue(app.buttons["memory.selection"].waitForExistence(timeout:8));app.buttons["memory.selection"].click()
        let includeGoals=app.checkBoxes["memory.include.goals"],includeDecisions=app.checkBoxes["memory.include.decisions"]
        reveal(includeGoals,scrollID:"projects.contents");includeGoals.click();reveal(includeDecisions,scrollID:"projects.contents");includeDecisions.click()
        XCTAssertTrue(app.staticTexts["memory.selectionError"].exists)
        let task=app.textViews["projects.task"];reveal(task,scrollID:"projects.contents");task.click();task.typeText("Check context bounds")
        reveal(app.buttons["projects.review"],scrollID:"projects.contents");XCTAssertFalse(app.buttons["projects.review"].isEnabled)
        shot("Oversized selected project context — visible error, review blocked, no truncation")
        reveal(includeDecisions,scrollID:"projects.contents");includeDecisions.click()
        reveal(app.buttons["projects.review"],scrollID:"projects.contents");XCTAssertTrue(app.buttons["projects.review"].isEnabled)
        let profile=app.popUpButtons["projects.profile"];reveal(profile,scrollID:"projects.contents");profile.click();profile.menuItems["A game prototype"].click()
        XCTAssertTrue(app.staticTexts["memory.empty"].waitForExistence(timeout:5));contains(app.staticTexts["memory.selectionSummary"],"No memory selected")
        profile.click();profile.menuItems["BeanieKit"].click();XCTAssertTrue(app.buttons["memory.selection"].waitForExistence(timeout:5));app.buttons["memory.selection"].click()
        reveal(includeGoals,scrollID:"projects.contents");XCTAssertEqual(includeGoals.value as? Int,0);XCTAssertEqual(includeDecisions.value as? Int,0)
        shot("Project switching — separate memory, all sharing choices reset")
    }

    func test28SelectedProjectMemoryAppearsExactlyInCloudTeamApprovalWithoutRunning() throws {
        openProjectDetails();reveal(app.buttons["memory.edit"],scrollID:"projects.contents");app.buttons["memory.edit"].click()
        let goals=app.textViews["memory.editor.goals"];XCTAssertTrue(goals.waitForExistence(timeout:5))
        let largeGoal=String(repeating:"Goal context. ",count:280)
        if goals.value as? String != largeGoal {goals.click();goals.typeKey("a",modifierFlags:.command);goals.typeText(largeGoal)}
        app.buttons["memory.save"].click();XCTAssertTrue(app.buttons["memory.selection"].waitForExistence(timeout:8));app.buttons["memory.selection"].click()
        let include=app.checkBoxes["memory.include.goals"];reveal(include,scrollID:"projects.contents");include.click()
        let task=app.textViews["projects.task"];reveal(task,scrollID:"projects.contents");task.click();task.typeText("Review the full saved project context")
        reveal(app.buttons["projects.review"],scrollID:"projects.contents");app.buttons["projects.review"].click();XCTAssertTrue(app.buttons["projects.create"].waitForExistence(timeout:5));app.buttons["projects.create"].click()
        let question=app.textViews["Planning question"];XCTAssertTrue(question.waitForExistence(timeout:8));let frozen=try XCTUnwrap(question.value as? String)
        XCTAssertGreaterThan(frozen.utf8.count,2048);XCTAssertFalse(frozen.contains("PRIVATE ASSUMPTION"));XCTAssertFalse(frozen.contains("Owner decision."))
        reveal(app.buttons["team.open"],scrollID:"roundtable.contents");app.buttons["team.open"].click();XCTAssertTrue(app.buttons["team.check"].waitForExistence(timeout:5));app.buttons["team.check"].click();app.buttons["team.auto"].click();app.buttons["team.review"].click()
        XCTAssertTrue(app.buttons["team.approve"].waitForExistence(timeout:10),app.debugDescription)
        let reviewed=app.staticTexts["team.reviewQuestion"];XCTAssertEqual(reviewed.value as? String ?? reviewed.label,frozen)
        XCTAssertTrue(app.staticTexts["team.reviewContextNotice"].exists)
        shot("Cloud team approval — exact larger selected project context, no generation")
        app.buttons["team.cancelApproval"].click();XCTAssertFalse(app.buttons["team.approve"].exists);app.buttons["team.close"].click()
        XCTAssertFalse(app.buttons["team.resultState"].exists)
        quitApp();app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10))
        resumeSaved("BeanieKit · Review the full saved project context");XCTAssertTrue(question.waitForExistence(timeout:5));XCTAssertEqual(question.value as? String,frozen)
        XCTAssertFalse(app.buttons["team.approve"].exists)
        shot("Selected project question after reopen — frozen text, fresh run approval required")
    }

    func test56SavedWorkSourceTaskReviewCancelReplaceFreshFileAndQuitReopen() throws {
        let workerFolder=URL(fileURLWithPath:workspace).appendingPathComponent("local-data/source-worker")
        let beforeFolders=Set((try? FileManager.default.contentsOfDirectory(atPath:workerFolder.path)) ?? [])
        openSourceWorker();choosePatchSample()
        let brief=app.textViews["patch.brief"],old="EXISTING_OWNER_SOURCE_TASK"
        reveal(brief,scrollID:"patch.contents");tap(brief);brief.typeKey("a",modifierFlags:.command);brief.typeText(old)
        openProjectDetails()
        let add=app.buttons["work.add"];reveal(add,scrollID:"projects.contents");tap(add);fillWork(title:"SOURCE HANDOFF: compact controls")
        let notes=app.textViews["work.notes"];reveal(notes,scrollID:"work.editorContents");tap(notes);notes.typeText("PRIVATE_SOURCE_HANDOFF_NOTE")
        let prepare=app.buttons["work.prepareSourceTask"];reveal(prepare,scrollID:"work.editorContents");XCTAssertFalse(prepare.isEnabled)
        tap(app.buttons["work.save"]);workElementGone(app.buttons["work.cancel"]);XCTAssertTrue(add.waitForExistence(timeout:8));openLatestWork()
        reveal(prepare,scrollID:"work.editorContents");tap(prepare)
        let use=app.buttons["work.sourceTaskUse"];XCTAssertTrue(use.waitForExistence(timeout:5));XCTAssertTrue(use.isHittable)
        let exact=app.staticTexts["work.sourceTaskText"];contains(exact,"Keep compact approval controls reachable");contains(exact,"not verified results")
        let compiled=try XCTUnwrap(exact.value as? String ?? (exact.label.isEmpty ? nil:exact.label))
        XCTAssertFalse(compiled.contains("PRIVATE_"));XCTAssertFalse(compiled.contains(workspace));XCTAssertFalse(compiled.contains("patch.swift"))
        XCTAssertFalse(app.checkBoxes["work.sourceTaskIncludeReview"].exists)
        contains(app.staticTexts["work.sourceTaskNotice"],"Quit discards an unrun draft")
        let previous=app.staticTexts["work.sourceTaskPrevious"];reveal(previous,scrollID:"work.sourceTaskContents");contains(previous,old)
        let previousFile=app.staticTexts["work.sourceTaskPreviousSource"];reveal(previousFile,scrollID:"work.sourceTaskContents");contains(previousFile,"Source.swift");contains(previousFile,"SHA-256")
        shot("Exact saved-work source task — replacement and old file clearing reviewed, no run")
        tap(app.buttons["work.sourceTaskCancel"]);XCTAssertTrue(app.buttons["work.cancel"].waitForExistence(timeout:5));tap(app.buttons["work.cancel"])
        openSourceWorker();reveal(brief,scrollID:"patch.contents");XCTAssertEqual(brief.value as? String,old);XCTAssertTrue(app.staticTexts["patch.selected"].exists)
        openProjectDetails();openLatestWork();reveal(prepare,scrollID:"work.editorContents");tap(prepare);XCTAssertTrue(use.waitForExistence(timeout:5));tap(use)
        workElementGone(app.buttons["work.cancel"]);XCTAssertTrue(app.buttons["patch.choose"].waitForExistence(timeout:8))
        reveal(brief,scrollID:"patch.contents");XCTAssertEqual(brief.value as? String,compiled);XCTAssertFalse(app.staticTexts["patch.selected"].exists)
        XCTAssertFalse(app.buttons["patch.approve"].exists);XCTAssertFalse(app.buttons["sourceBuild.approve"].exists)
        let models=app.buttons["patch.models"];reveal(models,scrollID:"patch.contents");tap(models)
        let review=app.buttons["patch.reviewRun"];reveal(review,scrollID:"patch.contents");XCTAssertFalse(review.isEnabled)
        choosePatchSample();prepareSourceRun()
        let prompt=app.staticTexts["patch.reviewPrompt"];contains(prompt,compiled);contains(prompt,"Good ideas")
        XCTAssertFalse((prompt.value as? String ?? "").contains("PRIVATE_"))
        shot("Copied source task — fresh selected file and separate full model approval, no generation")
        tap(app.buttons["patch.cancelApproval"]);XCTAssertFalse(app.buttons["patch.approve"].exists)
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10));openSourceWorker()
        reveal(brief,scrollID:"patch.contents");XCTAssertNotEqual(brief.value as? String,compiled);XCTAssertFalse(app.staticTexts["patch.selected"].exists);XCTAssertFalse(app.buttons["patch.approve"].exists)
        openProjectDetails();openLatestWork();XCTAssertEqual(app.textFields["work.title"].value as? String,"SOURCE HANDOFF: compact controls")
        shot("Saved work after normal Quitreopen — criteria persist, unrun source draft and approvals do not")
        tap(app.buttons["work.cancel"])
        let afterFolders=Set((try? FileManager.default.contentsOfDirectory(atPath:workerFolder.path)) ?? []);XCTAssertEqual(beforeFolders,afterFolders)
        XCTAssertFalse(FileManager.default.fileExists(atPath:URL(fileURLWithPath:workspace).appendingPathComponent("local-data/roundtable/team-turns").path))
    }



    func workElementGone(_ element: XCUIElement) {
        let gone=XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:element)
        XCTAssertEqual(XCTWaiter.wait(for:[gone],timeout:12),.completed,app.debugDescription)
    }
    func fillWork(title: String) {
        let field=app.textFields["work.title"];XCTAssertTrue(field.waitForExistence(timeout:5));field.click();field.typeText(title)
        let outcome=app.textViews["work.outcome"];outcome.click();outcome.typeText("Keep compact approval controls reachable")
        let acceptance=app.textViews["work.acceptance"];reveal(acceptance,scrollID:"work.editorContents");acceptance.click();acceptance.typeText("Inspect the narrow native preview and keyboard dismissal")
    }
    func openLatestWork() {
        let open=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","work.open.")).firstMatch
        reveal(open,scrollID:"projects.contents");open.click();XCTAssertTrue(app.buttons["work.cancel"].waitForExistence(timeout:5))
    }
    func test32ProjectWorkSaveDiscardProfileIsolationAndQuitReopenWithoutExecution() throws {
        openProjectDetails();let add=app.buttons["work.add"];reveal(add,scrollID:"projects.contents");add.click()
        XCTAssertFalse(app.buttons["work.save"].isEnabled);fillWork(title:"WORK NATIVE: compact controls")
        let notes=app.textViews["work.notes"];reveal(notes,scrollID:"work.editorContents");notes.click();notes.typeText("PRIVATE WORK NOTE")
        XCTAssertFalse(app.buttons["work.review"].isEnabled)
        shot("Project work — explicit local outcome and acceptance, no execution")
        app.buttons["work.save"].click();workElementGone(app.buttons["work.cancel"]);XCTAssertTrue(add.waitForExistence(timeout:8));openLatestWork()
        contains(app.staticTexts["work.summary"],"Planned locally")
        reveal(notes,scrollID:"work.editorContents");notes.click();notes.typeText(" UNSAVED CHANGE")
        app.buttons["work.cancel"].click();let discard=app.windows.buttons["Discard edits"];XCTAssertTrue(discard.waitForExistence(timeout:5));discard.click();openLatestWork()
        reveal(notes,scrollID:"work.editorContents");XCTAssertEqual(notes.value as? String,"PRIVATE WORK NOTE");app.buttons["work.cancel"].click()
        let profile=app.popUpButtons["projects.profile"];reveal(profile,scrollID:"projects.contents");profile.click();profile.menuItems["A game prototype"].click()
        reveal(app.staticTexts["work.empty"],scrollID:"projects.contents");XCTAssertTrue(app.staticTexts["work.empty"].exists)
        reveal(profile,scrollID:"projects.contents");profile.click();profile.menuItems["BeanieKit"].click()
        // Project details is a sheet now, and Command-Q is ignored while it is open (recorded in the M1 report).
        app.buttons["project.detailsClose"].click();workElementGone(app.scrollViews["projects.contents"])
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10));openProjectDetails();openLatestWork()
        contains(app.staticTexts["work.summary"],"Planned locally");XCTAssertFalse(app.buttons["work.review"].isEnabled)
        shot("Project work after Quit and reopen — local record only, no restored run permission")
        app.buttons["work.cancel"].click();XCTAssertFalse(app.buttons["worker.approve"].exists);XCTAssertFalse(app.buttons["team.approve"].exists)
    }

    func test33DecisionToActualIsolatedBuildOwnerReviewPreviewAndReopen() throws {
        // Fixed in-memory generation, followed by the actual existing local compiler.
        let sourceTitle="Work source "+String(UUID().uuidString.prefix(6))
        app.typeKey("2",modifierFlags:.command)
        let title=app.textFields["Session title"];XCTAssertTrue(title.waitForExistence(timeout:5));title.click();title.typeKey("a",modifierFlags:.command);title.typeText(sourceTitle)
        let question=app.textViews["Planning question"];question.click();question.typeKey("a",modifierFlags:.command);question.typeText("How should compact approval controls improve?")
        reveal(app.buttons["decision.capture"],scrollID:"roundtable.contents");app.buttons["decision.capture"].click()
        let choice=app.textViews["decision.choice"];XCTAssertTrue(choice.waitForExistence(timeout:5));choice.click();choice.typeText("WORK DECISION: retain visible approval controls")
        let dissent=app.textViews["decision.dissent"];reveal(dissent,scrollID:"decision.contents");dissent.click();dissent.typeText("DISSENT: whole-app keyboard testing remains open")
        app.buttons["decision.confirm"].click();XCTAssertTrue(app.buttons["decision.show"].waitForExistence(timeout:8))
        app.buttons["butler.creative"].click();reveal(app.buttons["worker.models"]);app.buttons["worker.models"].click();reveal(app.buttons["worker.reviewRun"]);app.buttons["worker.reviewRun"].click()
        XCTAssertTrue(app.buttons["worker.approve"].waitForExistence(timeout:10));app.buttons["worker.approve"].click()
        let pending=app.staticTexts.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND (value == %@ OR label == %@)","worker.state.","awaitingBuild","awaitingBuild")).firstMatch
        XCTAssertTrue(pending.waitForExistence(timeout:80));let id=String(pending.identifier.dropFirst("worker.state.".count))
        let build=app.buttons["worker.reviewBuild."+id];reveal(build);build.click();XCTAssertTrue(app.buttons["worker.approve"].waitForExistence(timeout:10));app.buttons["worker.approve"].click()
        let built=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@ OR label == %@","built","built"),object:app.staticTexts["worker.state."+id]);XCTAssertEqual(XCTWaiter.wait(for:[built],timeout:130),.completed)
        let folder=URL(fileURLWithPath:workspace).appendingPathComponent("local-data/ui-worker/"+id)
        let receipt=try Data(contentsOf:folder.appendingPathComponent("build-receipt.json"))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath:folder.appendingPathComponent("UIWorkerPreview.app/Contents/MacOS/UIWorkerPreview").path))
        openProjectDetails();let add=app.buttons["work.add"];reveal(add,scrollID:"projects.contents");add.click();fillWork(title:"WORK LINK: compact approval preview")
        let source=app.buttons["work.import"];reveal(source,scrollID:"work.editorContents");source.click()
        XCTAssertTrue(app.popUpButtons["work.sourceSession"].waitForExistence(timeout:5));app.popUpButtons["work.sourceSession"].click();app.menuItems[sourceTitle].click()
        XCTAssertTrue(app.popUpButtons["work.sourceDecision"].waitForExistence(timeout:5));app.popUpButtons["work.sourceDecision"].click();app.menuItems["WORK DECISION: retain visible approval controls"].click()
        contains(app.scrollViews["work.importReview"].staticTexts.firstMatch,"DISSENT:");app.buttons["work.addDecision"].click();app.buttons["work.save"].click();workElementGone(app.buttons["work.cancel"]);XCTAssertTrue(add.waitForExistence(timeout:8));openLatestWork()
        let link=app.buttons["work.linkBuild"];reveal(link,scrollID:"work.editorContents");link.click();XCTAssertTrue(app.popUpButtons["work.buildSelection"].waitForExistence(timeout:5));app.popUpButtons["work.buildSelection"].click()
        let manifest=try XCTUnwrap(try JSONSerialization.jsonObject(with:Data(contentsOf:folder.appendingPathComponent("manifest.json"))) as? [String:Any])
        let style=try XCTUnwrap(manifest["style"] as? [String:Any]),headline=try XCTUnwrap(style["headline"] as? String)
        app.menuItems["UI candidate "+String(id.prefix(8))+" · "+headline].click()
        app.buttons["work.confirmBuild"].click();workElementGone(app.buttons["work.confirmBuild"]);XCTAssertTrue(app.buttons["work.save"].waitForExistence(timeout:10));XCTAssertFalse(app.buttons["work.review"].isEnabled)
        app.buttons["work.save"].click();workElementGone(app.buttons["work.cancel"]);XCTAssertTrue(add.waitForExistence(timeout:10));openLatestWork()
        let review=app.buttons["work.review"];reveal(review,scrollID:"work.editorContents");review.click();XCTAssertTrue(app.buttons["work.confirmAssessment"].waitForExistence(timeout:10))
        contains(app.staticTexts["work.reviewCriteria"],"narrow native preview")
        app.popUpButtons["work.verdict"].click();app.menuItems["Preview accepted by owner"].click()
        let reason=app.textViews["work.reason"];reason.click();reason.typeText("The bounded fixture preview keeps the intended controls reachable")
        let unresolved=app.textViews["work.unresolved"];reveal(unresolved,scrollID:"work.reviewContents");unresolved.click();unresolved.typeText("Not proof of whole-app quality or installation")
        let next=app.textViews["work.nextStep"];reveal(next,scrollID:"work.reviewContents");next.click();next.typeText("Review broader keyboard use next")
        shot("Owner review — exact acceptance scope, checked build and retained unresolved work")
        app.buttons["work.confirmAssessment"].click();workElementGone(app.buttons["work.cancel"]);XCTAssertTrue(add.waitForExistence(timeout:10));openLatestWork();contains(app.staticTexts["work.summary"],"Preview accepted by owner")
        contains(app.staticTexts["work.check."+id],"Files not rechecked")
        let criteria=app.textViews["work.acceptance"];reveal(criteria,scrollID:"work.editorContents");criteria.click();criteria.typeText("; also inspect titlebar focus")
        app.buttons["work.save"].click();workElementGone(app.buttons["work.cancel"]);XCTAssertTrue(add.waitForExistence(timeout:10));openLatestWork();contains(app.staticTexts["work.summary"],"earlier review is historical")
        let preview=app.buttons["work.preview."+id];reveal(preview,scrollID:"work.editorContents");preview.click();XCTAssertTrue(app.buttons["worker.closePreview"].waitForExistence(timeout:12))
        shot("Linked saved appearance — checked historical build, explicit current-renderer view")
        app.buttons["worker.closePreview"].click();app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10));openProjectDetails();openLatestWork()
        contains(app.staticTexts["work.summary"],"earlier review is historical");contains(app.staticTexts["work.check."+id],"Files not rechecked")
        XCTAssertEqual(try Data(contentsOf:folder.appendingPathComponent("build-receipt.json")),receipt)
        shot("Decision and build review after Quit/reopen — historical judgment, no artifact recheck or run restored")
        app.buttons["work.cancel"].click();XCTAssertFalse(app.buttons["worker.approve"].exists);XCTAssertFalse(app.buttons["team.approve"].exists)
    }

    func test35SavedDecisionFollowUpReviewPrivacyOriginAndQuitReopen() throws {
        app.typeKey("2",modifierFlags:.command)
        let title=app.textFields["Session title"],sourceTitle="Follow-up source " + String(UUID().uuidString.prefix(8))
        XCTAssertTrue(title.waitForExistence(timeout:5));title.click();title.typeKey("a",modifierFlags:.command);title.typeText(sourceTitle)
        let question=app.textViews["Planning question"];question.click();question.typeKey("a",modifierFlags:.command);question.typeText("Which Butler animation should we inspect next?")
        let notes=app.textViews["Session notes"];notes.click();notes.typeText("PRIVATE_SAVED_FOLLOWUP_NOTE")
        reveal(app.buttons["decision.capture"],scrollID:"roundtable.contents");app.buttons["decision.capture"].click()
        XCTAssertTrue(app.buttons["decision.confirm"].waitForExistence(timeout:5))
        app.textViews["decision.choice"].click();app.textViews["decision.choice"].typeText("Preserve the original Butler identity")
        app.textViews["decision.rationale"].click();app.textViews["decision.rationale"].typeText("Keep the character recognizable")
        app.textViews["decision.dissent"].click();app.textViews["decision.dissent"].typeText("Hand motion still needs owner review")
        app.buttons["decision.confirm"].click();workElementGone(app.buttons["decision.cancel"])
        reveal(notes,scrollID:"roundtable.contents");notes.click();notes.typeKey("a",modifierFlags:.command);notes.typeText("PRIVATE_UNSAVED_FOLLOWUP_NOTE")
        reveal(app.buttons["decision.show"],scrollID:"roundtable.contents");app.buttons["decision.show"].click()
        let follow=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","followup.open.")).firstMatch
        reveal(follow,scrollID:"roundtable.contents");follow.click()
        XCTAssertTrue(app.buttons["followup.cancel"].waitForExistence(timeout:8))
        let next=app.textViews["followup.question"];next.click();next.typeText("What evidence would resolve the recorded dissent?")
        app.buttons["followup.review"].click()
        let exact=app.staticTexts["followup.reviewQuestion"];contains(exact,"Hand motion still needs owner review")
        XCTAssertFalse((exact.value as? String ?? exact.label).contains("PRIVATE_"))
        XCTAssertFalse(app.buttons["followup.create"].isEnabled)
        reveal(app.checkBoxes["followup.discard"],scrollID:"followup.contents");app.checkBoxes["followup.discard"].click()
        XCTAssertTrue(app.buttons["followup.create"].isEnabled);shot("Exact follow-up review — complete selected dissent, explicit unsaved edit choice, no run permission")
        app.buttons["followup.create"].click();workElementGone(app.buttons["followup.cancel"])
        let childTitle=try XCTUnwrap(title.value as? String)
        XCTAssertTrue(childTitle.hasPrefix("Follow-up · "));contains(question,"What evidence would resolve the recorded dissent?")
        XCTAssertFalse((question.value as? String ?? "").contains("PRIVATE_"));XCTAssertEqual(notes.value as? String,"")
        let origin=app.buttons["followup.originOpen"];reveal(origin,scrollID:"roundtable.contents");origin.click()
        XCTAssertTrue(app.buttons["followup.originClose"].waitForExistence(timeout:5));contains(app.staticTexts["followup.originContext"],"Hand motion still needs owner review")
        app.buttons["followup.originClose"].click();XCTAssertFalse(app.buttons["team.approve"].exists)
        quitApp();app.launch()
        XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10))
        resumeSaved(childTitle)
        XCTAssertEqual(title.value as? String,childTitle);reveal(origin,scrollID:"roundtable.contents");origin.click()
        XCTAssertTrue(app.buttons["followup.originSource"].waitForExistence(timeout:5));shot("Saved follow-up origin after Quit/reopen — no approval restored")
        app.buttons["followup.originSource"].click();workElementGone(app.buttons["followup.originClose"])
        XCTAssertEqual(title.value as? String,sourceTitle);XCTAssertEqual(notes.value as? String,"PRIVATE_SAVED_FOLLOWUP_NOTE")
        XCTAssertFalse(app.buttons["team.approve"].exists);XCTAssertFalse(app.buttons["worker.approve"].exists)
    }
    func test39SavedWorkAppearanceBriefCancelCopyFreshApprovalAndQuitReopen() throws {
        let oldBrief="EXISTING_OWNER_WORKER_BRIEF",executionBefore=executionSnapshot()
        let workerBrief=app.textViews["worker.brief"];reveal(workerBrief);tap(workerBrief);workerBrief.typeKey("a",modifierFlags:.command);workerBrief.typeText(oldBrief)
        openProjectDetails()
        let add=app.buttons["work.add"];reveal(add,scrollID:"projects.contents");tap(add)
        fillWork(title:"HANDOFF NATIVE: compact controls")
        let notes=app.textViews["work.notes"];reveal(notes,scrollID:"work.editorContents");tap(notes);notes.typeText("PRIVATE_APPEARANCE_HANDOFF_NOTE")
        let prepare=app.buttons["work.prepareAppearance"];reveal(prepare,scrollID:"work.editorContents");XCTAssertFalse(prepare.isEnabled)
        tap(app.buttons["work.save"]);workElementGone(app.buttons["work.cancel"]);XCTAssertTrue(add.waitForExistence(timeout:8));openLatestWork()
        reveal(prepare,scrollID:"work.editorContents");tap(prepare)
        let use=app.buttons["work.handoffUse"];XCTAssertTrue(use.waitForExistence(timeout:5))
        let exact=app.staticTexts["work.handoffText"];contains(exact,"Keep compact approval controls reachable")
        contains(exact,"Inspect the narrow native preview and keyboard dismissal")
        contains(exact,"not rechecked");XCTAssertFalse((exact.value as? String ?? exact.label).contains("PRIVATE_"))
        XCTAssertFalse(app.checkBoxes["work.handoffIncludeReview"].exists)
        let compiled=try XCTUnwrap(exact.value as? String ?? (exact.label.isEmpty ? nil : exact.label))
        contains(app.staticTexts["work.handoffSize"],"/ 2048")
        let previous=app.staticTexts["work.handoffPrevious"];reveal(previous,scrollID:"work.handoffContents");contains(previous,oldBrief)
        shot("Exact appearance-only handoff — explicit replacement, source snapshot, notes excluded, no run")
        tap(app.buttons["work.handoffCancel"]);XCTAssertTrue(app.buttons["work.cancel"].waitForExistence(timeout:5))
        tap(app.buttons["work.cancel"]);app.typeKey("3",modifierFlags:.command)
        reveal(workerBrief);XCTAssertEqual(workerBrief.value as? String,oldBrief)
        openProjectDetails();openLatestWork();reveal(prepare,scrollID:"work.editorContents");tap(prepare)
        XCTAssertTrue(use.waitForExistence(timeout:5));tap(use);workElementGone(app.buttons["work.cancel"])
        XCTAssertTrue(app.scrollViews["creative.contents"].waitForExistence(timeout:8));reveal(workerBrief)
        XCTAssertEqual(workerBrief.value as? String,compiled)
        XCTAssertFalse(app.buttons["worker.approve"].exists);XCTAssertFalse(app.buttons["team.approve"].exists)
        let models=app.buttons["worker.models"];reveal(models);tap(models)
        let review=app.buttons["worker.reviewRun"];XCTAssertTrue(review.waitForExistence(timeout:8));reveal(review);tap(review)
        XCTAssertTrue(app.buttons["worker.approve"].waitForExistence(timeout:8))
        contains(app.staticTexts["worker.reviewPrompt"],compiled)
        XCTAssertFalse((app.staticTexts["worker.reviewPrompt"].value as? String ?? "").contains("PRIVATE_"))
        shot("Copied appearance brief still requires a fresh separate model approval")
        tap(app.buttons["worker.cancelApproval"]);XCTAssertFalse(app.buttons["worker.approve"].exists)
        XCTAssertEqual(executionSnapshot(),executionBefore,"Preparation must create no worker job or model/build request")
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch()
        XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10));app.typeKey("3",modifierFlags:.command);reveal(workerBrief)
        XCTAssertNotEqual(workerBrief.value as? String,compiled,"Unrun worker draft is intentionally ephemeral")
        openProjectDetails();openLatestWork()
        contains(app.textViews["work.outcome"],"Keep compact approval controls reachable")
        reveal(notes,scrollID:"work.editorContents");XCTAssertEqual(notes.value as? String,"PRIVATE_APPEARANCE_HANDOFF_NOTE")
        XCTAssertFalse(app.buttons["worker.approve"].exists);XCTAssertFalse(app.buttons["team.approve"].exists)
        shot("Saved work after Quit/reopen — exact criteria retained, no run or copied draft restored")
        tap(app.buttons["work.cancel"])
    }
    func test40ClaudeProtocolFailureShowsSafeFactsAndReopensWithoutApproval() throws {
        try rejectedTeamResult(protocolFacts: true)
    }
    func test41LocalAppearanceCancelCompareSaveQuitReopenWithoutModelOrBuild() throws {
        let parent = "11111111-1111-4111-8111-111111111141"
        let edit = app.buttons["variant.edit." + parent]
        func open() {
            reveal(edit); edit.click(); XCTAssertTrue(app.textFields["variant.headline"].waitForExistence(timeout:5))
            contains(app.staticTexts["variant.scope"],"current app renderer")
            XCTAssertFalse(app.buttons["variant.save"].isEnabled)
            for id in ["variant.save","variant.cancel","variant.reset"] {
                let button = app.buttons[id];XCTAssertTrue(button.isHittable);XCTAssertTrue(app.windows.firstMatch.frame.contains(button.frame))
            }
        }
        func replaceHeadline(_ value: String) {
            let field = app.textFields["variant.headline"];field.click();field.typeKey("a",modifierFlags:.command);field.typeText(value)
            XCTAssertEqual(field.value as? String,value)
        }
        open();replaceHeadline(String(repeating:"x",count:97))
        XCTAssertFalse(app.buttons["variant.save"].isEnabled);XCTAssertTrue(app.staticTexts["variant.validation"].exists)
        app.buttons["variant.reset"].click()
        let reset = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@","Local lab baseline"),object:app.textFields["variant.headline"])
        XCTAssertEqual(XCTWaiter.wait(for:[reset],timeout:5),.completed)
        replaceHeadline("Discard this local draft");app.buttons["variant.cancel"].click();app.windows.firstMatch.buttons["Discard local edits"].click()
        XCTAssertFalse(app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","variant.open.")).firstMatch.exists)
        open();replaceHeadline("A brighter pixel workshop")
        app.popUpButtons["variant.layout"].click();app.menuItems["Stacked"].click()
        app.popUpButtons["variant.accent"].click();app.menuItems["Brass"].click()
        XCTAssertTrue(app.staticTexts["Local lab baseline"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["A brighter pixel workshop"].firstMatch.exists)
        XCTAssertFalse(app.buttons["worker.approve"].exists);XCTAssertFalse(app.buttons["team.approve"].exists)
        shot("Local appearance lab — original and owner edits, no model or build")
        app.buttons["variant.save"].click();XCTAssertFalse(app.textFields["variant.headline"].waitForExistence(timeout:2))
        let saved = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","variant.open.")).firstMatch
        reveal(saved);saved.click();XCTAssertTrue(app.textFields["variant.headline"].waitForExistence(timeout:5))
        XCTAssertEqual(app.textFields["variant.headline"].value as? String,"A brighter pixel workshop")
        contains(app.staticTexts["variant.origin"],"Edited by you");XCTAssertFalse(app.buttons["variant.save"].isEnabled)
        app.typeKey(XCUIKeyboardKey.escape.rawValue,modifierFlags:[])
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch()
        XCTAssertTrue(app.buttons["butler.creative"].waitForExistence(timeout:10));app.buttons["butler.creative"].click()
        reveal(saved);saved.click();XCTAssertTrue(app.textFields["variant.headline"].waitForExistence(timeout:5))
        XCTAssertEqual(app.textFields["variant.headline"].value as? String,"A brighter pixel workshop")
        contains(app.staticTexts["variant.origin"],"Edited by you")
        XCTAssertFalse(app.buttons["variant.save"].isEnabled);XCTAssertFalse(app.buttons["worker.approve"].exists);XCTAssertFalse(app.buttons["team.approve"].exists)
        shot("Local owner variant after Quit/reopen — frozen original, no restored approval")
        app.buttons["variant.cancel"].click()
    }
    func test42FailedLocalVariantSaveRetainsEditsAndPreventsQuitUntilExplicitDiscard() throws {
        let window=app.windows.firstMatch
        resizeWindow(by: CGVector(dx: -420, dy: -260))
        XCTAssertLessThanOrEqual(window.frame.width,1000);XCTAssertLessThanOrEqual(window.frame.height,760)
        let edit=app.buttons["variant.edit.11111111-1111-4111-8111-111111111141"];reveal(edit);edit.click()
        let headline=app.textFields["variant.headline"];XCTAssertTrue(headline.waitForExistence(timeout:5))
        headline.click();headline.typeKey("a",modifierFlags:.command);headline.typeText("Keep my unsaved local style")
        app.buttons["variant.save"].click();contains(app.staticTexts["variant.error"],"retained in memory")
        for id in ["variant.save","variant.cancel"] { XCTAssertTrue(app.buttons[id].isHittable);XCTAssertTrue(window.frame.contains(app.buttons[id].frame)) }
        XCTAssertEqual(app.buttons["variant.save"].label,"Retry exact local save")
        XCTAssertFalse(headline.isEnabled)
        app.buttons["variant.save"].click();contains(app.staticTexts["variant.error"],"fixture local save rejected")
        app.typeKey("q",modifierFlags:.command);XCTAssertFalse(app.wait(for:.notRunning,timeout:2))
        XCTAssertEqual(headline.value as? String,"Keep my unsaved local style")
        contains(app.staticTexts["variant.error"],"retained in memory")
        shot("Failed local save — draft retained and normal Quit refused")
        app.buttons["variant.cancel"].click();app.windows.firstMatch.buttons["Discard local edits"].click()
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch()
        XCTAssertTrue(app.buttons["butler.creative"].waitForExistence(timeout:10));app.buttons["butler.creative"].click()
        reveal(edit);XCTAssertFalse(app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","variant.open.")).firstMatch.exists)
        XCTAssertFalse(app.buttons["worker.approve"].exists);XCTAssertFalse(app.buttons["team.approve"].exists)
        shot("Reopened after explicit unsaved-style discard — original retained, no variant or approval")
    }
    func test43QuitWaitsForAcceptedLocalVariantSaveThenReopensExactlyOnce() throws {
        let window=app.windows.firstMatch
        resizeWindow(by: CGVector(dx: -420, dy: -260))
        XCTAssertLessThanOrEqual(window.frame.width,1000);XCTAssertLessThanOrEqual(window.frame.height,760)
        let edit=app.buttons["variant.edit.11111111-1111-4111-8111-111111111141"];reveal(edit);edit.click()
        let headline=app.textFields["variant.headline"];XCTAssertTrue(headline.waitForExistence(timeout:5))
        headline.click();headline.typeKey("a",modifierFlags:.command);headline.typeText("A brighter pixel workshop")
        app.popUpButtons["variant.layout"].click();app.menuItems["Stacked"].click()
        app.popUpButtons["variant.accent"].click();app.menuItems["Brass"].click()
        for id in ["variant.save","variant.cancel"] { XCTAssertTrue(app.buttons[id].isHittable);XCTAssertTrue(window.frame.contains(app.buttons[id].frame)) }
        app.buttons["variant.save"].click();app.typeKey("q",modifierFlags:.command)
        XCTAssertFalse(app.wait(for:.notRunning,timeout:1),"Quit must wait for the accepted six-second fixture save")
        let quit = app.wait(for:.notRunning,timeout:12)
        if !quit { shot("Accepted save finished but Quit stayed open — diagnostic fixture") }
        XCTAssertTrue(quit);app.launch()
        XCTAssertTrue(app.buttons["butler.creative"].waitForExistence(timeout:10));app.buttons["butler.creative"].click()
        let saved=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","variant.open.")).firstMatch;reveal(saved);saved.click()
        XCTAssertTrue(headline.waitForExistence(timeout:5));XCTAssertEqual(headline.value as? String,"A brighter pixel workshop")
        contains(app.staticTexts["variant.origin"],"Edited by you")
        XCTAssertFalse(app.buttons["variant.save"].isEnabled);XCTAssertFalse(app.buttons["worker.approve"].exists)
        shot("Accepted save finished before normal Quit — one owner variant after reopen")
        app.buttons["variant.cancel"].click()
    }
    private func savedLocalVariantID() throws -> String {
        let data = try Data(contentsOf: URL(fileURLWithPath:workspace).appendingPathComponent("local-appearance-variant-fixture.json"))
        return try XCTUnwrap((JSONSerialization.jsonObject(with:data) as? [String:Any])?["id"] as? String)
    }
    private func stageLocalBuild() throws -> String {
        let button = app.buttons["localBuild.stage." + (try savedLocalVariantID())]; reveal(button); button.click()
        XCTAssertTrue(app.buttons["localBuild.approve"].waitForExistence(timeout:8))
        contains(app.staticTexts["localBuild.scope"],"does not compile")
        app.buttons["localBuild.approve"].click()
        let state = app.staticTexts.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND (value == %@ OR label == %@)","localBuild.state.","awaitingBuild","awaitingBuild")).firstMatch
        XCTAssertTrue(state.waitForExistence(timeout:30))
        return String(state.identifier.dropFirst("localBuild.state.".count))
    }
    private func approveLocalCompilation(_ id: String) {
        let button = app.buttons["localBuild.build." + id]; reveal(button); button.click()
        XCTAssertTrue(app.buttons["localBuild.approve"].waitForExistence(timeout:10))
        contains(app.staticTexts["localBuild.patch"],"Your own pixel workshop")
        app.buttons["localBuild.approve"].click()
    }
    private func waitLocalBuilt(_ id: String) {
        let done = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@ OR label == %@","built","built"),object:app.staticTexts["localBuild.state."+id])
        XCTAssertEqual(XCTWaiter.wait(for:[done],timeout:130),.completed,app.debugDescription)
    }
    private func openLocalStandalone(_ id: String) -> XCUIApplication {
        // Newly generated apps are selected by their exact URL. XCTest's
        // bundle-ID discovery does not necessarily index disposable folders.
        let target = URL(fileURLWithPath:workspace).appendingPathComponent("local-data/ui-worker/" + id + "/UIWorkerPreview.app")
        let preview = XCUIApplication(url: target)
        addTeardownBlock { preview.terminate() }
        let open = app.buttons["localBuild.open." + id]; reveal(open); open.click()
        contains(app.staticTexts["localBuild.opened." + id],"exact selected app path confirmed")
        XCTAssertTrue(preview.wait(for:.runningForeground,timeout:20))
        XCTAssertTrue(preview.staticTexts["Your own pixel workshop"].waitForExistence(timeout:10),preview.debugDescription)
        return preview
    }
    func test44LocalVariantActualPatchTwoNativePreviewsAndQuitReopen() throws {
        let stage = app.buttons["localBuild.stage." + (try savedLocalVariantID())]; reveal(stage); stage.click()
        XCTAssertTrue(app.buttons["localBuild.cancel"].waitForExistence(timeout:8))
        for id in ["localBuild.approve","localBuild.cancel"] { XCTAssertTrue(app.windows.firstMatch.frame.contains(app.buttons[id].frame)) }
        shot("Owner local patch review — exact style, renderer and separate build gate")
        app.buttons["localBuild.cancel"].click()
        XCTAssertFalse(FileManager.default.fileExists(atPath:URL(fileURLWithPath:workspace).appendingPathComponent("local-data/ui-worker").path))
        let first = try stageLocalBuild(), folder = URL(fileURLWithPath:workspace).appendingPathComponent("local-data/ui-worker/" + first)
        XCTAssertFalse(FileManager.default.fileExists(atPath:folder.appendingPathComponent("build-receipt.json").path))
        let compile = app.buttons["localBuild.build." + first]; reveal(compile); compile.click()
        XCTAssertTrue(app.buttons["localBuild.approve"].waitForExistence(timeout:10))
        contains(app.staticTexts["localBuild.patch"],"Your own pixel workshop")
        shot("Exact owner patch — separate approval before real fixed-source compilation")
        app.buttons["localBuild.cancel"].click()
        XCTAssertFalse(FileManager.default.fileExists(atPath:folder.appendingPathComponent("build-request.json").path))
        approveLocalCompilation(first); waitLocalBuilt(first)
        let receipt = try Data(contentsOf:folder.appendingPathComponent("build-receipt.json")), one = openLocalStandalone(first)
        defer { one.terminate() }
        let manifest=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:folder.appendingPathComponent("manifest.json"))) as? [String:Any])
        XCTAssertEqual(manifest["version"] as? Int,3)
        XCTAssertFalse(FileManager.default.fileExists(atPath:folder.appendingPathComponent("ButlerContactRig.swift").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath:folder.appendingPathComponent("ButlerAttachedRig.swift").path))
        one.buttons["worker.previewHelp"].click()
        XCTAssertTrue(one.buttons["worker.previewScratch"].isHittable)
        one.buttons["worker.previewScratch"].click();Thread.sleep(forTimeInterval:0.75)
        let contactCapture=XCTAttachment(screenshot:one.windows.firstMatch.screenshot());contactCapture.name="Actual renderer3 standalone — complete-character scratch";contactCapture.lifetime = .keepAlways;add(contactCapture)
        one.checkBoxes["worker.previewMotion"].click()
        XCTAssertFalse(one.buttons["worker.previewScratch"].isEnabled)
        let stopped=one.images["worker.previewHeroButler"].screenshot().pngRepresentation
        Thread.sleep(forTimeInterval:0.35)
        XCTAssertEqual(stopped,one.images["worker.previewHeroButler"].screenshot().pngRepresentation)
        let capture = XCTAttachment(screenshot:one.windows.firstMatch.screenshot());capture.name="Actual compiled owner preview A — own edited style";capture.lifetime = .keepAlways;add(capture)
        app.activate()
        let second = try stageLocalBuild(); XCTAssertNotEqual(first, second)
        approveLocalCompilation(second); waitLocalBuilt(second)
        let two = openLocalStandalone(second); defer { two.terminate() }
        XCTAssertTrue(one.state == .runningBackground || one.state == .runningForeground)
        XCTAssertEqual(two.state,.runningForeground)
        let secondCapture = XCTAttachment(screenshot:two.windows.firstMatch.screenshot());secondCapture.name="Actual compiled owner preview B — distinct instance while A remains running";secondCapture.lifetime = .keepAlways;add(secondCapture)
        one.terminate(); two.terminate(); app.activate()
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch()
        XCTAssertTrue(app.buttons["butler.creative"].waitForExistence(timeout:10));app.buttons["butler.creative"].click()
        reveal(app.buttons["localBuild.open." + second]);contains(app.staticTexts["localBuild.state." + first],"built");contains(app.staticTexts["localBuild.state." + second],"built")
        XCTAssertEqual(try Data(contentsOf:folder.appendingPathComponent("build-receipt.json")),receipt)
        XCTAssertFalse(app.buttons["localBuild.approve"].exists);XCTAssertFalse(app.buttons["worker.approve"].exists);XCTAssertFalse(app.buttons["team.approve"].exists)
        shot("Two owner build results after normal Quitreopen — no restored approval")
    }
    func test45LocalBuildUnsavedResultRefusesQuitAndRetryOnlySaves() throws {
        let id = try stageLocalBuild()
        contains(app.staticTexts["localBuild.persistence." + id],"Unsaved result retained in memory")
        XCTAssertFalse(app.staticTexts["localBuild.persistence." + id].label.contains("Saved evidence"))
        XCTAssertFalse(app.buttons["localBuild.build." + id].isEnabled)
        XCTAssertFalse(app.buttons["worker.reviewBuild.11111111-1111-4111-8111-111111111141"].isEnabled)
        app.typeKey("q",modifierFlags:.command);XCTAssertFalse(app.wait(for:.notRunning,timeout:2))
        reveal(app.staticTexts["localBuild.persistence." + id])
        shot("Unsaved local build evidence — truthful memory label and Quit refusal")
        let root = URL(fileURLWithPath:workspace)
        XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent("local-data/ui-worker/" + id + "/build-request.json").path))
        // The disposable app fixture repairs only its rejecting trigger when
        // this explicit save action is clicked; this runner remains read-only.
        let retry = app.buttons["localBuild.retrySave"];reveal(retry);retry.click()
        contains(app.staticTexts["localBuild.persistence." + id],"Saved evidence")
        XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent("local-data/ui-worker/" + id + "/build-request.json").path))
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch()
        XCTAssertTrue(app.buttons["butler.creative"].waitForExistence(timeout:10));app.buttons["butler.creative"].click()
        reveal(app.buttons["localBuild.build." + id]);contains(app.staticTexts["localBuild.state." + id],"awaitingBuild")
        XCTAssertFalse(app.buttons["localBuild.approve"].exists)
        shot("Recovered local result after persistence-only retry and Quitreopen — compiler never ran")
    }
    func test46QuitCancelsActualLocalCompilationAndReopenNeverResumes() throws {
        let id = try stageLocalBuild(); approveLocalCompilation(id)
        let folder = URL(fileURLWithPath:workspace).appendingPathComponent("local-data/ui-worker/" + id)
        let consumed = XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in FileManager.default.fileExists(atPath:folder.appendingPathComponent("build-consumed").path) },object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[consumed],timeout:30),.completed)
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:15));app.launch()
        XCTAssertTrue(app.buttons["butler.creative"].waitForExistence(timeout:10));app.buttons["butler.creative"].click()
        reveal(app.staticTexts["localBuild.state." + id]);contains(app.staticTexts["localBuild.state." + id],"cancelled")
        contains(app.staticTexts["localBuild.message." + id],"Cancelled. Partial files remain")
        contains(app.staticTexts["localBuild.persistence." + id],"no verified preview available")
        XCTAssertFalse(FileManager.default.fileExists(atPath:folder.appendingPathComponent("build-receipt.json").path))
        XCTAssertFalse(app.buttons["localBuild.approve"].exists);XCTAssertFalse(app.buttons["localBuild.build." + id].exists)
        shot("Cancelled actual local compilation after normal Quitreopen — partial files retained, no resume")
    }
    func test37RejectedPeerTurnShowsReasonUsageAndSavedOutcomeAfterReopen() throws {
        try rejectedTeamResult(protocolFacts: false)
    }
    private func rejectedTeamResult(protocolFacts: Bool) throws {
        app.typeKey("2",modifierFlags:.command)
        let title=app.textFields["Session title"],name="Stopped team fixture " + String(UUID().uuidString.prefix(8))
        XCTAssertTrue(title.waitForExistence(timeout:5));title.click();title.typeKey("a",modifierFlags:.command);title.typeText(name)
        let question=app.textViews["Planning question"];question.click();question.typeKey("a",modifierFlags:.command)
        question.typeText("AUTO TEAM UI FIXTURE: explain one saved reply and a rejected second request.")
        reveal(app.buttons["team.open"],scrollID:"roundtable.contents");app.buttons["team.open"].click()
        XCTAssertTrue(app.buttons["team.check"].waitForExistence(timeout:5));app.buttons["team.check"].click()
        if protocolFacts { app.checkBoxes["team.provider.claude"].click() }
        app.buttons["team.auto"].click();app.buttons["team.review"].click()
        XCTAssertTrue(app.buttons["team.approve"].waitForExistence(timeout:10));app.buttons["team.approve"].click()
        contains(app.staticTexts["team.resultState"],"1 reply received · 2/8 model turns started")
        contains(app.staticTexts["team.outcomeTitle"],"Discussion stopped")
        let reason=protocolFacts ? "Claude result: error result; HTTP 429; 0 provider-reported turns; API request failed; 1 error entry" : "OFFLINE FIXTURE: selected provider rejected"
        contains(app.staticTexts["team.outcomeReason"],reason)
        if protocolFacts {
            let text=app.staticTexts["team.outcomeReason"].value as? String ?? app.staticTexts["team.outcomeReason"].label
            XCTAssertFalse(text.contains("PRIVATE_"));XCTAssertTrue(text.contains("Usage may be unknown"));XCTAssertTrue(text.contains("No retry"))
        }
        contains(app.staticTexts["team.outcomeUsage"],"12 reported tokens + unknown usage")
        contains(app.staticTexts["team.step.2"],"interrupted or rejected")
        contains(app.staticTexts["team.step.3"],"not reached")
        contains(app.staticTexts["team.outcomePersistence"],"Saved locally")
        XCTAssertTrue(app.buttons["team.viewReplies"].isHittable);XCTAssertFalse(app.buttons["team.approve"].exists)
        shot("Stopped team — reason, attempted turns, received replies and unknown usage")
        app.buttons["team.viewReplies"].click()
        let reply=app.buttons["live.reply.Independent proposal 1"];reveal(reply,scrollID:"roundtable.contents");reply.click()
        contains(app.staticTexts["live.response.Independent proposal 1"],"AUTO TEAM UI FIXTURE ANSWER-0")
        XCTAssertFalse(app.buttons["live.reply.Independent proposal 3"].exists)
        quitApp();app.launch()
        XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10))
        resumeSaved(name)
        reveal(app.buttons["team.open"],scrollID:"roundtable.contents");app.buttons["team.open"].click()
        contains(app.staticTexts["team.resultState"],"1 reply received · 2/8 model turns started")
        contains(app.staticTexts["team.outcomeReason"],reason)
        contains(app.staticTexts["team.outcomePersistence"],"Saved locally")
        XCTAssertFalse(app.buttons["team.review"].isEnabled);XCTAssertFalse(app.buttons["team.approve"].exists)
        shot("Stopped team after normal Quit/reopen — saved outcome and fresh review required")
        app.buttons["team.close"].click()
    }
    func test36ValidatedLateReplyStopsTeamRetainsKnownEvidenceAndReopensWithoutApproval() throws {
        app.typeKey("2",modifierFlags:.command)
        let title=app.textFields["Session title"],name="Late reply fixture " + String(UUID().uuidString.prefix(8))
        XCTAssertTrue(title.waitForExistence(timeout:5));title.click();title.typeKey("a",modifierFlags:.command);title.typeText(name)
        let question=app.textViews["Planning question"];question.click();question.typeKey("a",modifierFlags:.command);question.typeText("AUTO TEAM UI FIXTURE: how should BeanieKit explain a late planning reply?")
        reveal(app.buttons["team.open"],scrollID:"roundtable.contents");app.buttons["team.open"].click()
        XCTAssertTrue(app.buttons["team.check"].waitForExistence(timeout:5));app.buttons["team.check"].click();app.buttons["team.auto"].click();app.buttons["team.review"].click()
        XCTAssertTrue(app.buttons["team.approve"].waitForExistence(timeout:10));contains(app.staticTexts["team.reviewLimits"],"Time limits include Mac sleep")
        shot("Exact approval — fixed late-reply fixture, no real model")
        app.buttons["team.approve"].click();contains(app.staticTexts["team.resultState"],"failed");contains(app.staticTexts["team.resultState"],"1/8 model turns")
        contains(app.staticTexts["team.resultState"],"1 reply received")
        contains(app.staticTexts["team.outcomeReason"],"deadline")
        XCTAssertFalse((app.staticTexts["team.outcomeUsage"].value as? String ?? app.staticTexts["team.outcomeUsage"].label).contains("unknown usage"))
        app.buttons["team.close"].click()
        let first=app.buttons["live.reply.Independent proposal 1"];reveal(first,scrollID:"roundtable.contents");first.click()
        contains(app.staticTexts["live.response.Independent proposal 1"],"AUTO TEAM UI FIXTURE ANSWER-0")
        XCTAssertFalse(app.buttons["live.reply.Independent proposal 2"].exists)
        let known=app.staticTexts.containing(NSPredicate(format:"value CONTAINS %@ OR label CONTAINS %@","12 reported tokens","12 reported tokens")).firstMatch
        XCTAssertTrue(known.exists);XCTAssertFalse((known.value as? String ?? known.label).contains("unknown usage"))
        shot("Late valid reply — terminal failure, retained text and known usage, no second turn")
        quitApp();app.launch()
        XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10))
        resumeSaved(name)
        reveal(first,scrollID:"roundtable.contents");first.click();contains(app.staticTexts["live.response.Independent proposal 1"],"AUTO TEAM UI FIXTURE ANSWER-0")
        XCTAssertFalse(app.buttons["live.reply.Independent proposal 2"].exists);XCTAssertFalse(app.buttons["team.approve"].exists)
        shot("Late reply after normal Quit/reopen — same evidence, no restored approval or retry")
    }

    func chooseSourceSample(cancel: Bool = false) {
        let choose=app.buttons["source.choose"];reveal(choose,scrollID:"source.contents");choose.click()
        let panel=app.windows["open-panel"];XCTAssertTrue(panel.waitForExistence(timeout:5),app.debugDescription)
        if cancel { panel.buttons["CancelButton"].click();return }
        app.typeKey("g",modifierFlags:[.command,.shift])
        let path=panel.textFields["PathTextField"];XCTAssertTrue(path.waitForExistence(timeout:5),app.debugDescription)
        let sample=URL(fileURLWithPath:workspace).deletingLastPathComponent().appendingPathComponent("source context samples/chosen.swift").path
        path.click();path.typeKey("a",modifierFlags:.command);path.typeText(sample);app.typeKey(XCUIKeyboardKey.return.rawValue,modifierFlags:[])
        let closed=XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:panel.sheets["GoToWindow"])
        XCTAssertEqual(XCTWaiter.wait(for:[closed],timeout:5),.completed)
        XCTAssertTrue(panel.buttons["OKButton"].isEnabled,app.debugDescription);panel.buttons["OKButton"].click()
        XCTAssertTrue(app.textFields["source.first.0"].waitForExistence(timeout:10),app.debugDescription)
    }
    func test47SelectedSourceExactReviewPrivacyUnsavedGuardOriginAndQuitReopen() throws {
        let executionBefore=executionSnapshot()
        app.typeKey("2",modifierFlags:.command)
        let title=app.textFields["Session title"];XCTAssertTrue(title.waitForExistence(timeout:5));title.click();title.typeKey("a",modifierFlags:.command);title.typeText("KEEP PRIVATE CURRENT DRAFT")
        openProjectDetails();let add=app.buttons["work.add"];reveal(add,scrollID:"projects.contents");add.click()
        fillWork(title:"SOURCE WORK: grounded UI plan")
        let notes=app.textViews["work.notes"];reveal(notes,scrollID:"work.editorContents");notes.click();notes.typeText("PRIVATE_WORK_COMMENTARY")
        app.buttons["work.save"].click();workElementGone(app.buttons["work.cancel"]);openLatestWork()
        let source=app.buttons["work.sourceContext"];reveal(source,scrollID:"work.editorContents");source.click()
        XCTAssertTrue(app.buttons["source.cancel"].waitForExistence(timeout:5));chooseSourceSample(cancel:true)
        XCTAssertFalse(app.textFields["source.first.0"].exists)
        chooseSourceSample()
        let first=app.textFields["source.first.0"],last=app.textFields["source.last.0"]
        first.click();first.typeKey("a",modifierFlags:.command);first.typeText("2")
        last.click();last.typeKey("a",modifierFlags:.command);last.typeText("3")
        let label=app.textFields["source.label.0"];label.click();label.typeKey("a",modifierFlags:.command);label.typeText("UI code")
        let question=app.textViews["source.question"];reveal(question,scrollID:"source.contents");question.click();question.typeText("Which UI improvement follows from these lines?")
        app.buttons["source.review"].click();XCTAssertTrue(app.buttons["source.create"].waitForExistence(timeout:5))
        let exact=try XCTUnwrap(app.staticTexts["source.reviewQuestion"].value as? String)
        XCTAssertTrue(exact.contains("UI code · lines 2–3 of 4"));XCTAssertTrue(exact.contains("Good ideas start here."));XCTAssertTrue(exact.contains("café"))
        for privateText in ["PRIVATE_",workspace,"chosen.swift"] { XCTAssertFalse(exact.contains(privateText),privateText) }
        XCTAssertFalse(app.buttons["source.create"].isEnabled)
        let discard=app.checkBoxes["source.discard"];reveal(discard,scrollID:"source.contents");discard.click();XCTAssertTrue(app.buttons["source.create"].isEnabled)
        shot("Selected source — exact line bytes, excluded private fields, separate new-session review")
        app.buttons["source.create"].click();workElementGone(app.buttons["source.cancel"])
        let planning=app.textViews["Planning question"];XCTAssertTrue(planning.waitForExistence(timeout:10));XCTAssertEqual(planning.value as? String,exact)
        XCTAssertFalse(app.buttons["team.approve"].exists);XCTAssertFalse(app.buttons["worker.approve"].exists)
        let origin=app.buttons["source.originOpen"];reveal(origin,scrollID:"roundtable.contents");origin.click();XCTAssertTrue(app.buttons["source.originClose"].waitForExistence(timeout:5))
        XCTAssertEqual(app.staticTexts["source.originQuestion"].value as? String,exact);shot("Historical source origin — exact chosen criteria/excerpts, no external reread")
        app.buttons["source.originClose"].click()
        quitApp();app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10))
        resumeSaved("Source review · SOURCE WORK: grounded UI plan")
        XCTAssertTrue(planning.waitForExistence(timeout:5));XCTAssertEqual(planning.value as? String,exact)
        reveal(origin,scrollID:"roundtable.contents");origin.click();XCTAssertTrue(app.buttons["source.originClose"].waitForExistence(timeout:5));XCTAssertEqual(app.staticTexts["source.originQuestion"].value as? String,exact)
        shot("Source review after normal Quit/reopen — immutable origin, no restored model approval")
        app.buttons["source.originClose"].click()
        XCTAssertEqual(executionSnapshot(),executionBefore)
    }

    private func openSourceWorker() {
        if app.scrollViews["projects.contents"].exists {
            app.buttons["project.detailsClose"].click();workElementGone(app.scrollViews["projects.contents"])
        }
        go("Work")
        app.buttons["work.legacy"].click()
        XCTAssertTrue(app.buttons["patch.choose"].waitForExistence(timeout:5))
    }
    private func choosePatchSample(cancel: Bool = false) {
        // "Choose source file…" is the first control in the patch view. In a full run XCTest can read it
        // as not hittable while it is on screen, so reveal() scrolled past it and the click landed on the
        // Work header (test 56). Scroll to the top and click where the button is drawn.
        let choose=app.buttons["patch.choose"],scroll=app.scrollViews["patch.contents"]
        XCTAssertTrue(choose.waitForExistence(timeout:5))
        for _ in 0..<8 where choose.frame.minY < scroll.frame.minY { scroll.scroll(byDeltaX:0,deltaY:240) }
        XCTAssertTrue(scroll.frame.contains(choose.frame),app.debugDescription)
        choose.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).click()
        let panel=app.windows["open-panel"];XCTAssertTrue(panel.waitForExistence(timeout:5))
        if cancel {panel.buttons["CancelButton"].click();return}
        app.typeKey("g",modifierFlags:[.command,.shift])
        let path=panel.textFields["PathTextField"];XCTAssertTrue(path.waitForExistence(timeout:5))
        let sample=URL(fileURLWithPath:workspace).deletingLastPathComponent().appendingPathComponent("source context samples/patch.swift").path
        path.click();path.typeKey("a",modifierFlags:.command);path.typeText(sample);app.typeKey(XCUIKeyboardKey.return.rawValue,modifierFlags:[])
        workElementGone(panel.sheets["GoToWindow"]);XCTAssertTrue(panel.buttons["OKButton"].isEnabled);panel.buttons["OKButton"].click()
        XCTAssertTrue(app.staticTexts["patch.selected"].waitForExistence(timeout:10))
    }
    private func prepareSourceRun() {
        let models=app.buttons["patch.models"];reveal(models,scrollID:"patch.contents");models.click()
        let cli=app.textFields["patch.executable"];XCTAssertTrue(cli.waitForExistence(timeout:5));reveal(cli,scrollID:"patch.contents");cli.click();cli.typeKey("a",modifierFlags:.command);cli.typeText("/usr/bin/false")
        let review=app.buttons["patch.reviewRun"];reveal(review,scrollID:"patch.contents");XCTAssertTrue(review.isEnabled);review.click();XCTAssertTrue(app.buttons["patch.approve"].waitForExistence(timeout:5))
    }
    private func sourceElement(_ prefix: String) -> XCUIElement {
        app.descendants(matching:.any).matching(NSPredicate(format:"identifier BEGINSWITH %@",prefix)).firstMatch
    }
    func test48SourceWorkerExactRequestDiffSeparateSaveAndQuitReopen() throws {
        let executionBefore=executionSnapshot()
        openSourceWorker();contains(app.staticTexts["butler.status"],"review its changes");choosePatchSample(cancel:true);XCTAssertFalse(app.staticTexts["patch.selected"].exists);choosePatchSample();prepareSourceRun()
        let exact=try XCTUnwrap(app.staticTexts["patch.reviewPrompt"].value as? String)
        XCTAssertTrue(exact.contains("FULL SOURCE"));XCTAssertTrue(exact.contains("Good ideas"));XCTAssertTrue(exact.contains("No paths, commands"));XCTAssertFalse(exact.contains(workspace));XCTAssertFalse(exact.contains("patch.swift"))
        shot("Source worker exact full-text request — one call, separate patch permission")
        app.buttons["patch.cancelApproval"].click();XCTAssertFalse(sourceElement("patch.state.").exists)
        let review=app.buttons["patch.reviewRun"];reveal(review,scrollID:"patch.contents");review.click();XCTAssertTrue(app.buttons["patch.approve"].waitForExistence(timeout:5));app.buttons["patch.approve"].click()
        let state=sourceElement("patch.state.");XCTAssertTrue(state.waitForExistence(timeout:15));contains(state,"awaitingReview")
        let stage=sourceElement("patch.reviewStage.");reveal(stage,scrollID:"patch.contents");stage.click();XCTAssertTrue(app.buttons["patch.approve"].waitForExistence(timeout:5))
        let diff=try XCTUnwrap(app.staticTexts["patch.reviewDiff"].value as? String);XCTAssertTrue(diff.contains("-    var body: some View { Text(\"Good ideas\") }"));XCTAssertTrue(diff.contains("+    var body: some View { Text(\"Bright ideas start here.\") }"))
        shot("Source worker real code diff — reviewed, uncompiled and unapplied")
        app.buttons["patch.cancelApproval"].click()
        quitApp();app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10));openSourceWorker()
        XCTAssertTrue(state.waitForExistence(timeout:10));contains(state,"awaitingReview");XCTAssertFalse(app.buttons["patch.approve"].exists);XCTAssertFalse(app.staticTexts["patch.selected"].exists)
        reveal(stage,scrollID:"patch.contents");stage.click();contains(app.staticTexts["patch.error"],"Select the matching original")
        choosePatchSample();reveal(stage,scrollID:"patch.contents");stage.click();XCTAssertTrue(app.buttons["patch.approve"].waitForExistence(timeout:5));XCTAssertEqual(app.staticTexts["patch.reviewDiff"].value as? String,diff);app.buttons["patch.approve"].click();contains(state,"staged")
        let verify=sourceElement("patch.verify.");reveal(verify,scrollID:"patch.contents");verify.click();contains(app.staticTexts["patch.notice"],"match this proposal at this check")
        quitApp();app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10));openSourceWorker();XCTAssertTrue(state.waitForExistence(timeout:10));contains(state,"staged");XCTAssertFalse(app.buttons["patch.approve"].exists)
        reveal(verify,scrollID:"patch.contents");verify.click();contains(app.staticTexts["patch.notice"],"original source is unapplied")
        shot("Source worker normal Quit/reopen — saved bytes verified, no restored approval")
        let source=URL(fileURLWithPath:workspace).deletingLastPathComponent().appendingPathComponent("source context samples/patch.swift")
        XCTAssertEqual(try Data(contentsOf:source),Data("import SwiftUI\r\nstruct Sample: View {\r\n    var body: some View { Text(\"Good ideas\") }\r\n}\r\n".utf8))
        XCTAssertEqual(executionSnapshot(),executionBefore)
    }
    func test49SourceWorkerStopPersistsCancelledAndDoesNotResume() throws {
        let workerBefore=executionSnapshot(["local-data/source-worker"])
        openSourceWorker();choosePatchSample();prepareSourceRun();app.buttons["patch.approve"].click()
        let stop=app.buttons["patch.globalStop"];XCTAssertTrue(stop.waitForExistence(timeout:5));app.typeKey("k",modifierFlags:.command)
        let query=app.textFields["navigation.query"];XCTAssertTrue(query.waitForExistence(timeout:5));query.typeText("Dashboard");app.typeKey(XCUIKeyboardKey.return.rawValue,modifierFlags:[])
        XCTAssertFalse(query.exists)
        XCTAssertTrue(stop.isHittable);stop.click();openSourceWorker()
        let state=sourceElement("patch.state.");XCTAssertTrue(state.waitForExistence(timeout:15));contains(state,"cancelled")
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10));openSourceWorker();XCTAssertTrue(state.waitForExistence(timeout:10));contains(state,"cancelled");XCTAssertFalse(app.buttons["patch.approve"].exists)
        XCTAssertEqual(executionSnapshot(["local-data/source-worker"]),workerBefore)
        shot("Cancelled source worker after Quit/reopen — no candidate, no resumed approval")
    }

    func test50SourceResultFailureBlocksQuitAndRetryOnlySavesEvidence() throws {
        let workerBefore=executionSnapshot(["local-data/source-worker"])
        openSourceWorker();choosePatchSample();prepareSourceRun();app.buttons["patch.approve"].click()
        let retry=app.buttons["patch.retrySave"];XCTAssertTrue(retry.waitForExistence(timeout:15));let state=sourceElement("patch.state.");XCTAssertTrue(state.waitForExistence(timeout:5));contains(state,"awaitingReview")
        app.typeKey("q",modifierFlags:.command)
        let quitError=app.staticTexts.matching(NSPredicate(format:"value CONTAINS 'could not be saved' OR label CONTAINS 'could not be saved'")).firstMatch
        XCTAssertTrue(quitError.waitForExistence(timeout:10));XCTAssertTrue(app.state == .runningForeground);XCTAssertTrue(retry.exists)
        shot("Source result save failure — native Quit refused, exact result retained")
        reveal(retry,scrollID:"patch.contents");retry.click();workElementGone(retry);XCTAssertTrue(state.exists);contains(state,"awaitingReview");XCTAssertFalse(app.buttons["patch.approve"].exists)
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10));openSourceWorker();XCTAssertTrue(state.waitForExistence(timeout:10));contains(state,"awaitingReview")
        XCTAssertFalse(app.buttons["patch.approve"].exists);XCTAssertFalse(app.staticTexts["patch.selected"].exists)
        XCTAssertEqual(executionSnapshot(["local-data/source-worker"]),workerBefore)
        shot("Source result retry after Quit/reopen — evidence saved, no rerun or patch")
    }

    private func stageSourceForBuild() {
        openSourceWorker();choosePatchSample();prepareSourceRun();app.buttons["patch.approve"].click()
        let state=sourceElement("patch.state.");XCTAssertTrue(state.waitForExistence(timeout:15));contains(state,"awaitingReview")
        let stage=sourceElement("patch.reviewStage.");reveal(stage,scrollID:"patch.contents");stage.click();XCTAssertTrue(app.buttons["patch.approve"].waitForExistence(timeout:5));app.buttons["patch.approve"].click();contains(state,"staged")
        let view=sourceElement("sourceBuild.viewType.");reveal(view,scrollID:"patch.contents");view.click();view.typeKey("a",modifierFlags:.command);view.typeText("Sample")
    }
    private func reviewSourceBuild() {
        let review=sourceElement("sourceBuild.review.");reveal(review,scrollID:"patch.contents");review.click();XCTAssertTrue(app.buttons["sourceBuild.approve"].waitForExistence(timeout:5), app.windows.firstMatch.debugDescription)
    }
    func test51SourceBuildSeparateApprovalActualCompileVerifyAndQuitReopen() throws {
        stageSourceForBuild();reviewSourceBuild()
        contains(app.staticTexts["sourceBuild.reviewCode"],"Bright ideas start here.");contains(app.staticTexts["sourceBuild.reviewHarness"],"rootView: Sample()")
        shot("Source build exact approval — source, trusted harness and isolated compiler limits")
        app.buttons["sourceBuild.cancelApproval"].click();XCTAssertFalse(sourceElement("sourceBuild.state.").exists)
        reviewSourceBuild();app.buttons["sourceBuild.approve"].click()
        let state=sourceElement("sourceBuild.state.");XCTAssertTrue(state.waitForExistence(timeout:60));contains(state,"Preview compiled")
        let verify=sourceElement("sourceBuild.verify.");reveal(verify,scrollID:"patch.contents");verify.click();contains(app.staticTexts["patch.notice"],"match the build receipt")
        XCTAssertTrue(app.staticTexts["sourceBuild.runUnavailable"].exists);XCTAssertFalse(app.buttons["sourceBuild.run"].exists)
        shot("Actual native source compiled — retained receipt, runtime unavailable")
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10));openSourceWorker()
        XCTAssertTrue(state.waitForExistence(timeout:10));contains(state,"Preview compiled");XCTAssertFalse(app.buttons["sourceBuild.approve"].exists);XCTAssertFalse(app.buttons["patch.approve"].exists);XCTAssertFalse(app.staticTexts["patch.selected"].exists)
        reveal(verify,scrollID:"patch.contents");verify.click();contains(app.staticTexts["patch.notice"],"has not been launched or applied")
        shot("Compiled source after normal Quit/reopen — file verification, no restored approval")
        let source=URL(fileURLWithPath:workspace).deletingLastPathComponent().appendingPathComponent("source context samples/patch.swift")
        XCTAssertEqual(try Data(contentsOf:source),Data("import SwiftUI\r\nstruct Sample: View {\r\n    var body: some View { Text(\"Good ideas\") }\r\n}\r\n".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath:URL(fileURLWithPath:workspace).appendingPathComponent("local-data/roundtable/team-turns").path))
    }
    func test52SourceBuildSaveFailureBlocksQuitAndRetriesOnlyPersistence() throws {
        stageSourceForBuild();reviewSourceBuild();app.buttons["sourceBuild.approve"].click()
        let retry=app.buttons["sourceBuild.retrySave"];XCTAssertTrue(retry.waitForExistence(timeout:60));let state=sourceElement("sourceBuild.state.");XCTAssertTrue(state.waitForExistence(timeout:5));contains(state,"Preview compiled")
        app.typeKey("q",modifierFlags:.command)
        let quitError=app.staticTexts.matching(NSPredicate(format:"value CONTAINS 'could not be saved' OR label CONTAINS 'could not be saved'")).firstMatch
        XCTAssertTrue(quitError.waitForExistence(timeout:10));XCTAssertTrue(app.state == .runningForeground);XCTAssertTrue(retry.exists)
        shot("Compiled-source save rejection — normal Quit refused, exact build retained")
        reveal(retry,scrollID:"patch.contents");retry.click();workElementGone(retry);contains(state,"Preview compiled")
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10));openSourceWorker()
        XCTAssertTrue(state.waitForExistence(timeout:10));contains(state,"Preview compiled");XCTAssertFalse(app.buttons["sourceBuild.approve"].exists)
        let verify=sourceElement("sourceBuild.verify.");reveal(verify,scrollID:"patch.contents");verify.click();contains(app.staticTexts["patch.notice"],"has not been launched or applied")
        shot("Saved build after explicit persistence retry and Quit/reopen — no recompilation")
    }

}


extension CreativeScreenTests {
    func test00NavigatorKeepsHeaderBelowTitleWhileOpen() throws {
        let bar=app.staticTexts["bk.breadcrumb"]
        let before=bar.frame
        _ = showNavigator("Harri")
        XCTAssertEqual(bar.frame.minY,before.minY)
        shot("Finder open — breadcrumb stays in the title bar")
        app.typeKey(XCUIKeyboardKey.escape.rawValue,modifierFlags:[])
        XCTAssertEqual(bar.frame.minY,before.minY)
        routeIs("Workshop")
    }
    func navigatorDiagnostics() {
        for window in app.windows.allElementsBoundByIndex { print("NAV OWN WINDOW: \(window.debugDescription)") }
        for popover in app.popovers.allElementsBoundByIndex { print("NAV OWN POPOVER: \(popover.debugDescription)") }
    }
    /// Opens a screen from the Workbench: rail items by id, Appearance by its shortcut, the rest through the screen finder.
    func go(_ route: String) {
        switch route {
        case "Dashboard": app.buttons["bk.rail.dashboard"].click()
        case "Work": app.buttons["bk.rail.work"].click()
        case "Storage Guardian": app.buttons["bk.rail.guardian"].click()
        case "Workshop": app.typeKey("3", modifierFlags: .command)
        default:
            _ = showNavigator(route)
            app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        }
    }
    /// The Workspace menu names screens by their shown titles; Workshop is Appearance there, as in the breadcrumb.
    func workspaceMenuItem(_ name: String) -> XCUIElement {
        app.menuBars.menuBarItems["Workspace"].menuItems[name == "Workshop" ? "Appearance" : name]
    }
    func routeIs(_ name: String) {
        // The Workbench breadcrumb names rail screens by the rail's words; Workshop is Appearance there.
        let shown = ["The Roundtable": "Roundtable", "Storage Guardian": "Guardian", "Workshop": "Appearance"][name] ?? name
        let wanted = "Current screen: " + shown
        let predicate = NSPredicate(format: "label == %@ OR value == %@", wanted, wanted)
        let done = XCTNSPredicateExpectation(predicate: predicate, object: app.staticTexts["bk.breadcrumb"])
        XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 10), .completed, "breadcrumb \(app.staticTexts["bk.breadcrumb"].label), wanted \(shown)")
    }
    func showNavigator(_ text: String = "") -> XCUIElement {
        app.typeKey("k",modifierFlags:.command)
        let query=app.textFields["navigation.query"]
        navigatorDiagnostics();XCTAssertTrue(query.waitForExistence(timeout:5),app.windows.firstMatch.debugDescription)
        XCTAssertEqual(query.value as? String, "")
        if !text.isEmpty { query.typeText(text);XCTAssertEqual(query.value as? String,text) }
        return query
    }
    func test53ScreenNavigatorKeyboardMenusDraftSaveQuitReopen() throws {
        app.typeKey("2",modifierFlags:.command)
        let title=app.textFields["Session title"];XCTAssertTrue(title.waitForExistence(timeout:5))
        title.click();title.typeKey("a",modifierFlags:.command);title.typeText("NAVIGATION KEEPS MY DRAFT")
        let notes=app.textViews["Session notes"];notes.click();notes.typeText("Keep these unsaved notes across screens.")
        // Preserve the existing three shortcuts while an editor has focus.
        app.typeKey("1",modifierFlags:.command);routeIs("Dashboard")
        app.typeKey("3",modifierFlags:.command);routeIs("Workshop")
        app.typeKey("2",modifierFlags:.command);routeIs("The Roundtable")
        _ = showNavigator("models")
        for _ in 0..<8 { app.typeKey(XCUIKeyboardKey.tab.rawValue,modifierFlags:[]) }
        for _ in 0..<3 { app.typeKey(XCUIKeyboardKey.tab.rawValue,modifierFlags:.shift) }
        app.typeKey("x",modifierFlags:[])
        app.typeKey(XCUIKeyboardKey.escape.rawValue,modifierFlags:[])
        XCTAssertFalse(app.textFields["navigation.query"].exists)
        XCTAssertEqual(title.value as? String,"NAVIGATION KEEPS MY DRAFT")
        XCTAssertEqual(notes.value as? String,"Keep these unsaved notes across screens.")
        let query=showNavigator("studio")
        // Historical studio aliases now yield Work and Workshop; the arrow chooses Workshop.
        app.typeKey(XCUIKeyboardKey.downArrow.rawValue,modifierFlags:[])
        app.typeKey(XCUIKeyboardKey.return.rawValue,modifierFlags:[])
        XCTAssertFalse(query.exists);routeIs("Workshop")
        // All destinations appear once, including the three formerly missing routes.
        for name in ["Dashboard","The Roundtable","Work","Toolbox","Storage Guardian","Workshop"] {
            app.menuBars.menuBarItems["Workspace"].click()
            let item=workspaceMenuItem(name);XCTAssertTrue(item.exists);XCTAssertTrue(item.isEnabled);item.click();routeIs(name)
        }
        _ = showNavigator("models")
        app.buttons["navigation.route.The Roundtable"].click();routeIs("The Roundtable")
        XCTAssertEqual(title.value as? String,"NAVIGATION KEEPS MY DRAFT")
        XCTAssertEqual(notes.value as? String,"Keep these unsaved notes across screens.")
        XCTAssertTrue(app.staticTexts["Unsaved changes"].exists)
        // Existing save and reopen commands still act on the same session.
        app.typeKey("s",modifierFlags:.command);contains(app.staticTexts["Saved locally"],"Saved locally")
        quitApp();app.launch()
        XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout:10));app.typeKey("o",modifierFlags:.command)
        let saved=app.buttons["Open NAVIGATION KEEPS MY DRAFT"];XCTAssertTrue(saved.waitForExistence(timeout:5));saved.click()
        contains(title,"NAVIGATION KEEPS MY DRAFT")
        XCTAssertEqual(title.value as? String,"NAVIGATION KEEPS MY DRAFT")
        XCTAssertEqual(notes.value as? String,"Keep these unsaved notes across screens.")
        XCTAssertFalse(app.buttons["team.approve"].exists);XCTAssertFalse(app.textFields["navigation.query"].exists)
        shot("Navigator draft after normal Quit and reopen — no restored approval")
    }
    func test54NavigatorCompactWideNoMatchEscapeFocusAndApproval() throws {
        let window=app.windows.firstMatch
        resizeWindow(by: CGVector(dx: -500, dy: -400))
        XCTAssertLessThanOrEqual(window.frame.width,1000)
        XCTAssertTrue(app.buttons["bk.findScreen"].isHittable)
        app.buttons["bk.findScreen"].click()
        let query=app.textFields["navigation.query"];navigatorDiagnostics();XCTAssertTrue(query.waitForExistence(timeout:5));query.typeText("not-a-screen")
        XCTAssertTrue(app.otherElements["navigation.empty"].exists || app.staticTexts["No screens found"].exists)
        app.typeKey(XCUIKeyboardKey.return.rawValue,modifierFlags:[]);XCTAssertTrue(query.exists)
        app.typeKey(XCUIKeyboardKey.escape.rawValue,modifierFlags:[]);XCTAssertFalse(query.exists);routeIs("Workshop")
        _ = showNavigator("Harri");shot("Compact pixel screen finder — Butler leads to Creative Studio")
        app.typeKey(XCUIKeyboardKey.return.rawValue,modifierFlags:[]);XCTAssertFalse(query.exists)
        resizeWindow(by: CGVector(dx: 300, dy: 120))
        XCTAssertGreaterThan(window.frame.width,1100)
        _ = showNavigator();shot("Wide screen finder — all existing screens, local navigation only")
        app.buttons["navigation.close"].click();XCTAssertFalse(query.exists)
        let before=folders().count
        reveal(app.buttons["creative.review"]);app.buttons["creative.review"].click()
        let approve=app.buttons["creative.approve"];XCTAssertTrue(approve.waitForExistence(timeout:5))
        let original=app.staticTexts["creative.reviewText"].value as? String
        app.typeKey("k",modifierFlags:.command);app.typeKey("1",modifierFlags:.command)
        XCTAssertFalse(query.exists);XCTAssertTrue(approve.exists);XCTAssertTrue(approve.isEnabled)
        XCTAssertEqual(app.staticTexts["creative.reviewText"].value as? String,original)
        XCTAssertEqual(folders().count,before)
        shot("Existing exact approval stays intact — navigator cannot replace it")
        app.buttons["creative.cancel"].click();XCTAssertFalse(approve.exists)
        _ = showNavigator("source");app.typeKey(XCUIKeyboardKey.return.rawValue,modifierFlags:[]);routeIs("Work")
        XCTAssertEqual(folders().count,before)
        app.buttons["bk.rail.settings"].click()
        let settingsField=app.textFields["workspace.folder"]
        XCTAssertTrue(settingsField.waitForExistence(timeout:5))
        app.typeKey("k",modifierFlags:.command);XCTAssertFalse(query.exists)
        app.menuBars.menuBarItems["Workspace"].click()
        XCTAssertFalse(app.menuItems["Go to a screen…"].isEnabled)
        XCTAssertFalse(app.menuItems["Dashboard"].isEnabled)
        app.typeKey(XCUIKeyboardKey.escape.rawValue,modifierFlags:[])
        let settingsWindow=app.windows.containing(.textField,identifier:"workspace.folder").firstMatch
        settingsWindow.buttons[XCUIIdentifierCloseWindow].click()
        routeIs("Work")
    }
}

extension CreativeScreenTests {
    func test57ProjectWorkStructureLegacySearchAndSavedRoundtableQuitReopen() throws {
        let sessionTitle="External project navigation review " + String(UUID().uuidString.prefix(8))
        routeIs("Workshop")
        XCTAssertFalse(app.buttons["stage.open"].exists, "Butler stage button is hidden: Harri is the only character")
        let names=["Dashboard","The Roundtable","Work","Toolbox","Storage Guardian","Workshop"]
        app.menuBars.menuBarItems["Workspace"].click()
        for name in names { XCTAssertTrue(workspaceMenuItem(name).exists, name) }
        for name in ["Creative Studio","Agent Studio","Web Studio"] { XCTAssertFalse(app.menuItems[name].exists) }
        app.typeKey(XCUIKeyboardKey.escape.rawValue,modifierFlags:[])
        _ = showNavigator("Creative Studio");app.typeKey(XCUIKeyboardKey.return.rawValue,modifierFlags:[]);routeIs("Workshop")
        _ = showNavigator("Web Studio");app.typeKey(XCUIKeyboardKey.return.rawValue,modifierFlags:[]);routeIs("Work")
        XCTAssertTrue(app.buttons["work.website"].waitForExistence(timeout:5));app.buttons["work.website"].click()
        XCTAssertTrue(app.staticTexts["WORK / WEBSITE SOURCE CHECK"].waitForExistence(timeout:5))
        XCTAssertFalse(app.buttons["patch.approve"].exists)
        app.buttons["Close"].click()
        _ = showNavigator("Toolbox");app.typeKey(XCUIKeyboardKey.return.rawValue,modifierFlags:[]);routeIs("Toolbox")
        XCTAssertTrue(app.staticTexts["toolbox.limit"].waitForExistence(timeout:5))
        _ = showNavigator("Storage Guardian");app.typeKey(XCUIKeyboardKey.return.rawValue,modifierFlags:[]);routeIs("Storage Guardian")
        // Guardian opens on Storage review, which keeps home folders closed in a fixture workspace.
        XCTAssertTrue(app.staticTexts["storage.homeClosed"].waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["guardian.tab.review"].exists);XCTAssertFalse(app.buttons["guardian.tab.lab"].exists);XCTAssertFalse(app.buttons["guardian.diagnostics"].exists)
        app.buttons["butler.help"].click();app.buttons["butler.show.diagnostics"].click();XCTAssertTrue(app.staticTexts["Guardian sample diagnostics"].waitForExistence(timeout:5));app.buttons["Close"].click()
        app.typeKey("3",modifierFlags:.command);routeIs("Workshop")
        _ = showNavigator("Storage Guardian");app.typeKey(XCUIKeyboardKey.return.rawValue,modifierFlags:[]);routeIs("Storage Guardian")
        XCTAssertFalse(app.staticTexts["Guardian sample diagnostics"].exists)
        app.typeKey("2",modifierFlags:.command);routeIs("The Roundtable")
        let title=app.textFields["Session title"], question=app.textViews["Planning question"]
        title.click();title.typeKey("a",modifierFlags:.command);title.typeText(sessionTitle)
        question.click();question.typeKey("a",modifierFlags:.command);question.typeText("Review the navigation for a separate website project. No model run is approved.")
        app.typeKey("s",modifierFlags:.command)
        let saved=app.staticTexts.matching(NSPredicate(format:"value == %@ OR label == %@","Saved locally","Saved locally")).firstMatch;XCTAssertTrue(saved.waitForExistence(timeout:10))
        app.typeKey("3",modifierFlags:.command);routeIs("Workshop")
        app.typeKey("2",modifierFlags:.command);XCTAssertEqual(title.value as? String,sessionTitle)
        quitApp()
        app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10));app.buttons["Open saved…"].click()
        let open=app.buttons["Open " + sessionTitle];XCTAssertTrue(open.waitForExistence(timeout:10));open.click()
        contains(title,sessionTitle);XCTAssertEqual(title.value as? String,sessionTitle)
        XCTAssertFalse(app.buttons["team.approve"].exists);XCTAssertFalse(app.buttons["patch.approve"].exists)
        shot("Project planning survives consolidated navigation and normal Quit/reopen")
    }
}

extension CreativeScreenTests {
    func projectMenu() {
        let selector=app.descendants(matching:.any).matching(identifier:"project.selector").firstMatch
        XCTAssertTrue(selector.waitForExistence(timeout:10));selector.click()
    }
    func openProjectDetails() {
        if app.scrollViews["projects.contents"].exists {return}
        projectMenu();app.menuItems["Project brief & saved work…"].click()
        XCTAssertTrue(app.scrollViews["projects.contents"].waitForExistence(timeout:5))
    }
    func createWorkspaceProject(_ name:String,_ goal:String,folderName:String="source context samples") {
        projectMenu();app.menuItems["New project…"].click()
        let field=app.textFields["project.name"];XCTAssertTrue(field.waitForExistence(timeout:5));field.click();field.typeText(name)
        if field.value as? String != name {field.typeKey("a",modifierFlags:.command);field.typeText(name)}
        XCTAssertEqual(field.value as? String,name)
        let brief=app.textViews["project.goal"];brief.click();brief.typeText(goal)
        app.buttons["project.choose"].click()
        let panel=app.descendants(matching:.any).matching(identifier:"open-panel").firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout:5),app.debugDescription)
        app.typeKey("g",modifierFlags:[.command,.shift]);let path=panel.textFields["PathTextField"];XCTAssertTrue(path.waitForExistence(timeout:5))
        path.click();path.typeKey("a",modifierFlags:.command);path.typeText(URL(fileURLWithPath:workspace).deletingLastPathComponent().appendingPathComponent(folderName).path)
        app.typeKey(XCUIKeyboardKey.return.rawValue,modifierFlags:[]);workElementGone(panel.sheets["GoToWindow"])
        panel.buttons["OKButton"].click();workElementGone(panel)
        app.buttons["project.create"].click();workElementGone(field)
        let selector=app.descendants(matching:.any).matching(identifier:"project.selector").firstMatch
        contains(selector,name)
    }
    func selectWorkspaceProject(_ name:String) {
        projectMenu();app.menuItems[name].click()
        let selector=app.descendants(matching:.any).matching(identifier:"project.selector").firstMatch
        contains(selector,name)
    }
    func test58TopProjectSelectorScopedSourceAndRoundtableQuitReopen() throws {
        XCTAssertFalse(app.buttons["bk.rail.projects"].exists)
        createWorkspaceProject("Project A website","Improve a sample website using reviewed changes.")
        app.typeKey("2",modifierFlags:.command)
        let title=app.textFields["Session title"],question=app.textViews["Planning question"]
        contains(question,"Project A website")
        title.click();title.typeKey("a",modifierFlags:.command);title.typeText("Same saved title")
        app.typeKey("s",modifierFlags:.command);contains(app.staticTexts["Saved locally"],"Saved locally")
        openSourceWorker();choosePatchSample();prepareSourceRun();app.buttons["patch.approve"].click()
        let foundA=sourceElement("patch.state.");XCTAssertTrue(foundA.waitForExistence(timeout:15));let stateA=app.staticTexts[foundA.identifier];contains(stateA,"awaitingReview")
        openProjectDetails();let task=app.textViews["projects.task"];reveal(task,scrollID:"projects.contents");task.click();task.typeText("Keep this project A planning draft")
        app.buttons["Close"].click()
        createWorkspaceProject("Project B game","Improve a sample game using reviewed changes.")
        openSourceWorker();XCTAssertFalse(sourceElement("patch.state.").exists);XCTAssertFalse(app.staticTexts["patch.selected"].exists)
        choosePatchSample();prepareSourceRun();app.buttons["patch.approve"].click()
        let foundB=sourceElement("patch.state.");XCTAssertTrue(foundB.waitForExistence(timeout:15));let stateB=app.staticTexts[foundB.identifier];contains(stateB,"awaitingReview")
        app.typeKey("2",modifierFlags:.command);contains(question,"Project B game")
        title.click();title.typeKey("a",modifierFlags:.command);title.typeText("Same saved title")
        projectMenu();app.menuItems["Project A website"].click()
        let selected=app.descendants(matching:.any).matching(identifier:"project.selector").firstMatch;contains(selected,"Project B game")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS 'Save your Roundtable edits' OR value CONTAINS 'Save your Roundtable edits'")).firstMatch.waitForExistence(timeout:5))
        app.typeKey("s",modifierFlags:.command);contains(app.staticTexts["Saved locally"],"Saved locally")
        selectWorkspaceProject("Project A website")
        openProjectDetails();XCTAssertEqual(task.value as? String,"Keep this project A planning draft");app.buttons["Close"].click()

        openSourceWorker();XCTAssertTrue(stateA.waitForExistence(timeout:10));XCTAssertFalse(stateB.exists)
        XCTAssertFalse(app.staticTexts["patch.selected"].exists);XCTAssertFalse(app.buttons["patch.approve"].exists)
        app.typeKey("2",modifierFlags:.command);contains(question,"Project A website")
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch()
        XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10))
        let selector=app.descendants(matching:.any).matching(identifier:"project.selector").firstMatch;contains(selector,"Project A website")
        app.buttons["Open saved…"].click();let open=app.buttons["Open Same saved title"];XCTAssertTrue(open.waitForExistence(timeout:10));open.click();contains(question,"Project A website")
        selectWorkspaceProject("Project B game");app.typeKey("2",modifierFlags:.command)
        app.buttons["Open saved…"].click();XCTAssertTrue(open.waitForExistence(timeout:10));open.click();contains(question,"Project B game")
        openSourceWorker();XCTAssertTrue(stateB.waitForExistence(timeout:10));XCTAssertFalse(stateA.exists);XCTAssertFalse(app.buttons["patch.approve"].exists)
        shot("Top selector — separate project histories after normal Quit and reopen")
        projectMenu();app.menuItems["Earlier workspace · retained history"].click()
        contains(selector,"Earlier workspace");openSourceWorker();XCTAssertFalse(stateA.exists);XCTAssertFalse(stateB.exists)
    }
}

extension CreativeScreenTests {
    func multiElement(_ prefix:String)->XCUIElement {app.descendants(matching:.any).matching(NSPredicate(format:"identifier BEGINSWITH %@",prefix)).firstMatch}
    func setupMultiWork(name:String="Multi-file project",newPath:String="Components/Combined.swift") {
        createWorkspaceProject(name,"A coordinated external source change",folderName:"multi-file sample project")
        go("Toolbox")
        let starter=app.buttons["tools.starter"];XCTAssertTrue(starter.waitForExistence(timeout:10));reveal(starter,scrollID:"tools.contents");starter.click()
        XCTAssertTrue(app.staticTexts["tools.dirty"].waitForExistence(timeout:5))
        go("Work");XCTAssertTrue(app.textFields["multi.title"].waitForExistence(timeout:10))
        go("Toolbox");XCTAssertTrue(app.staticTexts["tools.dirty"].waitForExistence(timeout:5))
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.state == .runningForeground || app.state == .runningBackground)
        XCTAssertTrue(app.staticTexts["tools.dirty"].exists)
        let save=app.buttons["tools.save"];reveal(save,scrollID:"tools.contents");save.click();contains(app.staticTexts["tools.saved"],"Saved revision 1")
        go("Work");XCTAssertTrue(app.textFields["multi.title"].waitForExistence(timeout:10))
        let title=app.textFields["multi.title"];title.click();title.typeKey("a",modifierFlags:.command);title.typeText("MULTI WORK FIXTURE: coordinated helpers")
        let outcome=app.textViews["multi.outcome"];reveal(outcome,scrollID:"multi.contents");outcome.click();outcome.typeKey("a",modifierFlags:.command);outcome.typeText("Coordinate both helper values")
        let acceptance=app.textViews["multi.acceptance"];reveal(acceptance,scrollID:"multi.contents");acceptance.click();acceptance.typeText("Compile the selected snapshot; runtime remains unchecked")
        let saveTask=app.buttons["multi.saveTask"];reveal(saveTask,scrollID:"multi.contents");saveTask.click();XCTAssertTrue(app.staticTexts["multi.taskSaved"].waitForExistence(timeout:10))
        let choose=app.buttons["multi.choose"];reveal(choose,scrollID:"multi.contents");choose.click()
        let panel=app.windows["open-panel"];XCTAssertTrue(panel.waitForExistence(timeout:5))
        app.typeKey("g",modifierFlags:[.command,.shift]);let path=panel.textFields["PathTextField"];XCTAssertTrue(path.waitForExistence(timeout:5))
        path.click();path.typeKey("a",modifierFlags:.command);path.typeText(URL(fileURLWithPath:workspace).deletingLastPathComponent().appendingPathComponent("multi-file sample project/First.swift").path)
        app.typeKey(XCUIKeyboardKey.return.rawValue,modifierFlags:[]);workElementGone(panel.sheets["GoToWindow"])
        // Go-to-file selects its row even when the OS remote column view omits
        // row children from AX. Select its two generated siblings by keyboard.
        XCTAssertTrue(panel.buttons["OKButton"].isEnabled,panel.debugDescription)
        app.typeKey("a",modifierFlags:.command);panel.buttons["OKButton"].click()
        XCTAssertTrue(app.staticTexts["multi.file.f2"].waitForExistence(timeout:10))
        let new=app.textFields["multi.newPath"];reveal(new,scrollID:"multi.contents");new.click();new.typeText(newPath);app.buttons["multi.addNew"].click();XCTAssertTrue(app.staticTexts["multi.file.f3"].waitForExistence(timeout:5))
        let skill=app.checkBoxes["multi.skill.multi-file-implementation"];reveal(skill,scrollID:"multi.contents");skill.click()
        let models=app.buttons["multi.models"];reveal(models,scrollID:"multi.contents");models.click()
        let cli=app.textFields["multi.executable"];XCTAssertTrue(cli.waitForExistence(timeout:5));reveal(cli,scrollID:"multi.contents");cli.click();cli.typeKey("a",modifierFlags:.command);cli.typeText("/usr/bin/false")
        let review=app.buttons["multi.reviewRun"];reveal(review,scrollID:"multi.contents");XCTAssertTrue(review.isEnabled);review.click();XCTAssertTrue(app.buttons["multi.approve"].waitForExistence(timeout:10))
    }
    func test59MultiFileTaskSkillsRealBuildAndQuitReopen() throws {
        setupMultiWork()
        let prompt=app.staticTexts["multi.reviewPrompt"];contains(prompt,"REVIEWED SKILL");contains(prompt,"First.swift");contains(prompt,"Second.swift");contains(prompt,"Components/Combined.swift")
        shot("Multi-file exact task/source/skill review — fixed reply, no real provider")
        app.buttons["multi.approve"].click();let state=multiElement("multi.state.");XCTAssertTrue(state.waitForExistence(timeout:15));contains(state,"proposed")
        let stage=multiElement("multi.stage.");reveal(stage,scrollID:"multi.contents");stage.click();XCTAssertTrue(app.buttons["multi.approve"].waitForExistence(timeout:10));contains(app.staticTexts["multi.reviewDiff"],"Combined.swift")
        app.buttons["multi.cancelApproval"].click();contains(state,"proposed")
        reveal(stage,scrollID:"multi.contents");stage.click();XCTAssertTrue(app.buttons["multi.approve"].waitForExistence(timeout:10));app.buttons["multi.approve"].click();contains(state,"staged")
        let check=multiElement("multi.check.");reveal(check,scrollID:"multi.contents");check.click();XCTAssertTrue(app.buttons["multi.approve"].waitForExistence(timeout:10));contains(app.staticTexts["multi.reviewLimits"],"384MiB")
        shot("Exact separately approved local multi-file library build")
        app.buttons["multi.approve"].click()
        let built=multiElement("multi.checkState.");XCTAssertTrue(built.waitForExistence(timeout:150));contains(built,"built")
        let concrete=app.staticTexts[built.identifier],stateID=state.identifier
        let inspect=multiElement("multi.inspect.");reveal(inspect,scrollID:"multi.contents");inspect.click();contains(app.staticTexts["multi.notice"],"bytes match")
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10))
        let selector=app.descendants(matching:.any).matching(identifier:"project.selector").firstMatch;contains(selector,"Multi-file project")
        go("Work");XCTAssertTrue(concrete.waitForExistence(timeout:10));contains(concrete,"built");contains(app.staticTexts[stateID],"staged")
        XCTAssertFalse(app.staticTexts["multi.file.f1"].exists);XCTAssertFalse(app.buttons["multi.approve"].exists)
        let open=app.menuButtons["multi.openTask"];reveal(open,scrollID:"multi.contents");open.click();app.menuItems["MULTI WORK FIXTURE: coordinated helpers"].click()
        contains(app.textViews["multi.acceptance"],"runtime remains unchecked")
        go("Toolbox");contains(app.staticTexts["tools.saved"],"Saved revision 1")
        XCTAssertTrue(app.buttons["tools.skill.multi-file-implementation"].exists || app.descendants(matching:.any).matching(identifier:"tools.skill.multi-file-implementation").firstMatch.exists)
        shot("Task, skills and exact build evidence after normal Quit/reopen — no restored approval")
    }
}

extension CreativeScreenTests {
    func chooseExactApplyFolder() {
        let panel=app.windows["open-panel"];XCTAssertTrue(panel.waitForExistence(timeout:5))
        app.typeKey("g",modifierFlags:[.command,.shift]);let path=panel.textFields["PathTextField"];XCTAssertTrue(path.waitForExistence(timeout:5))
        path.click();path.typeKey("a",modifierFlags:.command);path.typeText(URL(fileURLWithPath:workspace).deletingLastPathComponent().appendingPathComponent("multi-file sample project").path)
        app.typeKey(XCUIKeyboardKey.return.rawValue,modifierFlags:[]);workElementGone(panel.sheets["GoToWindow"])
        XCTAssertTrue(panel.buttons["OKButton"].isEnabled);panel.buttons["OKButton"].click();workElementGone(panel)
    }
    func test60ApprovedApplyBackupsCancelQuitReopenAndSeparateRollback() throws {
        setupMultiWork(name:"Apply project",newPath:"Combined.swift")
        app.buttons["multi.approve"].click();let state=multiElement("multi.state.");XCTAssertTrue(state.waitForExistence(timeout:15));contains(state,"proposed")
        let stage=multiElement("multi.stage.");reveal(stage,scrollID:"multi.contents");stage.click();XCTAssertTrue(app.buttons["multi.approve"].waitForExistence(timeout:10));app.buttons["multi.approve"].click();contains(state,"staged")
        let apply=multiElement("multi.apply.");reveal(apply,scrollID:"multi.contents");apply.click();chooseExactApplyFolder();XCTAssertTrue(app.buttons["multi.approve"].waitForExistence(timeout:10))
        contains(app.staticTexts["multi.mutationDestination"],"Apply project");contains(app.staticTexts["multi.mutationLimits"],"brief missing-path interval")
        contains(app.staticTexts["multi.mutationTarget.f3"],"Create reviewed new file")
        shot("Native project apply review — exact paths, verified backup requirement and cancellation")
        app.buttons["multi.cancelApproval"].click();XCTAssertFalse(multiElement("multi.mutationState.").exists)
        reveal(apply,scrollID:"multi.contents");apply.click();chooseExactApplyFolder();XCTAssertTrue(app.buttons["multi.approve"].waitForExistence(timeout:10));app.buttons["multi.approve"].click()
        let applied=multiElement("multi.mutationState.");XCTAssertTrue(applied.waitForExistence(timeout:15));contains(applied,"applied")
        let appliedID=applied.identifier
        shot("Approved project changes applied — local backups and rollback history")
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10))
        let selector=app.descendants(matching:.any).matching(identifier:"project.selector").firstMatch;contains(selector,"Apply project")
        go("Work");XCTAssertTrue(app.staticTexts[appliedID].waitForExistence(timeout:10));contains(app.staticTexts[appliedID],"applied")
        XCTAssertFalse(app.buttons["multi.approve"].exists);XCTAssertFalse(app.staticTexts["multi.file.f1"].exists)
        let verify=multiElement("multi.verifyMutation.");reveal(verify,scrollID:"multi.contents");verify.click();chooseExactApplyFolder();contains(app.staticTexts["multi.notice"],"Current file bytes")
        let rollback=multiElement("multi.rollback.");reveal(rollback,scrollID:"multi.contents");rollback.click();chooseExactApplyFolder();XCTAssertTrue(app.buttons["multi.approve"].waitForExistence(timeout:10))
        contains(app.staticTexts["multi.mutationTarget.f3"],"Move created file into rollback storage")
        shot("Separate native rollback approval after normal Quit/reopen")
        app.buttons["multi.cancelApproval"].click();contains(app.staticTexts[appliedID],"applied")
        reveal(rollback,scrollID:"multi.contents");rollback.click();chooseExactApplyFolder();XCTAssertTrue(app.buttons["multi.approve"].waitForExistence(timeout:10));app.buttons["multi.approve"].click()
        let restored=app.staticTexts.matching(NSPredicate(format:"identifier BEGINSWITH 'multi.mutationState.' AND value CONTAINS 'rolledBack'")).firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout:15));let restoredID=restored.identifier
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10))
        go("Work");XCTAssertTrue(app.staticTexts[restoredID].waitForExistence(timeout:10));contains(app.staticTexts[restoredID],"rolledBack")
        XCTAssertFalse(app.buttons["multi.approve"].exists)
        shot("Rollback persisted after second normal Quit/reopen — all versions retained")
    }
}

extension CreativeScreenTests {
    func test61ConfirmedDecisionCreatesReviewedWorkTaskCancelPrivacyAndQuitReopen() throws {
        createWorkspaceProject("Gallery project","Coordinate an external project's helpers",folderName:"multi-file sample project")
        app.menuBars.menuBarItems["Workspace"].click();app.menuItems["Toolbox"].click()
        let starter=app.buttons["tools.starter"];reveal(starter,scrollID:"tools.contents");starter.click()
        let saveTools=app.buttons["tools.save"];reveal(saveTools,scrollID:"tools.contents");saveTools.click();contains(app.staticTexts["tools.saved"],"Saved")
        app.typeKey("2",modifierFlags:.command)
        let title=app.textFields["Session title"];XCTAssertTrue(title.waitForExistence(timeout:10));title.click();title.typeKey("a",modifierFlags:.command);title.typeText("Gallery helper plan")
        let question=app.textViews["Planning question"];question.click();question.typeKey("a",modifierFlags:.command);question.typeText("How should this external gallery project coordinate its helpers?")
        let notes=app.textViews["Session notes"];notes.click();notes.typeText("PRIVATE_DECISION_WORK_NOTE")
        reveal(app.buttons["decision.capture"],scrollID:"roundtable.contents");app.buttons["decision.capture"].click()
        XCTAssertTrue(app.buttons["decision.confirm"].waitForExistence(timeout:10))
        app.textViews["decision.choice"].click();app.textViews["decision.choice"].typeText("Coordinate both helper values and their combined result")
        app.textViews["decision.rationale"].click();app.textViews["decision.rationale"].typeText("ORIGIN_ONLY_REASON: keep a single coherent change")
        app.textViews["decision.dissent"].click();app.textViews["decision.dissent"].typeText("ORIGIN_ONLY_DISSENT: browser behavior remains untested")
        reveal(app.textViews["decision.nextSteps"],scrollID:"decision.contents");app.textViews["decision.nextSteps"].click();app.textViews["decision.nextSteps"].typeText("Review selected source before approving an agent")
        app.buttons["decision.confirm"].click();workElementGone(app.buttons["decision.cancel"])
        reveal(app.buttons["decision.show"],scrollID:"roundtable.contents");app.buttons["decision.show"].click()
        let create=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'decisionWork.create.'")).firstMatch
        reveal(create,scrollID:"roundtable.contents");XCTAssertTrue(create.isEnabled);create.click()
        let save=app.buttons["decisionWork.save"];XCTAssertTrue(save.waitForExistence(timeout:10));XCTAssertFalse(save.isEnabled)
        let origin=app.staticTexts["decisionWork.origin"];contains(origin,"ORIGIN_ONLY_DISSENT");contains(origin,"How should this external gallery project coordinate its helpers?")
        XCTAssertFalse((origin.value as? String ?? origin.label).contains("PRIVATE_"))
        app.textFields["decisionWork.title"].click();app.textFields["decisionWork.title"].typeText("Discarded draft")
        shot("Decision to Work review — complete local origin, editable criteria and no execution permission")
        app.buttons["decisionWork.cancel"].click();workElementGone(save)
        XCTAssertTrue(create.isEnabled);reveal(create,scrollID:"roundtable.contents");create.click();XCTAssertTrue(save.waitForExistence(timeout:10))
        XCTAssertEqual(app.textFields["decisionWork.title"].value as? String,"")
        app.textFields["decisionWork.title"].click();app.textFields["decisionWork.title"].typeText("MULTI WORK FIXTURE: coordinated helpers")
        app.textViews["decisionWork.outcome"].click();app.textViews["decisionWork.outcome"].typeText("Coordinate both helper values")
        app.textViews["decisionWork.acceptance"].click();app.textViews["decisionWork.acceptance"].typeText("Compile the selected snapshot; runtime remains unchecked")
        XCTAssertTrue(save.isEnabled);save.click();workElementGone(save)
        XCTAssertTrue(app.textFields["multi.title"].waitForExistence(timeout:10));XCTAssertEqual(app.textFields["multi.title"].value as? String,"MULTI WORK FIXTURE: coordinated helpers")
        XCTAssertFalse(app.buttons["multi.approve"].exists);XCTAssertFalse(app.staticTexts["multi.file.f1"].exists)
        let disclosure=app.descendants(matching:.any).matching(identifier:"multi.originDisclosure").firstMatch
        reveal(disclosure,scrollID:"multi.contents");disclosure.click();contains(app.staticTexts["multi.decisionOrigin"],"ORIGIN_ONLY_DISSENT")
        XCTAssertFalse((app.staticTexts["multi.decisionOrigin"].value as? String ?? "").contains("PRIVATE_"))
        shot("Confirmed decision opened as exact saved Work task — local origin and no selected files")
        let choose=app.buttons["multi.choose"];reveal(choose,scrollID:"multi.contents");choose.click()
        app.typeKey("g",modifierFlags:[.command,.shift]);let path=app.textFields["PathTextField"];XCTAssertTrue(path.waitForExistence(timeout:5))
        path.click();path.typeKey("a",modifierFlags:.command);path.typeText(URL(fileURLWithPath:workspace).deletingLastPathComponent().appendingPathComponent("multi-file sample project/First.swift").path)
        app.typeKey(XCUIKeyboardKey.return.rawValue,modifierFlags:[]);let open=app.dialogs.buttons["Open"].firstMatch
        if open.waitForExistence(timeout:3) {open.click()} else {app.typeKey(XCUIKeyboardKey.return.rawValue,modifierFlags:[])}
        workElementGone(app.descendants(matching:.any).matching(identifier:"open-panel").firstMatch)
        let models=app.buttons["multi.models"];reveal(models,scrollID:"multi.contents");models.click()
        let executable=app.textFields["multi.executable"];XCTAssertTrue(executable.waitForExistence(timeout:10));reveal(executable,scrollID:"multi.contents");executable.click();executable.typeKey("a",modifierFlags:.command);executable.typeText("/usr/bin/false")
        reveal(app.buttons["multi.reviewRun"],scrollID:"multi.contents");app.buttons["multi.reviewRun"].click();XCTAssertTrue(app.buttons["multi.approve"].waitForExistence(timeout:10))
        let prompt=app.staticTexts["multi.reviewPrompt"];contains(prompt,"Coordinate both helper values")
        let sent=prompt.value as? String ?? prompt.label;XCTAssertFalse(sent.contains("ORIGIN_ONLY_"));XCTAssertFalse(sent.contains("PRIVATE_"))
        shot("Fresh model review after decision task creation — task criteria only, origin-only text excluded")
        app.buttons["multi.cancelApproval"].click();XCTAssertFalse(app.buttons["multi.approve"].exists)
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10))
        go("Work");let savedTasks=app.menuButtons["multi.openTask"];XCTAssertTrue(savedTasks.waitForExistence(timeout:10));reveal(savedTasks,scrollID:"multi.contents");savedTasks.click();app.menuItems["MULTI WORK FIXTURE: coordinated helpers"].click()
        XCTAssertEqual(app.textFields["multi.title"].value as? String,"MULTI WORK FIXTURE: coordinated helpers")
        reveal(disclosure,scrollID:"multi.contents");disclosure.click();contains(app.staticTexts["multi.decisionOrigin"],"ORIGIN_ONLY_DISSENT")
        XCTAssertFalse(app.buttons["multi.approve"].exists);XCTAssertFalse(app.staticTexts["multi.file.f1"].exists);XCTAssertFalse(app.buttons["decisionWork.save"].exists)
        shot("Decision task after normal Quit and reopen — full origin, no restored file or model approval")
    }
}

extension CreativeScreenTests {
    func fillResultReview(_ id:String,_ text:String) {
        let field=app.textViews[id];XCTAssertTrue(field.waitForExistence(timeout:10));reveal(field,scrollID:"result.contents");field.click();field.typeKey("a",modifierFlags:.command);field.typeText(text)
    }
    func test62ProjectResultReviewCancelVerdictsHistoricalCriteriaAndQuitReopen() throws {
        setupMultiWork(name:"Result review project")
        app.buttons["multi.approve"].click();let state=multiElement("multi.state.");XCTAssertTrue(state.waitForExistence(timeout:15));contains(state,"proposed")
        let stage=multiElement("multi.stage.");reveal(stage,scrollID:"multi.contents");stage.click();XCTAssertTrue(app.buttons["multi.approve"].waitForExistence(timeout:10));app.buttons["multi.approve"].click();contains(state,"staged")
        let check=multiElement("multi.check.");reveal(check,scrollID:"multi.contents");check.click();XCTAssertTrue(app.buttons["multi.approve"].waitForExistence(timeout:10));app.buttons["multi.approve"].click()
        let built=multiElement("multi.checkState.");XCTAssertTrue(built.waitForExistence(timeout:150));contains(built,"built")
        let review=multiElement("result.review.");reveal(review,scrollID:"multi.contents");review.click();XCTAssertTrue(app.buttons["result.save"].waitForExistence(timeout:10));XCTAssertFalse(app.buttons["result.save"].isEnabled)
        contains(app.staticTexts["result.criteria"],"runtime remains unchecked");contains(app.staticTexts["result.boundary"],"Compilation alone is not acceptance")
        app.buttons["result.cancel"].click();XCTAssertFalse(multiElement("result.saved.").exists)
        reveal(review,scrollID:"multi.contents");review.click();XCTAssertTrue(app.buttons["result.save"].waitForExistence(timeout:10))
        fillResultReview("result.performed","Reviewed both helper changes and the saved compile result; runtime not run")
        fillResultReview("result.reason","Source change is coherent but behavior still needs checking")
        fillResultReview("result.unresolved","Gallery runtime remains unchecked")
        XCTAssertFalse(app.buttons["result.save"].isEnabled)
        fillResultReview("result.nextStep","Open the gallery project and verify both helper outputs")
        XCTAssertTrue(app.buttons["result.save"].isEnabled);shot("Owner reviews exact task criteria and saved evidence — no runtime claim")
        app.buttons["result.save"].click();let first=multiElement("result.saved.");XCTAssertTrue(first.waitForExistence(timeout:10));contains(first,"Needs changes");let firstID=first.identifier
        reveal(review,scrollID:"multi.contents");review.click();XCTAssertTrue(app.buttons["result.save"].waitForExistence(timeout:10))
        let accepted=app.radioButtons["Accepted by owner"];reveal(accepted,scrollID:"result.contents");XCTAssertTrue(accepted.exists,app.debugDescription);accepted.click()
        fillResultReview("result.performed","Owner reviewed exact source and compile evidence only; runtime still not run")
        fillResultReview("result.reason","Owner accepts this candidate as a source checkpoint")
        fillResultReview("result.unresolved","Visual and runtime acceptance are still separate")
        XCTAssertTrue(app.buttons["result.save"].isEnabled);app.buttons["result.save"].click()
        let acceptedSaved=app.staticTexts.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND (label CONTAINS %@ OR value CONTAINS %@)","result.saved.","Accepted by owner","Accepted by owner")).firstMatch
        XCTAssertTrue(acceptedSaved.waitForExistence(timeout:10));let acceptedID=acceptedSaved.identifier
        shot("Two immutable owner reviews — accepted candidate retains unverified runtime")
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10));app.launch();XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10))
        go("Work");XCTAssertTrue(app.staticTexts[acceptedID].waitForExistence(timeout:10));XCTAssertTrue(app.staticTexts[firstID].exists)
        XCTAssertFalse(app.buttons["result.save"].exists);XCTAssertFalse(app.buttons["multi.approve"].exists);XCTAssertFalse(app.staticTexts["multi.file.f1"].exists)
        let open=app.menuButtons["multi.openTask"];reveal(open,scrollID:"multi.contents");open.click();app.menuItems["MULTI WORK FIXTURE: coordinated helpers"].click()
        let acceptance=app.textViews["multi.acceptance"];reveal(acceptance,scrollID:"multi.contents");acceptance.click();acceptance.typeKey("a",modifierFlags:.command);acceptance.typeText("New owner checks for the external gallery")
        let save=app.buttons["multi.saveTask"];reveal(save,scrollID:"multi.contents");save.click();contains(app.staticTexts["multi.taskSaved"],"criteria 2")
        let freshness=app.staticTexts[acceptedID.replacingOccurrences(of:"result.saved.",with:"result.freshness.")];reveal(freshness,scrollID:"multi.contents");contains(freshness,"Historical review")
        let details=app.buttons[acceptedID.replacingOccurrences(of:"result.saved.",with:"result.expand.")];reveal(details,scrollID:"multi.contents");details.click()
        let body=app.descendants(matching:.any).matching(identifier:acceptedID.replacingOccurrences(of:"result.saved.",with:"result.details.")).firstMatch
        XCTAssertTrue(body.waitForExistence(timeout:5));shot("Saved result reviews after normal Quit/reopen and revised acceptance criteria")
    }
    /// Replaces the retired Butler-rig Quit and reopen checks: the Harri dock still shows its portrait and guidance at rest
    /// (no reaction: the Workbench dock shows one only while something is happening) after a normal Quit and reopen,
    /// and Creative opens again with nothing approved.
    func test70HarriDockIsAtRestAfterQuitAndReopen() throws {
        for id in ["butler.portrait", "butler.status"] {
            XCTAssertTrue(app.descendants(matching: .any)[id].waitForExistence(timeout: 5), id + "\n" + app.debugDescription)
        }
        atRest()
        quitApp()
        app.launch(); XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout: 10))
        for id in ["butler.portrait", "butler.status"] {
            XCTAssertTrue(app.descendants(matching: .any)[id].waitForExistence(timeout: 5), id + "\n" + app.debugDescription)
        }
        atRest()
        XCTAssertFalse(app.buttons["worker.approve"].exists); XCTAssertFalse(app.buttons["creative.approve"].exists)
        shot("Harri dock at rest after Quit and reopen")
    }
}
