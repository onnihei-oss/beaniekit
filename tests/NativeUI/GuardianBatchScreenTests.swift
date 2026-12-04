import XCTest

@MainActor final class GuardianBatchScreenTests: XCTestCase {
    func testSelectThreeReopenAndUndo() throws {
        continueAfterFailure = false
        let candidate = URL(fileURLWithPath: "__GUARDIAN_CANDIDATE__")
        let native = __GUARDIAN_NATIVE_FIXTURE__ == 1
        let app = XCUIApplication(url: candidate.appendingPathComponent("BeanieKit.app"))
        // Xcode's sandboxed runner cannot write outside its container, so the calling script stages
        // the fixture (one keeper and four identical two-day-old copies) and removes it only after
        // this test passes. A failed run leaves the fixture and its recovery journal on disk.
        let fixture = URL(fileURLWithPath: "__GUARDIAN_FIXTURE__")
        let downloads = fixture.appendingPathComponent("Downloads")
        let keepers = fixture.appendingPathComponent("Keepers")
        let trash = fixture.appendingPathComponent("SimulatedTrash")
        let files = FileManager.default
        print("Guardian fixture: \(fixture.path)")
        let keeper = keepers.appendingPathComponent("keeper.bin")
        let copies = (0..<4).map { downloads.appendingPathComponent("copy-\($0).bin") }
        let bytes = Data("storage fixture".utf8)
        for path in [keeper] + copies { XCTAssertEqual(try Data(contentsOf: path), bytes) }

        app.launchEnvironment["BEANIEKIT_ROOT"] = candidate.path
        app.launchEnvironment["BEANIEKIT_STORAGE_FIXTURE"] = fixture.path
        app.launchEnvironment["BEANIEKIT_STORAGE_NATIVE_FIXTURE"] = native ? "1" : "0"
        func openStorage() {
            app.launch()
            let guardian = app.buttons["bk.rail.guardian"]
            XCTAssertTrue(guardian.waitForExistence(timeout: 15))
            guardian.click()
            XCTAssertTrue(app.buttons["storage.fixture.scan"].waitForExistence(timeout: 10))
        }
        openStorage()
        defer { app.terminate() }
        app.buttons["storage.fixture.scan"].click()
        let review = app.buttons["storage.fixture.review"]
        XCTAssertTrue(review.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(review.isEnabled)
        // Each toggle is saved in the worker's journal, so wait for it before the next click.
        for index in 0..<3 {
            let box = app.checkBoxes["storage.fixture.select.copy-\(index).bin"]
            XCTAssertTrue(box.waitForExistence(timeout: 10))
            let enabled = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: box)
            wait(for: [enabled], timeout: 10)
            box.click()
            let checked = expectation(for: NSPredicate(format: "value == 1"), evaluatedWith: box)
            wait(for: [checked], timeout: 10)
        }
        XCTAssertTrue(app.staticTexts["storage.fixture.selected"].label.hasPrefix("3 of") ||
                      (app.staticTexts["storage.fixture.selected"].value as? String)?.hasPrefix("3 of") == true)
        let ready = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: review)
        wait(for: [ready], timeout: 10)
        review.click()
        confirm("Move selected files", in: app)
        let undo = app.buttons["storage.fixture.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        XCTAssertEqual(copies.map { files.fileExists(atPath: $0.path) }, [false, false, false, true])
        let destinations = try native ? nativeTrashPaths(in: fixture) :
            files.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil)
        XCTAssertEqual(destinations.count, 3)
        for destination in destinations {
            XCTAssertEqual(destination.deletingLastPathComponent().lastPathComponent,
                           native ? ".Trash" : "SimulatedTrash")
            // The sandboxed runner may not read the real Trash; the worker verified those bytes.
            if !native { XCTAssertEqual(try Data(contentsOf: destination), bytes) }
        }
        XCTAssertEqual(try Data(contentsOf: keeper), bytes)

        app.terminate()
        openStorage()
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        undo.click()
        confirm("Restore files", in: app)
        for index in 0..<3 {
            let receipt = app.staticTexts["storage.fixture.receipt.copy-\(index).bin"]
            let restored = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "at-original", "at-original"), object: receipt)
            XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 10), .completed)
        }
        for path in [keeper] + copies { XCTAssertEqual(try Data(contentsOf: path), bytes) }
        if !native { XCTAssertTrue(destinations.allSatisfy { !files.fileExists(atPath: $0.path) }) }
    }

    /// Clicks a confirmation button wherever macOS presents it (sheet, dialog or window),
    /// never the copy this MacBook also shows in the Touch Bar.
    private func confirm(_ title: String, in app: XCUIApplication) {
        let deadline = Date(timeIntervalSinceNow: 8)
        repeat {
            for button in [app.sheets.buttons[title], app.dialogs.buttons[title], app.windows.buttons[title]]
            where button.firstMatch.exists {
                button.firstMatch.click()
                return
            }
            usleep(200_000)
        } while Date() < deadline
        XCTFail("No \(title) button. \(app.debugDescription)")
    }

    override func tearDown() {
        // A failed assertion skips the test's own terminate; never leave the candidate running.
        XCUIApplication(url: URL(fileURLWithPath: "__GUARDIAN_CANDIDATE__")
            .appendingPathComponent("BeanieKit.app")).terminate()
    }

    private func nativeTrashPaths(in fixture: URL) throws -> [URL] {
        struct Record: Decodable { let trash_path: String }
        let reader = Process()
        let output = Pipe()
        reader.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        reader.arguments = ["-readonly", "-json", fixture.appendingPathComponent("Recovery/native.sqlite").path,
                            "SELECT trash_path FROM items WHERE phase = 'trashed' ORDER BY position"]
        reader.standardOutput = output
        try reader.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        reader.waitUntilExit()
        XCTAssertEqual(reader.terminationStatus, 0)
        return try JSONDecoder().decode([Record].self, from: data)
            .map { URL(fileURLWithPath: $0.trash_path) }
    }
}
