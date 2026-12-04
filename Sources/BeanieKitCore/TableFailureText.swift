import Foundation

/// What the owner reads when a call, a pause or a run fails: one plain sentence (what happened), one action (what to do),
/// and the technical text for a "Details" disclosure and the receipt.
public struct TableFailureText: Equatable, Sendable {
    public let sentence: String
    public let action: String
    public let details: String

    public init(sentence: String, action: String, details: String) {
        self.sentence = sentence; self.action = action; self.details = details
    }

    /// Every failure code the table can show with its own wording. Anything else gets the generic text.
    public static let knownCodes: Set<String> = [
        "authenticationRejected", "accessRejected", "quotaOrBilling", "rateLimited", "modelUnavailable", "localUnavailable",
        "promptTooLarge", "timedOut", "outputLimit", "invalidReply", "emptyReply", "requestRejected", "configurationRejected",
        "modelMismatch", "toolBoundary", "providerRefusal", "turnLimit", "providerBudget", "providerRejected", "usageUnknown",
        "notApproved", "unexpected",
    ]

    public static func provider(forModel model: String) -> TableProvider {
        if model.hasPrefix("claude-") { return .claude }
        if model.hasPrefix("gpt-") { return .codex }
        if model.contains("/") { return .openrouter }
        return .ollama
    }

    static func providerName(_ provider: TableProvider) -> String {
        switch provider { case .claude: return "Claude"; case .codex: return "ChatGPT"; case .openrouter: return "OpenRouter"; case .ollama: return "Ollama" }
    }

    public static func dateText(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = locale; f.timeZone = timeZone
        f.setLocalizedDateFormatFromTemplate("dMMMHHmm")
        return f.string(from: date)
    }

    /// `inPause` is true for the pause sheet (keys: "Wait and try again", "Continue without this seat", "Swap") and false for a
    /// run that stopped (the one key is "Resume run"; there is no swap there, so the text offers a new table instead).
    /// Which key, if any, the owner has in front of them for retrying the failed call.
    public enum NextKey: Equatable, Sendable {
        /// Inside the pause sheet: "Wait and try again", "Continue without this seat", "Swap".
        case waitAndTryAgain
        /// A paused run that has a pause: its one key is "Pause options…", which opens the sheet.
        case pauseOptions
        /// A stopped run: its one key is "Resume run".
        case resumeRun
        /// A finished or cancelled run, or an older run: no key to press; a new run is the only way on.
        case none
    }

