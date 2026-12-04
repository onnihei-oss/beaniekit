import XCTest

/// This test is compiled only by the separately opted-in, one-run live harness.
@MainActor final class NativeScreenTests: XCTestCase {
    // Skip macOS window restore, so a crash in an earlier run cannot show a "Reopen windows?" alert over the app.
    let app: XCUIApplication = { let a = XCUIApplication(); a.launchArguments += ["-ApplePersistenceIgnoreState", "YES", "-bk.roundtable.mode", "classic"]; return a }()
    let workspace = "__BEANIEKIT_UI_FIXTURE_ROOT__"
    let question = "__DISCUSSION_QUESTION__"
    let models = ["claude-opus-5-5","qwen2.5:3b","gpt-6.1-sol","claude-opus-5-5","qwen2.5:3b","gpt-6.1-sol","claude-opus-5-5","gpt-6.1-sol"]
    func text(_ item:XCUIElement)->String { item.value.map { String(describing:$0) } ?? item.label }
    func reveal(_ item:XCUIElement,in scrollID:String="roundtable.contents") {
        let scroll=app.scrollViews[scrollID]
        for _ in 0..<24 {
            if item.exists && item.isHittable && item.frame.minY >= scroll.frame.minY && item.frame.maxY <= scroll.frame.maxY { return }
            scroll.scroll(byDeltaX:0,deltaY:item.exists && item.frame.minY < scroll.frame.minY ? 180 : -180)
        }
        XCTAssertTrue(item.isHittable && item.frame.minY >= scroll.frame.minY && item.frame.maxY <= scroll.frame.maxY,app.debugDescription)
    }
    func replace(_ item:XCUIElement,_ value:String) {
        reveal(item);item.click();item.typeKey("a",modifierFlags:.command);item.typeText(value)
        XCTAssertEqual(item.value as? String,value)
    }
    func choose(_ picker:XCUIElement,_ prefix:String) {
        reveal(picker,in:"team.contents");picker.click()
        let option=app.menuItems.matching(NSPredicate(format:"title BEGINSWITH %@ OR label BEGINSWITH %@",prefix,prefix)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout:5));option.click()
    }
    func shot(_ name:String) {
        let a=XCTAttachment(screenshot:app.windows.firstMatch.screenshot());a.name=name;a.lifetime = .keepAlways;add(a)
        print("AUTHORIZED UI DISCUSSION [\(name)]\n\(app.debugDescription)")
    }
    func testOneAuthorizedMixedUIDiscussionAndReopen() throws {
        continueAfterFailure=false;app.launchEnvironment["BEANIEKIT_ROOT"]=workspace;app.launch();defer { app.terminate() }
        XCTAssertTrue(app.buttons["butler.help"].waitForExistence(timeout:10))
        app.typeKey("2",modifierFlags:.command)
        XCTAssertTrue(app.textFields["Session title"].waitForExistence(timeout:10))
        replace(app.textFields["Session title"],"UI and Butler — real peer discussion")
        replace(app.textViews["Planning question"],question)
        reveal(app.buttons["team.open"]);app.buttons["team.open"].click()
        XCTAssertTrue(app.buttons["team.check"].waitForExistence(timeout:10));app.buttons["team.check"].click()
        let auto=app.buttons["team.auto"]
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:auto)],timeout:25),.completed)
        app.checkBoxes["team.provider.claude"].click();app.checkBoxes["team.provider.ollama"].click();auto.click()
        XCTAssertTrue(text(app.staticTexts["team.summary"]).contains("8 planned turns"))
        XCTAssertEqual(app.checkBoxes["team.discussion"].value as? Int,1)
        app.radioButtons["Customize team"].click()
        choose(app.popUpButtons["team.model.0"],"Claude · claude-opus-5-5")
        choose(app.popUpButtons["team.model.1"],"Local (Ollama) · qwen2.5:3b")
        choose(app.popUpButtons["team.model.2"],"Codex · gpt-6.1-sol")
        choose(app.popUpButtons["team.reviewer"],"1 · Claude")
        choose(app.popUpButtons["team.summarizer"],"3 · Codex")
        let total=app.steppers["team.totalSeconds"];reveal(total,in:"team.contents")
        total.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.2)).click()
        total.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.2)).click()
        XCTAssertTrue(text(total).contains("240"),app.debugDescription)
        app.buttons["team.review"].click();XCTAssertTrue(app.buttons["team.approve"].waitForExistence(timeout:10))
        XCTAssertEqual(text(app.staticTexts["team.reviewQuestion"]),question)
        let limits=text(app.staticTexts["team.reviewLimits"])
        print("FROZEN DISCUSSION LIMITS: \(limits)")
        XCTAssertTrue(limits.contains("8 planned") && limits.contains("45s") && limits.contains("240s"),limits)
        XCTAssertTrue(limits.filter(\.isNumber).contains("845240100000"),limits)
        XCTAssertTrue(app.staticTexts["team.reviewSharing"].isHittable)
        for i in 0..<8 { XCTAssertTrue(text(app.staticTexts["team.reviewTurn.\(i)"]).contains(models[i])) }
        for i in [1,4] { XCTAssertTrue(text(app.staticTexts["team.reviewLocal.\(i)"]).contains("357c53fb659c5076de1d65ccb0b397446227b71a42be9d1603d46168015c9e4b")) }
        shot("Exact eight-turn approval — Claude first, early local peer, cloud critique and synthesis")
        app.buttons["team.approve"].click() // The owner's explicit one-run authorization; never retried.
        let result=app.staticTexts["team.resultState"]
        XCTAssertTrue(result.waitForExistence(timeout:270));shot("Real UI discussion terminal state")
        XCTAssertTrue(text(result).contains("complete") && text(result).contains("8/8"),app.debugDescription)
        app.buttons["team.close"].click()
        let heading=app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@","8/8 ")).firstMatch;XCTAssertTrue(heading.waitForExistence(timeout:10))
        app.typeKey("q",modifierFlags:.command);XCTAssertTrue(app.wait(for:.notRunning,timeout:10))
        app.launch();XCTAssertTrue(app.buttons["Open saved…"].waitForExistence(timeout:10));app.buttons["Open saved…"].click()
        let open=app.buttons["Open UI and Butler — real peer discussion"];XCTAssertTrue(open.waitForExistence(timeout:5));open.click()
        XCTAssertTrue(heading.waitForExistence(timeout:10));XCTAssertFalse(app.buttons["team.approve"].exists)
        reveal(app.buttons["team.open"]);app.buttons["team.open"].click();XCTAssertTrue(app.buttons["team.check"].waitForExistence(timeout:5))
        XCTAssertFalse(app.buttons["team.review"].isEnabled);XCTAssertFalse(app.buttons["team.approve"].exists)
        shot("Real discussion reopened — no approval or model readiness restored")
        app.buttons["team.close"].click()
    }
}
