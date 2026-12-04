import Foundation
import BeanieKitCore

@main struct SeedGuardianRestores {
    @MainActor static func main() async throws {
        guard CommandLine.arguments.count == 5 else { throw CocoaError(.fileReadInvalidFileName) }
        let root = URL(fileURLWithPath: CommandLine.arguments[1]), samples = URL(fileURLWithPath: CommandLine.arguments[2])
        let testFile = URL(fileURLWithPath: CommandLine.arguments[3]); var text = try String(contentsOf: testFile, encoding: .utf8)
        let source = samples.appendingPathComponent("Capture samples"), store = RoundtableStore(root: root)
        var receipts: [[String:String]] = []
        for label in ["Healthy", "Damaged", "Interrupted"] {
            let target = samples.appendingPathComponent(label + " copy target")
            let scan = await ScriptRunner.run(try GuardianPlanScanner.request(root: root.path, source: source.path, kind: .captures, destination: target.path))
            let snapshot = try GuardianPlanScanner.decode(scan, source: source.path, kind: .captures, destination: target.path)
            guard snapshot.candidateCount == 2 else { throw CocoaError(.fileReadCorruptFile) }
            let plan = try await store.saveArchivePlan(GuardianArchivePlan(snapshot: snapshot))
            let library = GuardianPlanLibrary(root: root); await library.load(); library.open(plan.id)
            library.approveCopy(try library.copyReview()); await library.wait()
            guard let copy = library.copies.first(where: { $0.planID == plan.id }), copy.state == .verified else { throw CocoaError(.fileReadCorruptFile) }
            var receipt = ["case":label.uppercased(),"planID":plan.id.uuidString,"snapshotHash":plan.snapshotHash,"copyID":copy.id.uuidString,"copySpecHash":copy.specHash]
            if label == "Damaged" {
                library.recoveryTarget = samples.appendingPathComponent("Damaged recovery target").path
                library.prepareRestore(copyID: copy.id); await library.wait()
                guard let pending = library.restoreReview else { throw CocoaError(.fileReadCorruptFile) }
                var saved = try await store.saveGuardianRestore(pending)
                let result = await ScriptRunner.run(try GuardianRestoreWorker.request(root: root.path, job: saved, phase: "restore"))
                let reply = try GuardianRestoreWorker.reply(result, id: saved.id, phase: "restore", hash: saved.specHash)
                saved.evidence = reply.evidence ?? []; saved.state = .restored; saved = try await store.saveGuardianRestore(saved)
                // Generated partial-result setup only, before the read-only native runner launches.
                let file = try FileHandle(forWritingTo: URL(fileURLWithPath: saved.outputPath).appendingPathComponent("session-old.mp4"))
                try file.seekToEnd(); try file.write(contentsOf: Data("damaged recovery fixture".utf8)); try file.close()
                receipt["restoreID"] = saved.id.uuidString; receipt["restoreSpecHash"] = saved.specHash
            }
            let marker = "__GUARDIAN_RESTORE_\(label.uppercased())_ID__"
            guard text.components(separatedBy: marker).count == 2 else { throw CocoaError(.fileReadCorruptFile) }
            text = text.replacingOccurrences(of: marker, with: plan.shortID); receipts.append(receipt)
        }
        // All original contents remain, but their old path is unavailable before any native restore.
        try FileManager.default.moveItem(at: source, to: samples.appendingPathComponent("Unavailable originals"))
        try text.write(to: testFile, atomically: true, encoding: .utf8)
        try JSONSerialization.data(withJSONObject: receipts, options: [.prettyPrinted,.sortedKeys]).write(to: URL(fileURLWithPath: CommandLine.arguments[4]), options: .atomic)
    }
}