    public static func forCall(code: String, provider: TableProvider, model: String, details: String, resetsAt: Date?,
                               inPause: Bool = true, next: NextKey? = nil) -> TableFailureText {
        let next = next ?? (inPause ? .waitAndTryAgain : .resumeRun)
        let inPause = next == .waitAndTryAgain || next == .pauseOptions
        let name = TableNames.display(model)
        let who = providerName(provider)
        let swap = inPause ? "swap this seat" : "start a new table with another model"
        let again: String, Again: String
        switch next {
        case .waitAndTryAgain: (again, Again) = ("press Wait and try again", "Press Wait and try again")
        case .pauseOptions: (again, Again) = ("open Pause options and press Wait and try again", "Open Pause options and press Wait and try again")
        case .resumeRun: (again, Again) = ("press Resume run", "Press Resume run")
        case .none: (again, Again) = ("start a new run", "Start a new run")
        }
        let (sentence, action): (String, String)
        switch code {
        case "authenticationRejected":
            switch provider {
            case .claude: (sentence, action) = ("Claude is not signed in.", "Sign in again: run `claude auth login` in Terminal, then \(again).")
            case .codex: (sentence, action) = ("Codex is not signed in.", "Sign in again: run `codex login` in Terminal, then \(again).")
            case .openrouter: (sentence, action) = ("OpenRouter did not accept the saved key.", "Choose Connect OpenRouter, save the key again, then \(again).")
            case .ollama: (sentence, action) = ("The local service did not accept the request.", "Check that Ollama is running, then \(again).")
            }
        case "accessRejected":
            switch provider {
            case .openrouter: (sentence, action) = ("OpenRouter refused access for \(name).", "Check the key and its limits on openrouter.ai, then \(again).")
            case .claude: (sentence, action) = ("\(who) refused access for \(name).", "Check that your plan includes this model. If you are signed out, run `claude auth login` in Terminal, then \(again).")
            case .codex: (sentence, action) = ("\(who) refused access for \(name).", "Check that your plan includes this model. If you are signed out, run `codex login` in Terminal, then \(again).")
            case .ollama: (sentence, action) = ("\(who) refused access for \(name).", "Check that Ollama is running, then \(again).")
            }
        case "quotaOrBilling":
            switch provider {
            case .openrouter:
                (sentence, action) = ("Your OpenRouter credit has run out.", "Add credit on openrouter.ai, then \(again).")
            case .ollama:
                (sentence, action) = ("\(name) ran out of room to work.", "Free some memory, then \(again), or \(swap).")
            default:
                let limit = provider == .codex ? "ChatGPT's usage limit is reached" : "Your Claude usage limit is reached"
                if inPause {
                    if let resetsAt {
                        (sentence, action) = (limit + " until " + dateText(resetsAt) + ".", "Wait until then, continue without this seat, or swap it.")
                    } else {
                        (sentence, action) = (limit + ".", "Wait for it to reset, continue without this seat, or swap it.")
                    }
                } else {
                    if let resetsAt {
                        (sentence, action) = (limit + " until " + dateText(resetsAt) + ".", "Wait until then and \(again), or start a new table with another model.")
                    } else {
                        (sentence, action) = (limit + ".", "Wait for it to reset and \(again), or start a new table with another model.")
                    }
                }
            }
        case "rateLimited":
            (sentence, action) = ("\(who) is limiting how fast \(name) can be called.", "Wait a minute and \(again), or \(swap).")
        case "modelUnavailable":
            (sentence, action) = ("\(name) is not available from \(who) right now.", "\(Again) to try again, or \(swap).")
        case "localUnavailable":
            (sentence, action) = ("\(name) cannot run on this Mac right now.", "Make sure Ollama is running and the model is installed, then \(again). You can also \(swap).")
        case "promptTooLarge":
            (sentence, action) = ("The brief and drafts are too long for \(name).", "Shorten the brief, or pick a model with a larger window.")
        case "timedOut":
            (sentence, action) = ("\(name) took longer than the per-call limit.", "\(Again) to try again, or \(swap) for a faster model.")
        case "outputLimit":
            (sentence, action) = ("\(name) wrote a longer reply than the table allows.", "\(Again) to try again, or \(swap).")
        case "invalidReply":
            (sentence, action) = ("\(name) sent a reply the table could not read.", "\(Again) to try again. If it keeps happening, \(swap).")
        case "emptyReply":
            (sentence, action) = ("\(name) sent an empty reply.", "\(Again) to try again. If it keeps happening, \(swap).")
        case "requestRejected":
            (sentence, action) = ("\(who) rejected the request for \(name).", "Finished work is kept. \(Again) to try again from where it stopped, or start a new table.")
        case "configurationRejected":
            (sentence, action) = ("The \(who) command line tool rejected its settings.", "Update the tool on this Mac, then \(again). Finished work is kept.")
        case "modelMismatch":
            (sentence, action) = ("\(who) answered with a different model than \(name).", "Nothing was substituted. \(Again) to try again, or \(swap).")
        case "toolBoundary":
            (sentence, action) = ("\(name) tried to use a tool, which the table does not allow.", "\(Again) to try again, or \(swap).")
        case "providerRefusal":
            (sentence, action) = ("\(name) declined to answer.", "Rephrase the brief, or \(swap) for another model.")
        case "turnLimit":
            (sentence, action) = ("\(name) ran out of steps before it finished.", "\(Again) to try again, or \(swap).")
        case "providerBudget":
            (sentence, action) = ("\(name) reached its own spending limit before it finished.", "\(Again) to try again, or \(swap).")
        case "providerRejected":
            (sentence, action) = ("\(who) could not complete the call for \(name).", "\(Again) to try again, or \(swap).")
        case "usageUnknown":
            (sentence, action) = ("\(who) did not report how much \(name) used.", "The run stopped to stay within its caps. Check the receipt, then start a new run.")
        case "notApproved":
            (sentence, action) = ("No run was approved, so no model was called.", "Press Convene and approve the plan.")
        case "unexpected":
            (sentence, action) = ("The table made a call it did not plan.", "Nothing was lost. Start the run again.")
        default:
            (sentence, action) = ("\(name) could not finish this step.", "\(Again) to try again, or \(swap).")
        }
        let trimmed = details.trimmingCharacters(in: .whitespacesAndNewlines)
        return TableFailureText(sentence: sentence, action: action, details: trimmed.isEmpty ? code : "\(code): \(trimmed)")
    }

