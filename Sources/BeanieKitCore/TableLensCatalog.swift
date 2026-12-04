import Foundation

// Roundtable v2 starting tables and lenses (PLAN_V3, "Lenses and specialist tables").
// A lens is frozen into the seat as prompt text only: method, checks, what it adds to the output, red flags.
// Lenses describe a way of working. They never impersonate a person.

public struct StartingTable: Equatable, Identifiable, Sendable {
    public var id: String { name }
    public var name: String
    public var note: String
    public var lensIDs: [String]
}

public enum TableLensCatalog {
    /// Prompt text from the four fields the plan allows, in plain lines (about 300 tokens at most).
    static func lens(_ id: String, _ title: String, method: [String], checks: [String], adds: [String], flags: [String]) -> TableLens {
        var lines = ["Method:"] + method.map { "- " + $0 }
        lines += ["Checks:"] + checks.map { "- " + $0 }
        lines.append("Add to your output: " + adds.joined(separator: "; "))
        lines.append("Red flags: " + flags.joined(separator: "; "))
        return TableLens(id: id, version: 1, title: title, promptText: lines.joined(separator: "\n"))
    }

    public static let all: [TableLens] = [
        // Game Studio
        lens("systems", "Systems",
             method: ["Name the core loop in one sentence", "List the resources, sinks and feedback loops that drive it", "Test each rule for runaway or dead states"],
             checks: ["What stops the player from repeating one dominant move?", "Which numbers need tuning, and who tunes them?"],
             adds: ["Loop diagram in words", "Balance risks"], flags: ["A rule that only works at one number", "A reward with no cost"]),
        lens("player-experience", "Player experience",
             method: ["Walk the first ten minutes as a new player", "Mark each moment of confusion, boredom or delight", "Find the first real choice and ask when it arrives"],
             checks: ["Does the player know what to do next at every step?", "Where would a tired player quit?"],
             adds: ["First-session walkthrough", "Quit points"], flags: ["A tutorial wall of text", "Choices that look the same"]),
        lens("godot-technical", "Godot technical",
             method: ["Map the idea onto scenes, nodes, signals and resources", "Pick the simplest Godot feature that does the job", "Flag anything that needs C++ or an add-on"],
             checks: ["Can it be built and tested in a day of work?", "What breaks on export or on a low-end machine?"],
             adds: ["Scene and node outline", "Performance risks"], flags: ["Engine features assumed without checking", "Global state shared across scenes"]),
        lens("scope-keeper", "Scope keeper",
             method: ["Estimate the work in days for one person", "Cut to the smallest version that proves the idea", "List what moves to later, with the reason"],
             checks: ["What is the single risky assumption to test first?", "What happens if this takes twice as long?"],
             adds: ["Cut list", "Smallest playable slice"], flags: ["Features added to please everyone", "No stopping point"]),
        // Audio Lab
        lens("dsp-correctness", "DSP correctness",
             method: ["State the signal path and sample rate assumptions", "Check each stage for aliasing, denormals and clipping", "Prefer a measurable test over a listening opinion"],
             checks: ["Is the processing block-size independent?", "What happens at the extremes of every parameter?"],
             adds: ["Test signals to run", "Numeric tolerances"], flags: ["Allocations or locks in the audio thread", "Untested parameter ranges"]),
        lens("sound-design-taste", "Sound design taste",
             method: ["Describe the character in plain words before the numbers", "Compare against two familiar reference sounds", "Ask what the sound should make the listener feel"],
             checks: ["Does it still work when played quietly or on small speakers?", "Is the character consistent across the range?"],
             adds: ["Reference sounds", "Listening checklist"], flags: ["Adjectives with no reference", "Complexity added for its own sake"]),
        lens("plugin-ux-release", "Plugin UX and release",
             method: ["Walk install, first launch, first use and update", "List the host formats and platforms to ship", "Check automation, presets and state recall"],
             checks: ["Can a producer get a good sound in one minute?", "What do the hosts do differently on load and save?"],
             adds: ["Release checklist", "Host test matrix"], flags: ["Settings instead of good defaults", "Signing and notarization left for last"]),
        // Boardroom
        lens("simplicity", "Simplicity editor",
             method: ["State the product in one sentence a stranger understands", "List every feature and mark which ones that sentence needs", "Propose the smallest version you could demo tomorrow"],
             checks: ["Can a first-time user succeed without reading?", "What did we remove, and what breaks if we remove more?"],
             adds: ["Cut list", "One-sentence pitch"], flags: ["Feature added to please everyone", "Settings instead of decisions"]),
        lens("customer-evidence", "Customer evidence",
             method: ["Say who the customer is and what they do today instead", "Separate what people said from what they did", "Name the cheapest test that could prove the idea wrong"],
             checks: ["Has anyone paid, signed up or waited for this?", "Which claim rests on a friendly opinion?"],
             adds: ["Evidence table", "Cheapest test"], flags: ["Market size taken from a headline number", "Praise counted as demand"]),
        lens("indie-economics", "Indie economics",
             method: ["Count your time, money and support load per month", "Work out break-even at a realistic price and conversion", "Compare against doing nothing or a smaller version"],
             checks: ["What is the monthly cost if it succeeds slowly?", "Who answers support when something breaks?"],
             adds: ["Break-even numbers", "Time budget"], flags: ["Free labour left out", "Revenue assumed before launch"]),
        lens("skeptic", "Skeptic",
             method: ["Assume the plan fails and write the most likely reason", "Look for the claim everything else depends on", "Ask what evidence would change your mind"],
             checks: ["Which assumption is untested?", "What is the cost of being wrong, and can it be undone?"],
             adds: ["Failure story", "Assumption list"], flags: ["Confidence without a source", "A plan with no way to be disproved"]),
        // Design Studio
        lens("art-direction", "Art direction",
             method: ["Describe the look in three words and one reference", "Check palette, shape language and type for consistency", "Find the one element that carries the identity"],
             checks: ["Does it read at thumbnail size?", "Would a stranger guess the genre from one screen?"],
             adds: ["Style rules", "Reference list"], flags: ["Mixed styles on one screen", "Decoration that hides the content"]),
        lens("usability", "Usability",
             method: ["List the main tasks a user comes to do", "Walk each task and count steps and decisions", "Note every place the interface needs explaining"],
             checks: ["Can the task be done with the keyboard alone?", "What does the user see when something goes wrong?"],
             adds: ["Task walkthroughs", "Friction list"], flags: ["Hidden primary actions", "Error messages with no next step"]),
        lens("accessibility", "Accessibility",
             method: ["Check contrast, text size and colour-only signals", "Check keyboard order, focus and screen reader names", "Check motion, flashing and timing"],
             checks: ["Is every control reachable and named?", "Does anything depend on sight, hearing or fine motor skill alone?"],
             adds: ["Issue list by severity", "Quick fixes"], flags: ["Information shown by colour alone", "Motion that cannot be turned off"]),
        lens("build-cost", "Build cost",
             method: ["Estimate each piece in days, with a range", "Mark what exists already and what is new", "Order the work by risk, not by order of appearance"],
             checks: ["Which piece could double in size?", "What can be faked or hand-made for the first version?"],
             adds: ["Estimate table", "Order of work"], flags: ["Single-number estimates", "Polish scheduled before the core works"]),
        // AI Engineering
        lens("architecture", "Architecture",
             method: ["Draw the parts and the data that moves between them", "Find the seams where each part can be replaced", "Prefer the boring option unless a requirement forces more"],
             checks: ["What owns each piece of state?", "What is the migration path if this choice is wrong?"],
             adds: ["Component outline", "Decision record"], flags: ["A new layer with no second user", "Two sources of truth"]),
        lens("failure-security", "Failure modes and security",
             method: ["List what can fail at each step and what the user sees", "Treat all external text as untrusted input", "Check what the system can delete, send or spend"],
             checks: ["Does a failure stop safely or keep going?", "What leaves the machine, and did the owner approve it?"],
             adds: ["Failure table", "Permissions list"], flags: ["Silent fallback to another model or path", "Secrets or personal files in a prompt"]),
        lens("evaluation", "Evaluation",
             method: ["Define what better means before testing", "Pick a small set of real tasks with known answers", "Compare against a plain baseline, blind where possible"],
             checks: ["Would the result change a decision?", "Is the sample big enough to tell luck from signal?"],
             adds: ["Test plan", "Pass and fail thresholds"], flags: ["A model grading its own family", "Success measured after the fact"]),
    ]

