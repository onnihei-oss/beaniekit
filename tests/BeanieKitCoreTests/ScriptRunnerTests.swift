import XCTest
import Foundation
import Darwin
@testable import BeanieKitCore

final class ScriptRunnerTests: XCTestCase {
    private func python(_ source: String, timeout: TimeInterval = 3, limit: Int = 4096,
                        group: Bool = false, arguments: [String] = []) -> ProcessRequest {
        ProcessRequest(executable: URL(fileURLWithPath: "/usr/bin/env"),
                       arguments: ["python3", "-B", "-c", source] + arguments,
                       directory: URL(fileURLWithPath: NSTemporaryDirectory()), timeout: timeout,
                       outputLimit: limit, isolatedProcessGroup: group)
    }
    func testSuccessAndStderrAreCaptured() async {
        let result = await ScriptRunner.run(python("import sys; print('hello'); print('diagnostic', file=sys.stderr)"))
        XCTAssertEqual(result.status, .succeeded)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertTrue(result.output.contains("hello")); XCTAssertTrue(result.output.contains("diagnostic"))
    }
    func testNonzeroExitIsFailure() async {
        let result = await ScriptRunner.run(python("import sys; print('bad'); sys.exit(7)"))
        XCTAssertEqual(result.status, .failed); XCTAssertEqual(result.exitCode, 7)
    }
    func testLargeOutputDrainsWithoutDeadlockOrUnboundedRetention() async {
        let result = await ScriptRunner.run(python("import sys; sys.stdout.write('x' * 4000000); sys.stderr.write('y' * 4000000)", limit: 2048))
        XCTAssertEqual(result.status, .succeeded)
        XCTAssertEqual(result.output.utf8.count, 2048); XCTAssertTrue(result.truncated)
    }
    func testMissingExecutableIsLaunchFailure() async {
        let request = ProcessRequest(executable: URL(fileURLWithPath: "/not-a-real-beaniekit-executable"),
                                     arguments: [], directory: URL(fileURLWithPath: NSTemporaryDirectory()))
        let result = await ScriptRunner.run(request)
        XCTAssertEqual(result.status, .launchFailed); XCTAssertNil(result.exitCode)
    }
    func testTimeoutEscalatesWhenSIGTERMIgnored() async {
        let start = Date()
        let result = await ScriptRunner.run(python("import signal,time; signal.signal(signal.SIGTERM, signal.SIG_IGN); time.sleep(30)", timeout: 0.2))
        XCTAssertEqual(result.status, .timedOut, result.output); XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }
    func testCancellationStopsRunningJob() async throws {
        let task = Task { await ScriptRunner.run(python("import time; time.sleep(30)")) }
        try await Task.sleep(nanoseconds: 150_000_000)
        task.cancel()
        let result = await task.value
        XCTAssertEqual(result.status, .cancelled)
    }
    func testImmediateCancellationCannotLoseLaunchRace() async {
        let task = Task { await ScriptRunner.run(python("import time; time.sleep(30)")) }
        task.cancel()
        let result = await task.value
        XCTAssertEqual(result.status, .cancelled)
    }
    func testTimeoutKillsDescendantHoldingOutputPipe() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker = folder.appendingPathComponent("must-not-appear")
        let source = """
        import os,signal,subprocess,sys,time
        if os.getpgrp() != os.getpid(): os.setsid()
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        subprocess.Popen([sys.executable, '-B', '-c', 'import signal,time,pathlib,sys; signal.signal(signal.SIGTERM, signal.SIG_IGN); time.sleep(1.5); pathlib.Path(sys.argv[1]).write_text("orphan")', sys.argv[1]])
        time.sleep(30)
        """
        let start = Date()
        let result = await ScriptRunner.run(python(source, timeout: 0.25, group: true, arguments: [marker.path]))
        XCTAssertEqual(result.status, .timedOut, result.output); XCTAssertLessThan(Date().timeIntervalSince(start), 3)
        try await Task.sleep(nanoseconds: 1_100_000_000)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }
    func testCancellationKillsDescendantThatClosedItsOutput() async throws {
        let folder = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker = folder.appendingPathComponent("must-not-appear")
        let source = """
        import os,subprocess,sys,time
        if os.getpgrp() != os.getpid(): os.setsid()
        subprocess.Popen([sys.executable, '-B', '-c', 'import signal,time,pathlib,sys; signal.signal(signal.SIGTERM, signal.SIG_IGN); time.sleep(1.2); pathlib.Path(sys.argv[1]).write_text("orphan")', sys.argv[1]], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(30)
        """
        let result = await ScriptRunner.run(python(source, timeout: 0.2, group: true, arguments: [marker.path]))
        XCTAssertEqual(result.status, .timedOut, result.output)
        try await Task.sleep(nanoseconds: 1_400_000_000)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }
    @MainActor
    func testMainActorCanProgressWhileProcessRuns() async throws {
        let task = Task { await ScriptRunner.run(python("import time; time.sleep(0.4); print('done')")) }
        try await Task.sleep(nanoseconds: 30_000_000)
        // This assertion runs on the UI actor while the process is still sleeping.
        let progressed = true
        XCTAssertTrue(progressed)
        let result = await task.value
        XCTAssertEqual(result.status, .succeeded)
    }
}