    /// A message the controller shows as `error`. Text before the first ": " is the sentence; the tail is technical.
    public static func forMessage(_ message: String) -> TableFailureText {
        var head = message, tail = message
        if let r = message.range(of: ": ") {
            head = String(message[..<r.lowerBound]); tail = String(message[r.upperBound...])
        }
        let lower = message.lowercased()
        let action: String
        if lower.contains("stored run") && lower.contains("could not be read") { action = "Start a new session. The runs that could not be read are kept, not deleted." }
        else if lower.contains("openrouter") { action = "Choose Connect OpenRouter, save the key again, then try again." }
        else if lower.contains("registry") { action = "Restart BeanieKit. If it happens again, check that the BeanieKit folder in Application Support can be written." }
        else if lower.contains("saved") || lower.contains("could not be read") { action = "Check that there is free disk space and the folder can be written, then try again." }
        else if lower.contains("locked") { action = "Choose a model that runs on this Mac, or open a project that is not private." }
        else { action = "Check the details below, then try again." }
        let sentence = head.hasSuffix(".") ? head : head + "."
        return TableFailureText(sentence: sentence, action: action, details: tail)
    }

    public static func forPause(_ pause: TablePause) -> TableFailureText {
        forCall(code: pause.code, provider: provider(forModel: pause.model), model: pause.model, details: pause.message, resetsAt: pause.resetsAt)
    }

    /// One sentence for a run that was cut off. Its last call may already have been billed, so the owner can check before resuming.
    public static let interruptedSentence = "The run was interrupted when the app closed. Its last call may already have been billed (subscription usage or OpenRouter cost)."

    /// The run-level failure, or nil when the run has no error and no pause. Chosen by the kind of stop, not by
    /// copying the engine's text, which stays in `details`.
    /// `resumable` is false when the run shown is an older run of its session: its Resume key is disabled, so the
    /// text must not tell the owner to press it.
    public static func forRun(_ run: TableRun, resumable: Bool) -> TableFailureText? {
        guard let text = forRun(run) else { return nil }
        guard !resumable, text.action.contains("Resume run") else { return text }
        return TableFailureText(sentence: text.sentence, action: "Open the newest run to resume.", details: text.details)
    }

