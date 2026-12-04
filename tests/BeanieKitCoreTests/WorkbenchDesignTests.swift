import XCTest
@testable import BeanieKitCore

final class WorkbenchDesignTests: XCTestCase {
    func testEverySignalHasWordsAndADistinctShape() {
        let shapes = Set(WorkbenchSignal.allCases.map(\.shape))
        XCTAssertEqual(shapes.count, WorkbenchSignal.allCases.count, "the LED shape tells states apart without colour")
        for signal in WorkbenchSignal.allCases { XCTAssertFalse(signal.words.isEmpty) }
        XCTAssertEqual(WorkbenchSignal.allCases.filter(\.mayAnimate), [.running], "only real work may loop")
    }

    func testSizeClassBreakpoints() {
        XCTAssertEqual(WorkbenchSizeClass.forWidth(980), .compact)
        XCTAssertEqual(WorkbenchSizeClass.forWidth(999.5), .compact)
        XCTAssertEqual(WorkbenchSizeClass.forWidth(1000), .narrow)
        XCTAssertEqual(WorkbenchSizeClass.forWidth(1179), .narrow)
        XCTAssertEqual(WorkbenchSizeClass.forWidth(1180), .regular)
        XCTAssertEqual(WorkbenchSizeClass.forWidth(1440), .regular)
        XCTAssertLessThan(WorkbenchSizeClass.compact, WorkbenchSizeClass.regular)
    }

    func testScreenEffectsRespectReduceMotionAndLevels() {
        XCTAssertEqual(WorkbenchScreenEffects.full.effective(reduceMotion: true), .off)
        XCTAssertEqual(WorkbenchScreenEffects.calm.effective(reduceMotion: false), .calm)
        XCTAssertTrue(WorkbenchScreenEffects.calm.calmEffects)
        XCTAssertFalse(WorkbenchScreenEffects.calm.fullEffects)
        XCTAssertTrue(WorkbenchScreenEffects.full.fullEffects)
        XCTAssertFalse(WorkbenchScreenEffects.off.calmEffects)
        XCTAssertFalse(WorkbenchScreenEffects.showsTexture(increaseContrast: true))
    }

    func testSteppedFramesAreWholeStepsWithinBounds() {
        XCTAssertEqual(WorkbenchSteps.frame(elapsed: 0, duration: 1, steps: 4, loops: false), 0)
        XCTAssertEqual(WorkbenchSteps.frame(elapsed: 0.26, duration: 1, steps: 4, loops: false), 1)
        XCTAssertEqual(WorkbenchSteps.frame(elapsed: 0.99, duration: 1, steps: 4, loops: false), 3)
        XCTAssertEqual(WorkbenchSteps.frame(elapsed: 5, duration: 1, steps: 4, loops: false), 3, "a one-shot effect holds its last step")
        XCTAssertEqual(WorkbenchSteps.frame(elapsed: 1.26, duration: 1, steps: 4, loops: true), 1, "a loop wraps")
        XCTAssertEqual(WorkbenchSteps.frame(elapsed: 0.5, duration: 1, steps: 20, loops: false), 4, "steps clamp to 8")
        XCTAssertEqual(WorkbenchSteps.frame(elapsed: 0.5, duration: 1, steps: 1, loops: false), 1, "steps clamp to 3")
    }

    func testPhosphorDecayFallsInStepsToZero() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(WorkbenchSteps.decay(changedAt: start, now: start, duration: 600), 1)
        XCTAssertEqual(WorkbenchSteps.decay(changedAt: start, now: start.addingTimeInterval(300), duration: 600), 0.5)
        XCTAssertEqual(WorkbenchSteps.decay(changedAt: start, now: start.addingTimeInterval(599), duration: 600), 0.125)
        XCTAssertEqual(WorkbenchSteps.decay(changedAt: start, now: start.addingTimeInterval(600), duration: 600), 0)
        XCTAssertEqual(WorkbenchSteps.decay(changedAt: start, now: start.addingTimeInterval(-5), duration: 600), 1, "clock skew never hides a change")
    }

    func testNeedsYouBlinkStopsAfterItsWindow() {
        let start = Date(timeIntervalSince1970: 0)
        XCTAssertTrue(WorkbenchSteps.blinks(arrivedAt: start, now: start.addingTimeInterval(10), window: 30))
        XCTAssertFalse(WorkbenchSteps.blinks(arrivedAt: start, now: start.addingTimeInterval(30), window: 30))
    }

    func testSpecTextColoursMeetContrastOnEveryBackground() throws {
        let backgrounds = ["171A26", "131521", "1E2232", "272C3F", "0F1118"]
        let text = ["F5EAD4", "C3BCAA", "A9A493", "E2B44C", "65C9BC", "F08770", "FF6369", "9AA0B8", "8FE6A0"]
        for fg in text { for bg in backgrounds {
            let ratio = try XCTUnwrap(WorkbenchContrast.ratio(fg, bg))
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(fg) on \(bg)")
        } }
        for bg in backgrounds { XCTAssertGreaterThanOrEqual(try XCTUnwrap(WorkbenchContrast.ratio("6E7898", bg)), 3.0, "control border on \(bg)") }
        XCTAssertNil(WorkbenchContrast.ratio("xyz", "000000"))
        XCTAssertEqual(try XCTUnwrap(WorkbenchContrast.ratio("FFFFFF", "000000")), 21, accuracy: 0.01)
    }
}
