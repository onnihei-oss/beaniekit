import XCTest
@testable import BeanieKitCore

final class WorkshopNavigationTests: XCTestCase {
    func testRouteIdentityAndSharedGroupsKeepEveryExistingScreenExactlyOnce() {
        XCTAssertEqual(WorkshopDestination.allCases.map(\.rawValue), ["Dashboard", "The Roundtable", "Table", "Projects", "Creative Studio", "Web Studio", "Agent Studio", "Toolbox", "Storage Guardian", "Workshop"])
        let ordered = WorkshopDestination.navigationOrder
        XCTAssertEqual(ordered.count, 7); XCTAssertEqual(Set(ordered), Set(WorkshopDestination.allCases.map(\.canonical)))
        XCTAssertEqual(ordered.map(\.title), ["Dashboard","The Roundtable","Table","Work","Toolbox","Storage Guardian","Workshop"])
        XCTAssertEqual(WorkshopDestination.creative.canonical,.workshop)
        XCTAssertEqual(WorkshopDestination.web.canonical,.agents)
        XCTAssertEqual(WorkshopDestination.matching("Creative Studio"),[.workshop])
        XCTAssertEqual(WorkshopDestination.matching("Agent Studio"),[.agents])
        XCTAssertEqual(WorkshopDestination.matching("Web Studio"),[.agents])
        XCTAssertEqual(WorkshopDestination.matching(" \n "), ordered)
        XCTAssertTrue(ordered.allSatisfy { $0.id == $0.rawValue && !$0.hint.isEmpty })
    }
    func testSearchNamesSynonymsWhitespaceCaseAndAccentsWithoutExtraRoutes() {
        XCTAssertEqual(WorkshopDestination.matching("  BÚTLER  design \n"), [.workshop])
        XCTAssertEqual(WorkshopDestination.matching("CoDeX"), [.roundtable])
        XCTAssertEqual(WorkshopDestination.matching("source compile"), [.agents])
        XCTAssertEqual(WorkshopDestination.matching("website"), [.agents])
        XCTAssertEqual(WorkshopDestination.matching("restore"), [.guardian])
        XCTAssertEqual(WorkshopDestination.matching("mcp"), [.toolbox])
        XCTAssertEqual(WorkshopDestination.matching("diagnostics"), [.guardian])
        XCTAssertEqual(WorkshopDestination.matching("unmatched screen"), [])
        XCTAssertEqual(WorkshopDestination.matching("work" ).first, .agents)
    }
    func testKeyboardSelectionSurvivesMatchingQueryAndWrapsBothDirections() {
        var state = WorkshopNavigation(current: .creative)
        XCTAssertEqual(state.selected,.workshop)
        state.search("studio"); XCTAssertEqual(state.selected, .workshop)
        state.move(forward: true); XCTAssertEqual(state.selected, .agents)
        state.move(forward: true); XCTAssertEqual(state.selected, .workshop)
        state.move(forward: false); XCTAssertEqual(state.selected, .agents)
        state.select(.dashboard); XCTAssertEqual(state.selected, .agents)
        state.search("models"); XCTAssertEqual(state.selected, .roundtable)
    }
    func testNoResultsCannotSelectOrOpenAndFreshStateResetsSearch() {
        var state = WorkshopNavigation(current: .roundtable)
        state.search("no such screen"); XCTAssertNil(state.selected)
        state.move(forward: true); state.move(forward: false); state.select(.agents)
        XCTAssertNil(state.selected)
        state.search(""); XCTAssertEqual(state.selected, .dashboard)
        let reopened = WorkshopNavigation(current: .projects)
        XCTAssertEqual(reopened.query, ""); XCTAssertEqual(reopened.selected, .dashboard)
    }
    func testQueryIsBoundedByCharactersAndSearchHasSameBoundary() {
        var state = WorkshopNavigation(current: .dashboard)
        let bounded = String(repeating: " ", count: 250) + "Butler"
        state.search(bounded + " ignored")
        XCTAssertEqual(state.query.count, 256); XCTAssertEqual(state.results, [.workshop])
        XCTAssertEqual(WorkshopDestination.matching(bounded + " ignored"), state.results)
        state.search(String(repeating: "👩🏽‍💻", count: 300)); XCTAssertEqual(state.query.count, 256)
        XCTAssertTrue(state.results.isEmpty); XCTAssertNil(state.selected)
    }
}