    public static func forRun(_ run: TableRun) -> TableFailureText? {
        if let pause = run.pause, run.state == .paused { return forPause(pause) }
        // A run saved as `running` with nobody driving it was interrupted (see `TableRun.shownState`). It has no error text.
        if run.state == .running, run.error?.isEmpty ?? true {
            return TableFailureText(sentence: interruptedSentence, action: "Press Resume run to carry on from the saved part.", details: "")
        }
        guard let message = run.error, !message.isEmpty else { return nil }
        func make(_ sentence: String, _ action: String) -> TableFailureText {
            TableFailureText(sentence: sentence, action: action, details: message)
        }
        if message == TableEngine.ownerPauseMessage {
            return make("You paused the table. Every finished call is kept.", "Press Resume run to carry on from where it stopped.")
        }
        if let match = message.range(of: #"^(\w+) reply from (.+) was not valid after one repair"#, options: .regularExpression) {
            let parts = message[match].components(separatedBy: " reply from ")
            let stage = parts[0].lowercased()
            let model = parts.count > 1 ? parts[1].replacingOccurrences(of: " was not valid after one repair", with: "") : ""
            return make("\(TableNames.display(model)) sent a \(stage) reply the table could not read, even after one retry.",
                        "Start the run again, or swap that seat for another model.")
        }
        if let match = message.range(of: #"^(\w+) call to (\S+) failed \((\w+)\)"#, options: .regularExpression) {
            let words = message[match].split(separator: " ")
            let model = String(words[3])
            let code = String(words[5]).trimmingCharacters(in: CharacterSet(charactersIn: "()"))
            var text = forCall(code: code, provider: provider(forModel: model), model: model, details: message, resetsAt: nil, inPause: false)
            text = TableFailureText(sentence: text.sentence, action: text.action, details: message)
            return text
        }
        if message.contains("refused (noPrice)") {
            return make("OpenRouter has no price for one of the models, so its cost cannot be limited.", "Swap that seat for another model, then run again.")
        }
        if message.hasPrefix("Call limit of") {
            return make("The run stopped at its call limit.", "Finished stages are kept. Press Resume run to carry on, or start a smaller table.")
        }
        if message.hasPrefix("Token stop") {
            return make("The run stopped at its token limit.", "Finished stages are kept. Press Resume run to carry on, or start a smaller table.")
        }
        if message.hasPrefix("Cost cap") {
            return make("The run stopped before it would pass its cost cap.", "Pick a cheaper table or raise the cap, then run again.")
        }
        if message.hasPrefix(TableEngine.timeNote) || message.hasPrefix("Time limit") {
            return make("The run reached its time limit.", "Finished stages are kept. Press Resume run to carry on, or start a smaller table.")
        }
        if message.hasPrefix("Call index limit") {
            return make("The run stopped at its call limit.", "Start a smaller table.")
        }
        if message.hasPrefix("A provider reply reported no token usage") {
            return make("A provider did not report how much it used, so the run stopped.", "Check the receipt, then start a new run.")
        }
        if message.hasPrefix(TableEngine.saveFailureMessage), message.contains("fifty table runs") {
            return make("This session already holds 50 runs, so this one could not be saved and stopped.", "Start a new session for new runs. Your saved runs are kept.")
        }
        if message.hasPrefix(TableEngine.saveFailureMessage), message.contains("1 MB") {
            return make("The run record grew too large to save, so it stopped.", "Start a smaller table or a shorter brief. Earlier saved runs are kept.")
        }
        if message.hasPrefix(TableEngine.saveFailureMessage) {
            return make("The run could not be saved, so it stopped.", "Check that there is free disk space and the project folder is writable, then run again.")
        }
        if message.hasPrefix("The stored run") {
            let text = forMessage(message)
            return make(text.sentence, text.action)
        }
        if message.hasPrefix("Cancelled") { return make("You cancelled the run.", "Start it again when you are ready.") }
        if message == "Stopped." { return make("The run was stopped.", "Start it again when you are ready.") }
        if message.hasPrefix("Interrupted") { return make(interruptedSentence, "Press Resume run to carry on from the saved part.") }
        if message.hasPrefix("No eligible editor") {
            return make("No editor from a different model family is available.", "Seat a model from another family as editor, then run again.")
        }
        if message.contains("cannot continue without") {
            return make("The table cannot go on without that seat.", "No other seat can take its place. Nothing was changed. Wait, or swap the seat instead.")
        }
        if message.contains("prompt is") && message.contains("No call was made") {
            return make("The prompt is too large to send.", "Shorten the brief, then run again.")
        }
        if message.hasPrefix("another table run is active") {
            return make("Another table run is still going.", "Wait for it to finish or cancel it, then run again.")
        }
        return make("The run stopped before it finished.", "Open Details to see why. Finished stages are kept; start the run again when ready.")
    }
}
