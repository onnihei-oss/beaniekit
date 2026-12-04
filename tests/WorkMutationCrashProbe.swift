// Compiled only by fixture tests against the test-enabled Core module.
import Foundation
import Darwin
@testable import BeanieKitCore
@main struct WorkMutationCrashProbe {
    static func main() async throws {
        let args=CommandLine.arguments,root=URL(fileURLWithPath:args[1]).resolvingSymlinksInPath()
        guard root.lastPathComponent.hasPrefix("BeanieKit apply fixture "),root.path.hasPrefix(URL(fileURLWithPath:NSTemporaryDirectory()).resolvingSymlinksInPath().path+"/") else {fatalError("Only a generated fixture is permitted")}
        let project=try JSONDecoder().decode(WorkspaceProject.self,from:Data(contentsOf:root.appendingPathComponent("probe-project.json")))
        let event=args[4],driver=WorkMutationDriver(hook:{step in if step==event {_exit(77)}}),service=WorkMutationService(root:root,project:project,driver:driver)
        let access=try WorkProjectAccess(project:project,url:URL(fileURLWithPath:project.folder))
        let review=try await (args[2]=="apply" ? service.prepareApply(UUID(uuidString:args[3])!,access:access):service.prepareRollback(UUID(uuidString:args[3])!,access:access))
        _ = try await service.perform(review);throw SessionStoreError.invalid("Expected crash boundary was not reached")
    }
}
