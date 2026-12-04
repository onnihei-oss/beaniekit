import Foundation
import BeanieKitCore

enum MultiWorkFixture {
    static let catalog=TeamCatalog(models:[TeamModel(provider:.codex,model:"gpt-multi-ui-fixture",source:"Fixed offline client")],note:"Fixed multi-file UI fixture; no provider calls.")
}
struct MultiWorkFixtureClient:WorkGenerating {
    func generate(_ review:WorkRunReview,deadline:ExecutionDeadline) async throws -> TeamTurnReply {
        guard review.executable=="/usr/bin/false",review.attempt.model.model=="gpt-multi-ui-fixture",review.attempt.task.title=="MULTI WORK FIXTURE: coordinated helpers",
              review.attempt.task.outcome=="Coordinate both helper values",review.attempt.task.acceptance=="Compile the selected snapshot; runtime remains unchecked",
              review.attempt.files.map(\.path)==["First.swift","Second.swift",ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_MULTI_FLAT"]=="1" ? "Combined.swift":"Components/Combined.swift"],
              review.attempt.files[0].base=="func first() -> Int {1}\n",review.attempt.files[1].base=="func second() -> Int {1}\n",review.attempt.files[2].isNew else {throw SessionStoreError.invalid("Strict multi-file fixture refused different input; no fallback.")}
        if ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_MULTI_DELAY"]=="1" {try await Task.sleep(for:.seconds(20))}
        let files:[[String:Any]]=review.attempt.files.map {file in
            file.isNew ? ["id":file.id,"baseSHA256":file.hash,"content":"public func combined() -> Int {first() + second()}\n"] : ["id":file.id,"baseSHA256":file.hash,"edits":[["old":"1","new":"2"]]]
        }
        let raw=try JSONSerialization.data(withJSONObject:["version":1,"summary":"Coordinate both helpers and add their combined result","files":files])
        return TeamTurnReply(text:String(decoding:raw,as:UTF8.self),reportedModel:review.attempt.model.model,tokens:96)
    }
}
