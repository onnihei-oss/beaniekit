import Foundation
import BeanieKitCore

@main struct SeedGuardianFailures {
    @MainActor static func main() async throws {
        guard CommandLine.arguments.count==5 else { throw CocoaError(.fileReadInvalidFileName) }
        let root=URL(fileURLWithPath:CommandLine.arguments[1]),samples=URL(fileURLWithPath:CommandLine.arguments[2])
        let test=URL(fileURLWithPath:CommandLine.arguments[3]);var text=try String(contentsOf:test,encoding:.utf8)
        let store=RoundtableStore(root:root);var receipts:[[String:String]]=[]
        for (label,marker) in [("Healthy","HEALTHY"),("Disk full","DISKFULL"),("Interrupted","INTERRUPTED")] {
            let source=samples.appendingPathComponent(label+" capture samples"),target=samples.appendingPathComponent(label+" copy target")
            let result=await ScriptRunner.run(try GuardianPlanScanner.request(root:root.path,source:source.path,kind:.captures,destination:target.path))
            let snapshot=try GuardianPlanScanner.decode(result,source:source.path,kind:.captures,destination:target.path)
            guard snapshot.candidateCount==(label=="Healthy" ? 4 : 1) else { throw CocoaError(.fileReadCorruptFile) }
            let saved=try await store.saveArchivePlan(GuardianArchivePlan(snapshot:snapshot))
            var receipt=["case":marker,"planID":saved.id.uuidString,"snapshotHash":saved.snapshotHash]
            if label=="Interrupted" {
                let library=GuardianPlanLibrary(root:root);await library.load();library.open(saved.id);library.approveCopy(try library.copyReview());await library.wait()
                guard let copy=library.copies.first,copy.state == .verified else { throw CocoaError(.fileReadCorruptFile) }
                receipt["copyID"]=copy.id.uuidString;receipt["copySpecHash"]=copy.specHash
            }
            let needle="__GUARDIAN_FAILURE_\(marker)_ID__";guard text.components(separatedBy:needle).count==2 else { throw CocoaError(.fileReadCorruptFile) }
            text=text.replacingOccurrences(of:needle,with:saved.shortID);receipts.append(receipt)
        }
        try text.write(to:test,atomically:true,encoding:.utf8)
        try JSONSerialization.data(withJSONObject:receipts,options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:CommandLine.arguments[4]),options:.atomic)
    }
}
