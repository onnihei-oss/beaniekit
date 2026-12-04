import Foundation
import BeanieKitCore
@main struct SeedSessions {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let original = URL(fileURLWithPath: CommandLine.arguments[2])
        var completed = try JSONDecoder().decode(LiveRunResult.self, from: Data(contentsOf: original))
        var session = RoundtableSession()
        session.title = "UI fixture — saved real council"
        session.prompt = completed.question
        session.objective = "plan"
        completed.sessionID = session.id
        var value = try JSONSerialization.jsonObject(with: JSONEncoder().encode(session)) as! [String: Any]
        value["liveRuns"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode([completed]))
        session = try JSONDecoder().decode(RoundtableSession.self, from: JSONSerialization.data(withJSONObject: value))
        _ = try await RoundtableStore(root: root).save(session)
        session.id = UUID()
        session.title = "UI fixture — decisions and export"
        session.notes = "LOCAL_PRIVATE_NOTES_SENTINEL"
        let decision = try RoundtableDecision(session: session, sourceRunID: completed.runID,
            choice: "Keep BeanieKit planning local.", rationale: "A small verified milestone.",
            dissent: "Streaming remains open.", nextSteps: "Review a Markdown export.")
        value = try JSONSerialization.jsonObject(with: JSONEncoder().encode(session)) as! [String: Any]
        value["decisions"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode([decision]))
        session = try JSONDecoder().decode(RoundtableSession.self, from: JSONSerialization.data(withJSONObject: value))
        _ = try await RoundtableStore(root: root).save(session)
        let store = RoundtableStore(root: root)
        var comparisonSession = RoundtableSession()
        comparisonSession.title = "UI fixture — comparison"
        comparisonSession.prompt = "A current draft question; compare the original saved run questions."
        var long = completed
        long.runID = UUID(); long.sessionID = comparisonSession.id
        long.question = "LOCAL COMPARISON FIXTURE — long saved replies"
        long.state = "failed"; long.turns = Array(long.turns.prefix(2)); long.callsStarted = 2
        long.reportedTokens = 0; long.usageUnknown = true
        long.turns[0].response = "LOCAL LONG PRODUCT START\n" + String(repeating: "Local product planning line.\n", count: 300) + "LOCAL LONG PRODUCT END"
        long.turns[1].response = "LOCAL LONG ENGINEERING START\n" + String(repeating: "Local engineering planning line.\n", count: 300) + "LOCAL LONG ENGINEERING END"
        for index in long.turns.indices { long.turns[index].tokens = nil; long.turns[index].model = "local fixture; no model call" }
        long.turns[1].state = "failed"; long.turns[1].error = "LOCAL FIXTURE interrupted"
        var missing = long
        missing.runID = UUID(); missing.question = "LOCAL COMPARISON FIXTURE — only one saved proposal"
        missing.turns = Array(long.turns.prefix(1)); missing.callsStarted = 1
        value = try JSONSerialization.jsonObject(with: JSONEncoder().encode(comparisonSession)) as! [String: Any]
        value["liveRuns"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode([completed, long, missing]))
        comparisonSession = try JSONDecoder().decode(RoundtableSession.self, from: JSONSerialization.data(withJSONObject: value))
        _ = try await store.save(comparisonSession)
        var localSession = RoundtableSession()
        localSession.title = "UI fixture — local history"
        localSession.prompt = "Current draft question differs from the saved local question."
        let records: [[String: Any]] = (0..<2).map { index in
            ["id": UUID().uuidString, "sourceSessionID": localSession.id.uuidString,
             "question": "LOCAL SAVED HISTORY FIXTURE: original question.",
             "brief": index == 0 ? "" : "LOCAL SAVED BRIEF: preserve original context.",
             "modelName": "fixture:small", "modelDigest": String(repeating: "a", count: 64), "modelBytes": 20_000_000,
             "maxOutputTokens": 256, "contextTokens": 2048, "timeoutSeconds": 60, "completedAt": index,
             "reply": ["text": index == 0 ? "LOCAL SAVED COMPLETE REPLY; no model call." : "LOCAL SAVED CAPPED REPLY\n" + String(repeating: "Local fixture planning line.\n", count: 70) + "LOCAL SAVED REPLY END",
                       "model": "fixture:small", "elapsedSeconds": 1.25, "outputLimitReached": index != 0] as [String: Any]]
        }
        value = try JSONSerialization.jsonObject(with: JSONEncoder().encode(localSession)) as! [String: Any]
        value["localReplies"] = records
        localSession = try JSONDecoder().decode(RoundtableSession.self, from: JSONSerialization.data(withJSONObject: value))
        _ = try await store.save(localSession)
        var teamSession = RoundtableSession()
        teamSession.title = "UI fixture — saved auto team"
        teamSession.prompt = "AUTO TEAM SAVED UI FIXTURE: original planning question."
        let teamModels = (0..<2).map { TeamModel(provider: .codex, model: "gpt-fixture-\($0)", source: "SAVED IN-MEMORY UI FIXTURE; no model call") }
        var setup = try TeamConfiguration.auto(providers: [.codex], catalog: teamModels, size: 2)
        setup.members[0].focus = "Sound design alternatives"
        setup.members[1].focus = "Visual composition alternatives"
        value = try JSONSerialization.jsonObject(with: JSONEncoder().encode(teamSession)) as! [String: Any]
        value["teamConfiguration"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(setup))
        teamSession = try JSONDecoder().decode(RoundtableSession.self, from: JSONSerialization.data(withJSONObject: value))
        let teamPlan = try LivePlan(session: teamSession, claude: "/usr/bin/false", codex: "/usr/bin/false", limits: LiveLimits(), team: setup)
        var teamRun = LiveRunResult(plan: teamPlan)
        let teamTurns: [[String: Any]] = (0..<setup.callCount).map { index in
            ["provider": "codex", "role": setup.role(at: index), "state": "succeeded",
             "response": "AUTO TEAM SAVED FIXTURE ANSWER-\(index). No model called.",
             "tokens": 12, "warnings": [], "requestedModel": setup.member(at: index).model.model]
        }
        teamRun.turns = try JSONDecoder().decode([LiveTurn].self, from: JSONSerialization.data(withJSONObject: teamTurns))
        teamRun.state = "complete"; teamRun.callsStarted = setup.callCount; teamRun.reportedTokens = 48; teamRun.elapsedSeconds = 0.2
        value["liveRuns"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode([teamRun]))
        teamSession = try JSONDecoder().decode(RoundtableSession.self, from: JSONSerialization.data(withJSONObject: value))
        _ = try await store.save(teamSession)
        for (title, prompt) in [
            ("UI fixture — approval cancelled", "LOCAL UI TEST — no provider calls. " + String(repeating: "Preserve this exact planning question. ", count: 100)),
            ("UI fixture — blocked auth", "LOCAL UI TEST: fail authentication before any model call."),
            ("UI fixture — editor focus", "Edit this local fixture question."),
            ("UI fixture — local brief", "Which missing Roundtable feature should we build next?"),
            ("UI fixture — local reply save", "LOCAL HISTORY UI FIXTURE: what should BeanieKit build next?"),
            ("UI fixture — auto team", "AUTO TEAM UI FIXTURE: what should BeanieKit build next?"),
            ("UI fixture — local auto team", "AUTO TEAM UI FIXTURE: what should BeanieKit build next?"),
            ("UI fixture — decision capture", "What should BeanieKit build after local decisions?"),
            ("UI fixture — cancel and quit", "LOCAL_UI_CANCEL_FIXTURE: pause locally before authentication; no provider calls.")
        ] {
            var draft = RoundtableSession(); draft.title = title; draft.prompt = prompt
            _ = try await store.save(draft)
        }
        print("Seeded prior council copies and explicitly labelled local comparison fixtures; no provider calls.")
    }
}
