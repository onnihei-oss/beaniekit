import Foundation
import BeanieKitCore

/// Compiled only into the separate UI fixture executable. Never uses URLSession or providers.
struct LocalHistoryFixtureTransport: LocalAITransport {
    func send(_ route: LocalRoute, body: Data?, timeout: TimeInterval) async throws -> Data {
        let value: [String: Any]
        switch route {
        case .tags:
            value = ["models": [["name": "fixture:small", "size": 20_000_000, "digest": String(repeating: "a", count: 64), "details": ["format": "gguf"]]]]
        case .loaded, .studio: value = ["models": []]
        case .status: value = ["cloud": ["disabled": true]]
        case .show: value = ["details": ["format": "gguf"], "model_info": ["general.architecture": "fixture"], "capabilities": ["completion"]]
        case .chat:
            guard let body, let object = try JSONSerialization.jsonObject(with: body) as? [String: Any],
                  object["model"] as? String == "fixture:small",
                  let messages = object["messages"] as? [[String: String]],
                  messages.last?["content"] == "LOCAL HISTORY UI FIXTURE: what should BeanieKit build next?" else {
                throw LocalAIError.blocked("This test-only transport accepts only the labelled fixture question.")
            }
            if ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_LOCAL_DELAY"] == "6" { try await Task.sleep(for: .seconds(6)) }
            value = ["model": "fixture:small", "done": true,
                     "message": ["content": "LOCAL HISTORY UI FIXTURE REPLY: save an explicitly reviewed planning record. No model was called."],
                     "prompt_eval_count": 33, "eval_count": ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_LOCAL_CAP"] == "1" ? 256 : 17]
            print("LOCAL HISTORY FIXTURE: returned fixed in-memory reply; no networking or model call")
        }
        return try JSONSerialization.data(withJSONObject: value)
    }
}
