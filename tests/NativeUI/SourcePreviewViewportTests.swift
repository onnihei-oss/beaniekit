import XCTest
import AppKit
@MainActor final class SourcePreviewViewportTests:XCTestCase {
 func testTrustedHarnessCounterResizeAndClose() throws {
  continueAfterFailure=false
  let info=try JSONDecoder().decode(Info.self,from:Data(contentsOf:URL(fileURLWithPath:"__BEANIEKIT_RUNTIME_INFO__")))
  let process=try XCTUnwrap(NSRunningApplication(processIdentifier:info.pid))
  XCTAssertEqual(process.bundleIdentifier,info.bundleID)
  XCTAssertEqual(process.executableURL?.resolvingSymlinksInPath().path,URL(fileURLWithPath:info.executable).resolvingSymlinksInPath().path)
  let appURL=URL(fileURLWithPath:info.executable).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  let app=XCUIApplication(url:appURL)
  XCTAssertNotEqual(app.state,.notRunning,"Xcode must attach to the already managed process; never launch a substitute")
  XCTAssertEqual(app.state,.runningForeground,"The managed harness activates its own preview")
  let window=app.windows["BeanieKit · isolated source preview"]
  XCTAssertTrue(window.waitForExistence(timeout:5))
  XCTAssertEqual(window.frame.width,800,accuracy:1,"Trusted initial content width must not collapse to the candidate intrinsic width")
  let counter=app.buttons["preview.counter"]
  XCTAssertTrue(counter.waitForExistence(timeout:5));XCTAssertEqual(counter.label,"Count: 0")
  counter.click();XCTAssertEqual(counter.label,"Count: 1")
  counter.typeKey(.space,modifierFlags:[]);XCTAssertEqual(counter.label,"Count: 2")
  func shot(_ name:String){let item=XCTAttachment(screenshot:window.screenshot());item.name=name;item.lifetime = .keepAlways;add(item);print("RUNTIME FIXTURE \(name)\n\(window.debugDescription)")}
  shot("Managed preview — actual pointer and keyboard counter interaction")
  let before=window.frame
  window.coordinate(withNormalizedOffset:CGVector(dx:1,dy:1)).withOffset(CGVector(dx:-3,dy:-3)).press(forDuration:0.1,thenDragTo:window.coordinate(withNormalizedOffset:CGVector(dx:1,dy:1)).withOffset(CGVector(dx:240,dy:180)))
  XCTAssertGreaterThan(window.frame.width,before.width+50)
  counter.click();XCTAssertEqual(counter.label,"Count: 3")
  shot("Managed preview — expanded interactive window")
  let expanded=window.frame
  window.coordinate(withNormalizedOffset:CGVector(dx:1,dy:1)).withOffset(CGVector(dx:-3,dy:-3)).press(forDuration:0.1,thenDragTo:window.coordinate(withNormalizedOffset:CGVector(dx:1,dy:1)).withOffset(CGVector(dx:-180,dy:-120)))
  XCTAssertLessThan(window.frame.width,expanded.width-50)
  counter.click();XCTAssertEqual(counter.label,"Count: 4")
  shot("Managed preview — compact interactive window")
  XCTAssertNotNil(NSRunningApplication(processIdentifier:info.pid))
  window.buttons["_XCUI:CloseWindow"].click()
  XCTAssertTrue(app.wait(for:.notRunning,timeout:5))
 }
 struct Info:Decodable{let pid:Int32;let bundleID:String;let executable:String}
}
