import XCTest
@testable import BeanieKitCore

final class ActivityNotifierTests: XCTestCase {
    private let secret = "PRIVATE prompt about /Users/someone/Code/secret-project"

    private func row(_ id: String, _ kind: ActivityRow.Kind, _ status: ActivityRow.Status) -> ActivityRow {
        ActivityRow(id: id, kind: kind, status: status, title: secret, detail: secret, time: nil, target: .table)
    }

    func testFirstReadIsABaselineAndNeverNotifies() {
        let current = [row("a", .tableRun, .done), row("b", .workProposal, .needsYou)]
        XCTAssertEqual(ActivityNotifier.notices(previous: nil, current: current, enabled: Set(NotificationKind.allCases)), [])
    }

    func testOnlyRealTransitionsOfEnabledKindsNotify() {
        let before = [row("a", .tableRun, .running), row("b", .workCheck, .running), row("c", .classicRun, .done),
                      row("d", .workProposal, .running), row("e", .guardianCopy, .queued)]
        let after = [row("a", .tableRun, .done), row("b", .workCheck, .failed), row("c", .classicRun, .done),
                     row("d", .workProposal, .needsYou), row("e", .guardianCopy, .done), row("new", .tableRun, .done)]
        let all = ActivityNotifier.notices(previous: before, current: after, enabled: Set(NotificationKind.allCases))
        XCTAssertEqual(all.map(\.body), ["A Table run finished.", "A Work check failed.", "A Work run is waiting for your review.",
                                         "A Guardian copy finished."])
        XCTAssertEqual(all.map(\.kind), [.runFinished, .checkFinished, .approvalWaiting, .checkFinished])
        let runsOnly = ActivityNotifier.notices(previous: before, current: after, enabled: [.runFinished])
        XCTAssertEqual(runsOnly.map(\.body), ["A Table run finished."])
        XCTAssertEqual(ActivityNotifier.notices(previous: before, current: after, enabled: []), [])
    }

    func testNoticesCarryNoTitlesPromptsOrPaths() {
        let before = NotificationKind.allCases.isEmpty ? [] : [row("a", .tableRun, .running), row("b", .projectTask, .queued)]
        let after = [row("a", .tableRun, .failed), row("b", .projectTask, .needsYou)]
        let notices = ActivityNotifier.notices(previous: before, current: after, enabled: Set(NotificationKind.allCases))
            + [ActivityNotifier.cleanup(undo: false, done: 12, failed: 1), ActivityNotifier.cleanup(undo: true, done: 1, failed: 0)]
        XCTAssertEqual(notices.count, 4)
        for notice in notices {
            for text in [notice.title, notice.body, notice.id] {
                XCTAssertFalse(text.contains("PRIVATE") || text.contains("/") || text.contains("secret"), text)
                XCTAssertLessThanOrEqual(text.count, 80)
            }
        }
        XCTAssertEqual(notices[2].body, "Cleanup finished: 12 files moved to the Trash. 1 needs review.")
        XCTAssertEqual(notices[3].body, "Cleanup finished: 1 file restored.")
    }

    func testKindsAreOffUntilSwitchedOn() {
        let name = "beaniekit.test.notify." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(NotificationKind.enabled(in: defaults), [])
        defaults.set(true, forKey: NotificationKind.cleanupFinished.defaultsKey)
        XCTAssertEqual(NotificationKind.enabled(in: defaults), [.cleanupFinished])
    }
}
