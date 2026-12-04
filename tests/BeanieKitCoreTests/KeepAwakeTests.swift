import XCTest
@testable import BeanieKitCore

/// Owner decision, 2026-12-01: the Mac stays awake while a Roundtable or Table run is going, and only then.
@MainActor
final class KeepAwakeTests: XCTestCase {
    func testTableRunKeepsTheMacAwakeOnlyWhileItRuns() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().appendingPathComponent("Keep awake \(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let library = RoundtableLibrary(root: root)
        XCTAssertFalse(library.keepsMacAwake)
        library.setTableRunning(true)
        XCTAssertTrue(library.keepsMacAwake)
        library.setTableRunning(true)
        XCTAssertTrue(library.keepsMacAwake, "a repeated start keeps one activity")
        library.setTableRunning(false)
        XCTAssertFalse(library.keepsMacAwake)
    }
}
