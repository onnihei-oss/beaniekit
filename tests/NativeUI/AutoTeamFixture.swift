import Foundation
import BeanieKitCore

enum AutoTeamFixture {
    static var catalog: TeamCatalog {
        let models = (0..<3).map { TeamModel(provider: .codex, model: "gpt-fixture-\($0)", source: "IN-MEMORY UI FIXTURE; no account or model call") }
            + (0..<3).map { TeamModel(provider: .claude, model: "claude-sonnet-fixture-\($0)", source: "IN-MEMORY UI FIXTURE") }
            + (0..<2).map { TeamModel(provider: .ollama, model: "fixture:\($0)", source: "IN-MEMORY UI FIXTURE", digest: String(repeating: "a", count: 64), bytes: 20_000_000) }
        return TeamCatalog(models: models, note: "IN-MEMORY UI FIXTURE catalogue. No metadata network, providers, models or accounts are contacted.")
    }
}
struct AutoTeamFixtureClient: TeamTurnExecuting {
    func turn(plan: LivePlan, index: Int, model: TeamModel, prompt: String) async throws -> TeamTurnReply {
        guard plan.question.hasPrefix("AUTO TEAM UI FIXTURE:"), AutoTeamFixture.catalog.models.contains(model) else {
            throw SessionStoreError.invalid("Fixture refuses other questions/models; no provider fallback exists.")
        }
        if ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_TEAM_DELAY"] == "1" { try await Task.sleep(for: .seconds(1)) }
        if ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_TEAM_DELAY"] == "8" { try await Task.sleep(for: .seconds(8)) }
        if ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_CLAUDE_RESULT"] == "1", index == 1 {
            guard model.provider == .claude else { throw SessionStoreError.invalid("Claude result fixture requires the selected Claude provider.") }
            let payload:[String:Any] = ["errorCode":"quotaOrBilling", "private":"PRIVATE_ACCOUNT", "diagnostic":
                ["version":1,"phase":"reply","state":"failed","exitCode":1,"stdoutPresent":true,"stderrPresent":false,
                 "providerResult":["kind":"claudeResult","subtype":"success","isError":true,"apiErrorStatus":429,"numTurns":0,"terminalReason":"api_error","errorCount":1,"private":"PRIVATE_PROVIDER_TEXT"]]]
            throw SessionStoreError.invalid(SubscriptionFailureSummary.message(from: try JSONSerialization.data(withJSONObject:payload)))
        }
        if ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_TEAM_REJECT"] == "1", index == 1 {
            throw SessionStoreError.invalid("OFFLINE FIXTURE: selected provider rejected the request. Usage unknown; no retry or fallback.")
        }
        if let team = plan.team, team.discusses, index >= team.members.count {
            guard (0..<index).allSatisfy({ prompt.contains("AUTO TEAM UI FIXTURE ANSWER-\($0)") }) else {
                throw SessionStoreError.invalid("Fixture requires the actual preceding replies in every discussion/review prompt.")
            }
        }
        print("AUTO TEAM UI FIXTURE: fixed answer \(index); no model/network/process invoked")
        return TeamTurnReply(text: "AUTO TEAM UI FIXTURE ANSWER-\(index). Unverified planning fixture; no model was called.", reportedModel: model.model, tokens: 12, deadlineExceeded: ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_TEAM_LATE"] == "1")
    }
}
