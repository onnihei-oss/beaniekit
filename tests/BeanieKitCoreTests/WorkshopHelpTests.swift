import XCTest
@testable import BeanieKitCore

final class WorkshopHelpTests:XCTestCase {
    func testTopicsOnlyNavigateToKnownImplementedPagesAndKeepBoundariesVisible() {
        XCTAssertEqual(Set(WorkshopHelpTopic.allCases.map(\.id)).count,WorkshopHelpTopic.allCases.count)
        let routes=Set(["Dashboard","The Roundtable","Workshop","Projects","Toolbox"])
        for topic in WorkshopHelpTopic.allCases {XCTAssertTrue(routes.contains(topic.route));XCTAssertFalse(topic.help.isEmpty)}
        XCTAssertTrue(WorkshopHelpTopic.discussion.help.contains("partial result"))
        XCTAssertTrue(WorkshopHelpTopic.creative.help.contains("Nothing is applied automatically"))
        XCTAssertTrue(WorkshopHelpTopic.projects.help.contains("No project files"))
    }
    func testSuggestionsPrioritizeCurrentScreenAndKeepGuardianHelpSeparate() {
        XCTAssertEqual(WorkshopHelpTopic.suggestions(screen:"Projects",query:""),[.projects])
        XCTAssertEqual(WorkshopHelpTopic.suggestions(screen:"Workshop",query:"  "),[.creative])
        XCTAssertEqual(WorkshopHelpTopic.suggestions(screen:"Storage Guardian",query:""),[])
        XCTAssertEqual(WorkshopHelpTopic.suggestions(screen:"The Roundtable",query:"").count,3)
    }
    func testSearchIsLiteralCaseInsensitiveAndDoesNotInventActions() {
        XCTAssertEqual(WorkshopHelpTopic.suggestions(screen:"Dashboard",query:"  COMPaRE  "),[.compare])
        XCTAssertEqual(WorkshopHelpTopic.suggestions(screen:"Projects",query:"no matching help fixture"),[])
        XCTAssertEqual(WorkshopHelpTopic.suggestions(screen:"Dashboard",query:".*"),[])
        XCTAssertTrue(WorkshopHelpTopic.suggestions(screen:"Dashboard",query:"local model").contains(.local))
    }
}
