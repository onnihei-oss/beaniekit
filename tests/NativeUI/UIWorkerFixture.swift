import Foundation
import BeanieKitCore

enum UIWorkerFixture {
    static let model = TeamModel(provider: .codex, model: "gpt-worker-fixture", source: "FIXED UI WORKER FIXTURE; no model/account/network call")
    static let catalog = TeamCatalog(models: [model], note: "Fixed implementation fixture. No models or accounts are contacted.")
}
struct UIWorkerFixtureClient: UIWorkerGenerating {
    func generate(_ review: UIWorkerReview) async throws -> TeamTurnReply {
        guard review.prompt == UIWorkerContract.prompt(UIWorkerContract.brief), review.job.model == UIWorkerFixture.model else { throw SessionStoreError.invalid("Fixture refuses other inputs. No provider fallback exists.") }
        // Test-only delay/fault after the exact approved fixture input has passed the guard.
        // No transport, CLI or provider fallback exists in this client.
        if let value = ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_DELAY"], let seconds = Int(value), (1...12).contains(seconds) {
            try await Task.sleep(for: .seconds(seconds))
        }
        if ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_FAILURE"] == "1" { throw SessionStoreError.invalid("Injected fixed-client failure. No model was called.") }
        let style = UIWorkerStyle(headline: "Room for good ideas.", subtitle: "Your creative workshop, with Butler close at hand.", layout: "split", density: "compact", accent: "teal", butlerSize: 72)
        print("UI WORKER FIXTURE: one fixed design reply, no model/process/network call")
        return TeamTurnReply(text: String(decoding: try JSONEncoder().encode(style), as: UTF8.self), reportedModel: "gpt-worker-fixture", tokens: 42)
    }
}