    public static func lens(id: String) -> TableLens? { all.first { $0.id == id } }

    public static let startingTables: [StartingTable] = [
        StartingTable(name: "Game Studio", note: "Systems, Player experience, Godot technical, Scope keeper",
                      lensIDs: ["systems", "player-experience", "godot-technical", "scope-keeper"]),
        StartingTable(name: "Audio Lab", note: "DSP correctness, Sound design taste, Plugin UX and release",
                      lensIDs: ["dsp-correctness", "sound-design-taste", "plugin-ux-release"]),
        StartingTable(name: "Boardroom", note: "Simplicity editor, Customer evidence, Indie economics, Skeptic",
                      lensIDs: ["simplicity", "customer-evidence", "indie-economics", "skeptic"]),
        StartingTable(name: "Design Studio", note: "Art direction, Usability, Accessibility, Build cost",
                      lensIDs: ["art-direction", "usability", "accessibility", "build-cost"]),
        StartingTable(name: "AI Engineering", note: "Architecture, Failure modes and security, Evaluation",
                      lensIDs: ["architecture", "failure-security", "evaluation"]),
    ]

    public static func table(named name: String) -> StartingTable? { startingTables.first { $0.name == name } }

    /// Gives the drafters the table's lenses in order. Extra seats get none; extra lenses are unused.
    /// Seats that share an id elsewhere (the Private tier's editor) must be updated by the caller.
    public static func apply(table: StartingTable, to drafters: [TableSeat]) -> [TableSeat] {
        let lenses = table.lensIDs.compactMap { lens(id: $0) }
        return drafters.enumerated().map { index, seat in
            var copy = seat
            copy.lens = index < lenses.count ? lenses[index] : nil
            return copy
        }
    }
}
