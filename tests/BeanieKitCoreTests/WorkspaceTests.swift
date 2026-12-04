import XCTest
@testable import BeanieKitCore

final class WorkspaceTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("BeanieKit renamed with spaces \(UUID().uuidString)")
        for marker in Workspace.markers {
            let file = root.appendingPathComponent(marker)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: file)
        }
        return root
    }
    func testArbitraryRootAndSettingsRoundTrip() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertEqual(try Workspace.validate(root.path).path, root.path)
        let config = WorkspaceConfiguration(root: root.path)
        try config.save(in: root)
        XCTAssertEqual(try WorkspaceConfiguration.load(from: root), config)
    }
    func testInvalidRootAndScriptSymlinkAreRejected() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try Workspace.validate(""))
        let script = root.appendingPathComponent("roundtable/team_runner.py")
        try FileManager.default.removeItem(at: script)
        try FileManager.default.createSymbolicLink(at: script, withDestinationURL: URL(fileURLWithPath: "/etc/passwd"))
        XCTAssertThrowsError(try Workspace.validate(root.path))
    }
    func testSettingsCannotWriteThroughSymlink() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("local-config"),
                                                  withDestinationURL: URL(fileURLWithPath: NSTemporaryDirectory()))
        XCTAssertThrowsError(try WorkspaceConfiguration(root: root.path).save(in: root))
    }
    func testExplicitEnvironmentRootWinsAndInvalidValueIsVisible() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertEqual(Workspace.discover(environment: ["BEANIEKIT_ROOT": root.path]), root.path)
        XCTAssertEqual(Workspace.discover(environment: ["BEANIEKIT_ROOT": "/invalid-root"]), "/invalid-root")
    }
    func testAppOutsideTheCheckoutUsesTheBuildRecord() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let outside = "/Applications/BeanieKit.app/Contents/MacOS/BeanieKit"
        let found = Workspace.locate(environment: [:], workingDirectory: "/", executable: outside, buildRoot: root.path)
        XCTAssertEqual(found.path, root.path)
        XCTAssertEqual(found.source, .buildRecord)
    }
    func testTheFolderTheOwnerChoseIsFoundLastAndOnlyWhenValid() throws {
        let chosen = try fixture(), recorded = try fixture()
        defer { try? FileManager.default.removeItem(at: chosen); try? FileManager.default.removeItem(at: recorded) }
        let outside = "/Applications/BeanieKit.app/Contents/MacOS/BeanieKit"
        let found = Workspace.locate(environment: [:], workingDirectory: "/", executable: outside, buildRoot: nil, chosenRoot: chosen.path)
        XCTAssertEqual(found.path, chosen.path); XCTAssertEqual(found.source, .chosenFolder)
        XCTAssertEqual(Workspace.locate(environment: [:], workingDirectory: "/", executable: outside, buildRoot: recorded.path, chosenRoot: chosen.path).source,
                       .buildRecord, "a valid build record wins")
        XCTAssertEqual(Workspace.locate(environment: [:], workingDirectory: "/", executable: outside, buildRoot: nil, chosenRoot: "/nonexistent-folder").source, .none)
        XCTAssertEqual(Workspace.locate(environment: [:], workingDirectory: "/", executable: outside, buildRoot: "/nonexistent-build", chosenRoot: chosen.path).source,
                       .chosenFolder, "an invalid build record falls through to the chosen folder")
    }
    func testInvalidOrMissingBuildRecordFindsNothing() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.removeItem(at: root.appendingPathComponent("toolbox/audit.py"))
        let outside = "/Applications/BeanieKit.app/Contents/MacOS/BeanieKit"
        XCTAssertEqual(Workspace.locate(environment: [:], workingDirectory: "/", executable: outside, buildRoot: root.path, chosenRoot: nil).source, .none)
        XCTAssertEqual(Workspace.discover(environment: [:], workingDirectory: "/", executable: outside, buildRoot: nil), "")
    }
    func testLaunchFolderAndEnvironmentBeatTheBuildRecord() throws {
        let launched = try fixture(), recorded = try fixture()
        defer { try? FileManager.default.removeItem(at: launched); try? FileManager.default.removeItem(at: recorded) }
        let inside = launched.appendingPathComponent("toolbox").path
        let found = Workspace.locate(environment: [:], workingDirectory: inside, executable: "/usr/bin/true", buildRoot: recorded.path)
        XCTAssertEqual(found.path, launched.path)
        XCTAssertEqual(found.source, .launchFolder)
        XCTAssertEqual(Workspace.locate(environment: ["BEANIEKIT_ROOT": recorded.path], workingDirectory: inside,
                                        executable: "/usr/bin/true", buildRoot: nil).source, .environment)
    }
    func testPreviewRequestPreservesLiteralPromptAndNeverEnablesProviders() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let prompt = "literal $(touch /tmp/never) `commands` --run"
        let request = try PreviewCommand.roundtable(topic: prompt, mode: "deep", objective: "plan", web: false).request(root: root.path)
        XCTAssertTrue(request.arguments.contains(prompt))
        XCTAssertFalse(request.arguments.contains("--run")); XCTAssertFalse(request.arguments.contains("--apply"))
        XCTAssertTrue(request.isolatedProcessGroup)
        XCTAssertEqual(request.directory.path, root.path)
    }
    func testGuardianRequiresSelectionAndDoesNotCreateGlobalConfig() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try PreviewCommand.guardian(path: "", kind: "downloads").request(root: root.path))
        let request = try PreviewCommand.guardian(path: "/selected/folder", kind: "captures").request(root: root.path)
        XCTAssertTrue(request.arguments.contains("scan-folder"))
        XCTAssertFalse(request.arguments.contains("init")); XCTAssertFalse(request.arguments.contains("--config"))
    }
    func testRealRoundtablePreviewThroughNativeBridgeMakesNoModelCalls() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let request = try PreviewCommand.roundtable(topic: "Offline smoke fixture", mode: "quick", objective: "plan", web: false).request(root: root.path)
        let result = await ScriptRunner.run(request)
        XCTAssertEqual(result.status, .succeeded, result.displayText)
        let preview = try JSONDecoder().decode(TeamPreview.self, from: Data(result.output.utf8))
        XCTAssertEqual(preview.calls, 5); XCTAssertEqual(preview.roles.count, 5)
    }

}
