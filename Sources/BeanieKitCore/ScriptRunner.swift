import Foundation
import Darwin

public enum ScriptStatus: String, Sendable { case succeeded, failed, cancelled, timedOut, launchFailed }

public struct ScriptResult: Sendable {
    public let status: ScriptStatus
    public let exitCode: Int32?
    public let output: String
    public let truncated: Bool
    public var displayText: String {
        "\(output)\(truncated ? "\n[Output truncated; excess bytes drained.]" : "")\n[\(status.rawValue)\(exitCode.map { "; exit status: \($0)" } ?? "")]"
    }
}

public struct ProcessRequest: Sendable {
    public let executable: URL
    public let arguments: [String]
    public let directory: URL
    public var environment: [String: String]?
    public var timeout: TimeInterval
    public var outputLimit: Int
    /// Only true for process_host.py, which calls setsid before executing a CLI.
    public var isolatedProcessGroup: Bool
    public var stdoutOnly: Bool

    public init(executable: URL, arguments: [String], directory: URL,
                environment: [String: String]? = nil, timeout: TimeInterval = 30,
                outputLimit: Int = 1_048_576, isolatedProcessGroup: Bool = false, stdoutOnly: Bool = false) {
        self.executable = executable; self.arguments = arguments; self.directory = directory
        self.environment = environment; self.timeout = timeout; self.outputLimit = outputLimit
        self.isolatedProcessGroup = isolatedProcessGroup; self.stdoutOnly = stdoutOnly
    }
}

private final class ProcessControl: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var reason: ScriptStatus?
    private var completed = false
    private let group: Bool
    init(group: Bool) { self.group = group }

    func launch(_ child: Process) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard reason == nil else { return false }
        try child.run()
        process = child
        return true
    }

    func stop(_ status: ScriptStatus) {
        lock.lock(); defer { lock.unlock() }
        guard !completed, reason == nil else { return }
        reason = status
        guard let child = process else { return }
        signal(child, SIGTERM)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) { [self] in
            lock.lock(); defer { lock.unlock() }
            guard !completed else { return }
            signal(child, SIGKILL)
        }
    }

    private func signal(_ child: Process, _ value: Int32) {
        if group {
            // Also signal the child before setsid, if cancellation won the startup race.
            if kill(-child.processIdentifier, value) != 0, child.isRunning {
                _ = kill(child.processIdentifier, value)
            }
        } else if child.isRunning { _ = kill(child.processIdentifier, value) }
    }

    func finish(default status: ScriptStatus) -> ScriptStatus {
        lock.lock(); defer { lock.unlock() }
        // A descendant can close its output and outlive the direct child.
        // Clean the isolated group before suppressing the escalation timer.
        if group, let child = process { _ = kill(-child.processIdentifier, SIGKILL) }
        completed = true
        process = nil
        return reason ?? status
    }
}

public enum ScriptRunner {
    public static func run(_ request: ProcessRequest) async -> ScriptResult {
        let started = Date()
        let result = await runProcess(request)
        // Only the tool's file name, status and exit code are public; arguments and output stay out of the log.
        let tool = request.arguments.last(where: { $0.hasSuffix(".py") }).map { URL(fileURLWithPath: $0).lastPathComponent }
            ?? request.executable.lastPathComponent
        let seconds = Date().timeIntervalSince(started)
        if result.status == .succeeded {
            BKLog.process.info("\(tool, privacy: .public) succeeded in \(seconds, format: .fixed(precision: 1), privacy: .public) s")
        } else {
            BKLog.process.error("\(tool, privacy: .public) \(result.status.rawValue, privacy: .public), exit \(result.exitCode.map(String.init) ?? "none", privacy: .public), after \(seconds, format: .fixed(precision: 1), privacy: .public) s")
        }
        return result
    }

    private static func runProcess(_ request: ProcessRequest) async -> ScriptResult {
        let control = ProcessControl(group: request.isolatedProcessGroup)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let child = Process()
                    child.executableURL = request.executable
                    child.arguments = request.arguments
                    child.currentDirectoryURL = request.directory
                    child.environment = request.environment
                    child.standardInput = FileHandle.nullDevice
                    let pipe = Pipe()
                    child.standardOutput = pipe
                    // Structured workers reserve stdout for their response protocol.
                    child.standardError = request.stdoutOnly ? FileHandle.nullDevice : pipe
                    var data = Data()
                    var truncated = false
                    var timer: DispatchSourceTimer?
                    do {
                        guard request.timeout.isFinite, request.timeout > 0, request.outputLimit > 0 else {
                            throw NSError(domain: "BeanieKit", code: 1,
                                          userInfo: [NSLocalizedDescriptionKey: "Invalid process limits"])
                        }
                        guard try control.launch(child) else {
                            continuation.resume(returning: ScriptResult(status: control.finish(default: .cancelled),
                                                                         exitCode: nil, output: "Cancelled before launch", truncated: false))
                            return
                        }
                        // The parent must release its writer, or reads cannot finish after exit.
                        try pipe.fileHandleForWriting.close()
                        let deadline = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
                        deadline.schedule(deadline: .now() + request.timeout)
                        deadline.setEventHandler { control.stop(.timedOut) }
                        timer = deadline; deadline.resume()
                        while let block = try pipe.fileHandleForReading.read(upToCount: 8192), !block.isEmpty {
                            let remaining = max(0, request.outputLimit - data.count)
                            data.append(block.prefix(remaining))
                            if block.count > remaining { truncated = true }
                        }
                        child.waitUntilExit()
                        timer?.cancel()
                        try? pipe.fileHandleForReading.close()
                        continuation.resume(returning: ScriptResult(
                            status: control.finish(default: child.terminationStatus == 0 ? .succeeded : .failed),
                            exitCode: child.terminationStatus, output: String(decoding: data, as: UTF8.self), truncated: truncated))
                    } catch {
                        control.stop(.launchFailed)
                        timer?.cancel()
                        if child.isRunning { child.waitUntilExit() }
                        try? pipe.fileHandleForReading.close(); try? pipe.fileHandleForWriting.close()
                        continuation.resume(returning: ScriptResult(status: control.finish(default: .launchFailed),
                            exitCode: nil, output: "Could not execute command: \(error.localizedDescription)", truncated: false))
                    }
                }
            }
        } onCancel: { control.stop(.cancelled) }
    }
}
