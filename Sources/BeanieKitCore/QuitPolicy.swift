import Foundation

/// What the owner picked in "Save changes to the Roundtable session before quitting?".
public enum QuitSaveChoice: Equatable, Sendable { case save, dontSave, cancel }

/// What the quit does next, once the unsaved-edits question has been looked at.
public enum QuitSaveStep: Equatable, Sendable {
    /// Nothing to ask, or already answered in this quit attempt: carry on quitting.
    case proceed
    /// Ask the owner (the app shows the alert).
    case ask
}

/// Pure decision logic for quitting with unsaved Roundtable session edits. The NSAlert stays in the app.
public enum RoundtableQuitPolicy {
    /// Ask only when some Roundtable session is dirty and this quit attempt has not been answered yet.
    public static func step(hasUnsavedEdits: Bool, alreadyAnswered: Bool) -> QuitSaveStep {
        hasUnsavedEdits && !alreadyAnswered ? .ask : .proceed
    }

    /// Whether the quit goes on after the owner's choice. `saved` is the result of saving every dirty
    /// library (only read for `.save`); a failed save cancels the quit.
    public static func continuesQuit(after choice: QuitSaveChoice, saved: Bool) -> Bool {
        switch choice {
        case .save: return saved
        case .dontSave: return true
        case .cancel: return false
        }
    }
}
