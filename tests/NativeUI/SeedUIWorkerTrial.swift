import Foundation
import BeanieKitCore

@main struct SeedUIWorkerTrial {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 4 else { throw SessionStoreError.invalid("Exact generated workspace, model and existing executable required.") }
        let root = URL(fileURLWithPath: args[1])
        let value = ["promptSHA256": UIWorkerContract.hash(Data(UIWorkerContract.prompt(UIWorkerContract.brief).utf8)), "model": args[2], "executable": args[3]]
        let file = root.appendingPathComponent("ui-worker-trial-scope.json")
        guard !FileManager.default.fileExists(atPath: file.path) else { throw SessionStoreError.invalid("Scope already exists; no replacement.") }
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]).write(to: file, options: .withoutOverwriting)
    }
}
