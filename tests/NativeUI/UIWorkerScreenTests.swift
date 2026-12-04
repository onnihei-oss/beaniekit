import XCTest

@MainActor final class UIWorkerScreenTests: XCTestCase {
    // Skip macOS window restore, so a crash in an earlier run cannot show a "Reopen windows?" alert over the app.
    let app: XCUIApplication = { let a = XCUIApplication(bundleIdentifier: "local.beaniekit.ui-worker-acceptance"); a.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-bk.roundtable.mode", "classic"]; return a }()
    let workspace = "__BEANIEKIT_UI_FIXTURE_ROOT__"
    override func setUpWithError() throws {
        continueAfterFailure = false; app.launchEnvironment["BEANIEKIT_ROOT"] = workspace; app.launch()
        XCTAssertTrue(app.buttons["butler.creative"].waitForExistence(timeout: 10)); app.buttons["butler.creative"].click()
        reveal(app.buttons["worker.models"])
    }
    override func tearDownWithError() throws { app.terminate() }
    func reveal(_ element: XCUIElement) {
        let scroll = app.scrollViews["creative.contents"]
        for _ in 0..<35 {
            if element.exists && element.isHittable && scroll.frame.contains(element.frame) { return }
            scroll.scroll(byDeltaX: 0, deltaY: element.exists && element.frame.minY < scroll.frame.minY ? 260 : -260)
        }
        XCTAssertTrue(element.isHittable, app.debugDescription)
    }
    func state(_ expected: String, timeout: TimeInterval = 20) -> XCUIElement {
        let value = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND (value == %@ OR label == %@)", "worker.state.", expected, expected)).firstMatch
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if value.exists { return value }
            app.scrollViews["creative.contents"].scroll(byDeltaX: 0, deltaY: -240)
            if value.waitForExistence(timeout: 2) { return value }
        }
        XCTFail("Worker did not reach \(expected).\n" + app.debugDescription); return value
    }
    func shot(_ name: String) {
        let item = XCTAttachment(screenshot: app.windows.firstMatch.screenshot()); item.name = name; item.lifetime = .keepAlways; add(item)
        print("UI WORKER NATIVE EVIDENCE [\(name)]\n\(app.debugDescription)")
    }
    func test01ExactWorkerApprovalPatchBuildNativePreviewAndQuitReopen() throws {
        let base = URL(fileURLWithPath: workspace).appendingPathComponent("macOS/BeanieKit/UIWorkerDesign.swift")
        let original = try Data(contentsOf: base)
        app.buttons["worker.models"].click(); reveal(app.buttons["worker.reviewRun"]); app.buttons["worker.reviewRun"].click()
        XCTAssertTrue(app.buttons["worker.approve"].waitForExistence(timeout: 10))
        shot("Exact one-call implementation approval — bounded appearance contract")
        app.buttons["worker.cancelApproval"].click()
        XCTAssertFalse(FileManager.default.fileExists(atPath: URL(fileURLWithPath: workspace).appendingPathComponent("local-data/ui-worker").path))
        reveal(app.buttons["worker.reviewRun"]); app.buttons["worker.reviewRun"].click()
        XCTAssertTrue(app.buttons["worker.approve"].waitForExistence(timeout: 10)); app.buttons["worker.approve"].click()
        let pending = state("awaitingBuild", timeout: 80), id = String(pending.identifier.dropFirst("worker.state.".count))
        let folder = URL(fileURLWithPath: workspace).appendingPathComponent("local-data/ui-worker/" + id)
        let patch = try String(contentsOf: folder.appendingPathComponent("change.patch"))
        XCTAssertTrue(patch.contains("--- a/macOS/BeanieKit/UIWorkerDesign.swift")); XCTAssertEqual(try Data(contentsOf: base), original)
        let build = app.buttons["worker.reviewBuild." + id]; reveal(build); build.click()
        XCTAssertTrue(app.buttons["worker.approve"].waitForExistence(timeout: 10)); XCTAssertTrue(app.staticTexts["worker.reviewPatch"].exists)
        shot("Separate exact patch build review — working source unchanged")
        app.buttons["worker.cancelApproval"].click(); XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("UIWorkerPreview.app").path))
        reveal(build); build.click(); XCTAssertTrue(app.buttons["worker.approve"].waitForExistence(timeout: 10)); app.buttons["worker.approve"].click()
        _ = state("built", timeout: 130)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: folder.appendingPathComponent("UIWorkerPreview.app/Contents/MacOS/UIWorkerPreview").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("build-receipt.json").path))
        let preview = app.buttons["worker.preview." + id]; reveal(preview); preview.click()
        XCTAssertTrue(app.buttons["worker.closePreview"].waitForExistence(timeout: 10))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("manifest.json"))) as? [String: Any])
        let style = try XCTUnwrap(object["style"] as? [String: Any]), headline = try XCTUnwrap(style["headline"] as? String)
        XCTAssertEqual(object["version"] as? Int,3) // UIWorkerContract.sources = greetingSources, renderer contract 3 (UIImplementationWorker.swift:15,22)
        for name in ["ButlerThinking-v2.png","ButlerWave-v2.png","ButlerGreeting-v3.png","ButlerGreeting-v4.png"] {XCTAssertTrue(FileManager.default.fileExists(atPath:folder.appendingPathComponent("UIWorkerPreview.app/Contents/Resources/"+name).path))}
        XCTAssertEqual(app.staticTexts["worker.previewHeadline"].value as? String ?? app.staticTexts["worker.previewHeadline"].label, headline)
        shot("Working native appearance preview — generated layout and Butler")
        app.buttons["worker.previewReview"].click(); XCTAssertTrue(app.buttons["worker.previewCloseSample"].waitForExistence(timeout: 5)); app.buttons["worker.previewCloseSample"].click()
        app.buttons["worker.previewHelp"].click(); XCTAssertTrue(app.staticTexts["worker.previewHelpText"].exists)
        let hero=app.images["worker.previewHeroButler"]
        XCTAssertTrue((hero.value as? String ?? "").contains("Complete character artwork"))
        XCTAssertTrue(app.buttons["worker.previewWave"].isEnabled);app.buttons["worker.previewWave"].click();Thread.sleep(forTimeInterval:0.35)
        shot("In-app animated worker preview — matching reviewed artwork")
        app.checkBoxes["worker.previewMotion"].click();XCTAssertFalse(app.buttons["worker.previewWave"].isEnabled)
        app.checkBoxes["worker.previewAvatar"].click(); XCTAssertTrue(app.buttons["worker.previewHelp"].isHittable)
        shot("Native preview help and sample review — no model execution controls")
        app.buttons["worker.closePreview"].click()
        let receipt = try Data(contentsOf: folder.appendingPathComponent("build-receipt.json"))
        app.typeKey("q", modifierFlags: .command); XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
        app.launch(); XCTAssertTrue(app.buttons["butler.creative"].waitForExistence(timeout: 10)); app.buttons["butler.creative"].click()
        reveal(app.buttons["worker.history"]); _ = state("built")
        XCTAssertFalse(app.buttons["worker.approve"].exists); XCTAssertFalse(app.buttons["worker.reviewBuild." + id].exists)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("build-receipt.json")), receipt); XCTAssertEqual(try Data(contentsOf: base), original)
        shot("Saved UI worker result after normal Quit and reopen — no restored approval")
    }
}
