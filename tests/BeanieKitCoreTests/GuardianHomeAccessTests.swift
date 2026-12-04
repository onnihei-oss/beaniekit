import XCTest
@testable import BeanieKitCore

final class GuardianHomeAccessTests: XCTestCase {
    private let realRoot = "/Users/someone/Code/BeanieKit"

    func testRealCheckoutWithCleanEnvironmentMayOpenHome() {
        XCTAssertNil(GuardianHomeAccess.blockReason(root: realRoot, environment: [:], temporaryDirectory: ""))
    }

    func testTemporaryWorkspacesAreBlocked() {
        for root in ["/private/tmp/beaniekit-ui.abc/xcode fixture workspace", "/tmp/x",
                     "/var/folders/aa/T/fixture", "/private/var/folders/aa/T/fixture"] {
            XCTAssertNotNil(GuardianHomeAccess.blockReason(root: root, environment: [:], temporaryDirectory: ""), root)
        }
        XCTAssertNotNil(GuardianHomeAccess.blockReason(root: "/Volumes/Scratch/T/work", environment: [:],
                                                       temporaryDirectory: "/Volumes/Scratch/T/"))
    }

    func testAnyFixtureSwitchBlocksEvenARealCheckout() {
        for key in ["BEANIEKIT_FIXTURE_TABLE", "BEANIEKIT_TEST_LOCAL_BUILDS", "BEANIEKIT_STORAGE_FIXTURE",
                    "BEANIEKIT_STORAGE_NATIVE_FIXTURE", "BEANIEKIT_UI_FIXTURE_ROOT"] {
            XCTAssertNotNil(GuardianHomeAccess.blockReason(root: realRoot, environment: [key: "1"], temporaryDirectory: ""), key)
        }
    }

    func testEmptySwitchAndUnrelatedVariablesDoNotBlock() {
        let environment = ["BEANIEKIT_FIXTURE_TABLE": "", "BEANIEKIT_ROOT": realRoot]
        XCTAssertNil(GuardianHomeAccess.blockReason(root: realRoot, environment: environment, temporaryDirectory: ""))
    }

    func testMissingOrRelativeRootIsBlocked() {
        XCTAssertNotNil(GuardianHomeAccess.blockReason(root: "", environment: [:], temporaryDirectory: ""))
        XCTAssertNotNil(GuardianHomeAccess.blockReason(root: "Code/BeanieKit", environment: [:], temporaryDirectory: ""))
    }

    func testDisplayHidesTheAccountName() {
        XCTAssertEqual(GuardianHomeAccess.display("/Users/someone/Downloads", home: "/Users/someone"), "~/Downloads")
        XCTAssertEqual(GuardianHomeAccess.display("/Users/someone", home: "/Users/someone/"), "~")
        XCTAssertEqual(GuardianHomeAccess.display("/Users/someoneelse/Downloads", home: "/Users/someone"),
                       "/Users/someoneelse/Downloads")
        XCTAssertEqual(GuardianHomeAccess.display("/Volumes/Data/x", home: "/Users/someone"), "/Volumes/Data/x")
    }
}
