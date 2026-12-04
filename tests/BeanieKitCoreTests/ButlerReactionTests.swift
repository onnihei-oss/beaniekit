import XCTest
@testable import BeanieKitCore

final class ButlerReactionTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 10_000)
    func testAwaitingReviewTakesPrecedenceOverOtherWorkWithoutFinishingIt() {
        var l = ButlerReactionLedger(); l.update(source: "run", signal: .init(.working,"Roundtable"),now: now)
        l.update(source: "review",signal: .init(.waiting,"UI build"),now: now)
        XCTAssertEqual(l.current(at:now).phase,.waiting)
        l.update(source: "review",signal: .idle,now:now)
        XCTAssertEqual(l.current(at:now).phase,.working)
    }
    func testLoadedSuccessAndUnchangedHistoryDoNotCelebrate() {
        var l=ButlerReactionLedger();let s=ButlerSignal(.success,"Old result",event:"saved")
        l.update(source:"history",signal:s,now:now);XCTAssertEqual(l.current(at:now),.idle)
        l.update(source:"history",signal:s,now:now.addingTimeInterval(1));XCTAssertEqual(l.current(at:now),.idle)
    }
    func testActualSuccessExpiresOnceAndUnchangedSignalsDoNotRetrigger() {
        var l=ButlerReactionLedger();l.update(source:"work",signal:.init(.working,"Worker"),now:now)
        let done=ButlerSignal(.success,"Worker",event:"one")
        l.update(source:"work",signal:done,now:now.addingTimeInterval(1));XCTAssertEqual(l.current(at:now.addingTimeInterval(2)).phase,.success)
        XCTAssertEqual(l.nextExpiry(after:now),now.addingTimeInterval(9))
        l.update(source:"work",signal:done,now:now.addingTimeInterval(8));XCTAssertEqual(l.current(at:now.addingTimeInterval(9)),.idle)
    }
    func testHistoryRefreshCannotReplaySameCompletedEvent() {
        var l=ButlerReactionLedger(); l.update(source:"work",signal:.init(.working,"Worker"),now:now)
        l.update(source:"work",signal:.init(.success,"Worker",event:"one"),now:now)
        l.update(source:"work",signal:.init(.checking,"History"),now:now.addingTimeInterval(20))
        l.update(source:"work",signal:.init(.success,"Worker",event:"one"),now:now.addingTimeInterval(21))
        XCTAssertEqual(l.current(at:now.addingTimeInterval(21)),.idle)
    }
    func testInitiallySuppressedLoadedResultCannotCelebrateAfterChecking() {
        var l=ButlerReactionLedger();let old=ButlerSignal(.success,"Old result",event:"old")
        l.update(source:"history",signal:old,now:now);XCTAssertEqual(l.current(at:now),.idle)
        l.update(source:"history",signal:.init(.checking,"History"),now:now)
        l.update(source:"history",signal:old,now:now);XCTAssertEqual(l.current(at:now),.idle)
    }
    func testFreshHistoryCheckCannotManufactureCompletion() {
        var l=ButlerReactionLedger();l.update(source:"history",signal:.init(.checking,"History"),now:now)
        l.update(source:"history",signal:.init(.success,"Old run",event:"old"),now:now)
        XCTAssertEqual(l.current(at:now),.idle)
    }
    func testApprovedWorkMayCheckpointBeforeItsTerminalResult() {
        var l=ButlerReactionLedger();l.update(source:"run",signal:.init(.working,"Roundtable"),now:now)
        l.update(source:"run",signal:.init(.checking,"Local checkpoint"),now:now)
        l.update(source:"run",signal:.init(.success,"Roundtable",event:"new"),now:now)
        XCTAssertEqual(l.current(at:now).phase,.success)
    }
    func testNewApprovalClearsItsOldTerminalAndIsNeverExpired() {
        var l=ButlerReactionLedger();l.update(source:"worker",signal:.init(.error,"Worker"),now:now)
        l.update(source:"worker",signal:.init(.waiting,"Worker"),now:now.addingTimeInterval(1))
        XCTAssertEqual(l.current(at:now.addingTimeInterval(999)).phase,.waiting)
    }
    func testPartialUsageUnknownFailureAndUnknownStatesAreNeverSuccess() {
        for state in ["failed","usageLimit","usageUnknown","running","interrupted","partial","unknown"] {
            XCTAssertEqual(ButlerSignal.runOutcome(state,task:"Run",event:"id").phase,.error,state)
        }
        XCTAssertEqual(ButlerSignal.runOutcome("cancelled",task:"Run",event:"id").phase,.cancelled)
        for state in ["complete","built","awaitingBuild"] { XCTAssertEqual(ButlerSignal.runOutcome(state,task:"Run",event:"id").phase,.success) }
    }
    func testCheckingNeverBecomesModelWorkOrApproval() {
        var l=ButlerReactionLedger();l.update(source:"metadata",signal:.init(.checking,"Model metadata"),now:now)
        XCTAssertEqual(l.current(at:now).phase,.checking)
        l.update(source:"metadata",signal:.idle,now:now);XCTAssertEqual(l.current(at:now),.idle)
    }
    func testRemovalAndFreshWorkspaceDiscardAllPresentationState() {
        var l=ButlerReactionLedger();l.update(source:"local",signal:.init(.waiting,"Local run"),now:now)
        l.remove(source:"local");XCTAssertEqual(l.current(at:now),.idle)
        l.update(source:"x",signal:.init(.error,"Check"),now:now)
        let reopened=ButlerReactionLedger();XCTAssertEqual(reopened.current(at:now),.idle)
    }
    func testActiveWorkOutranksTerminalAndEqualPriorityUsesLatestChange() {
        var l=ButlerReactionLedger();l.update(source:"a",signal:.init(.working,"First"),now:now)
        l.update(source:"b",signal:.init(.working,"Second"),now:now)
        l.update(source:"error",signal:.init(.error,"Old error"),now:now)
        XCTAssertEqual(l.current(at:now).task,"Second")
        l.remove(source:"b");XCTAssertEqual(l.current(at:now).task,"First")
    }
}

final class WorkshopPixelGlyphTests: XCTestCase {
    func testAllTenDestinationsHaveDistinctValidTwoInkSprites() {
        XCTAssertEqual(WorkshopPixelGlyph.allCases.count,10)
        var silhouettes=Set<String>()
        for glyph in WorkshopPixelGlyph.allCases {
            XCTAssertEqual(glyph.rows.count,glyph == .dashboard ? 32 : 16,glyph.rawValue)
            for row in glyph.rows { XCTAssertEqual(row.count,glyph.rows.count);XCTAssertTrue(Set(row).isSubset(of:Set(".0123"))) }
            let pixels=glyph.rows.joined();XCTAssertTrue(pixels.contains("1"));XCTAssertTrue(pixels.contains("2"));silhouettes.insert(pixels)
        }
        XCTAssertEqual(silhouettes.count,10)
    }
}
