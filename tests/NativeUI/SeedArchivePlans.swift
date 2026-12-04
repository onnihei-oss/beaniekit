import Foundation
import BeanieKitCore

@main struct SeedArchivePlans {
    static func main() async throws {
        guard CommandLine.arguments.count == 5 else { throw CocoaError(.fileReadInvalidFileName) }
        let root = URL(fileURLWithPath: CommandLine.arguments[1]), samples = URL(fileURLWithPath: CommandLine.arguments[2])
        let source = samples.appendingPathComponent("Changed capture samples"), target = samples.appendingPathComponent("Archive target")
        let request = try GuardianPlanScanner.request(root: root.path, source: source.path, kind: .captures, destination: target.path)
        let result = await ScriptRunner.run(request)
        let snapshot = try GuardianPlanScanner.decode(result, source: source.path, kind: .captures, destination: target.path)
        let plan = try GuardianArchivePlan(snapshot: snapshot)
        let saved = try await RoundtableStore(root: root).saveArchivePlan(plan)
        // Mutation is test setup only, before the native runner starts, in the generated sample tree.
        let file = source.appendingPathComponent("session-old.mp4")
        let handle = try FileHandle(forWritingTo: file); try handle.seekToEnd(); try handle.write(contentsOf: Data("changed fixture bytes".utf8)); try handle.close()
        let testFile = URL(fileURLWithPath: CommandLine.arguments[3])
        let sourceText = try String(contentsOf: testFile, encoding: .utf8)
        let marker = "__GUARDIAN_CHANGED_PLAN_ID__"
        guard sourceText.components(separatedBy: marker).count == 2 else { throw CocoaError(.fileReadCorruptFile) }
        try sourceText.replacingOccurrences(of: marker, with: saved.shortID).write(to: testFile, atomically: true, encoding: .utf8)
        let receipt = ["seededPlanID":saved.id.uuidString,"shortID":saved.shortID,"snapshotHash":saved.snapshotHash,"setup":"Saved metadata then changed one generated source before UI launch"]
        try JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted,.sortedKeys]).write(to: URL(fileURLWithPath: CommandLine.arguments[4]), options: .atomic)
    }
}
