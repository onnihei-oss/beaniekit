import Foundation
import BeanieKitCore

@main struct SeedGuardianCopies {
    static func main() async throws {
        guard CommandLine.arguments.count == 5 else { throw CocoaError(.fileReadInvalidFileName) }
        let root = URL(fileURLWithPath: CommandLine.arguments[1]), samples = URL(fileURLWithPath: CommandLine.arguments[2])
        let tests = URL(fileURLWithPath: CommandLine.arguments[3]); var text = try String(contentsOf: tests, encoding: .utf8)
        var receipt: [[String: String]] = []
        for (key, sourceName, targetName) in [("HEALTHY", "Capture samples", "Healthy copy target"), ("CHANGED", "Changed capture samples", "Changed copy target"), ("INTERRUPTED", "Capture samples", "Interrupted copy target")] {
            let source = samples.appendingPathComponent(sourceName), target = samples.appendingPathComponent(targetName)
            let request = try GuardianPlanScanner.request(root: root.path, source: source.path, kind: .captures, destination: target.path)
            let result = await ScriptRunner.run(request)
            let snapshot = try GuardianPlanScanner.decode(result, source: source.path, kind: .captures, destination: target.path)
            guard snapshot.candidateCount == 2 else { throw CocoaError(.fileReadCorruptFile) }
            let saved = try await RoundtableStore(root: root).saveArchivePlan(GuardianArchivePlan(snapshot: snapshot))
            let marker = "__GUARDIAN_COPY_\(key)_ID__"
            guard text.components(separatedBy: marker).count == 2 else { throw CocoaError(.fileReadCorruptFile) }
            text = text.replacingOccurrences(of: marker, with: saved.shortID)
            receipt.append(["case": key, "planID": saved.id.uuidString, "snapshotHash": saved.snapshotHash])
        }
        // Deliberate source mutation is staged before native launch; test runner stays read-only.
        let changed = samples.appendingPathComponent("Changed capture samples/session-old.mp4")
        let file = try FileHandle(forWritingTo: changed); try file.seekToEnd(); try file.write(contentsOf: Data("changed before approval".utf8)); try file.close()
        try text.write(to: tests, atomically: true, encoding: .utf8)
        try JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted,.sortedKeys]).write(to: URL(fileURLWithPath: CommandLine.arguments[4]), options: .atomic)
    }
}
