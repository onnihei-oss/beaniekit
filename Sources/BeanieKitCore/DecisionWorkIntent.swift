import Foundation

/// One owner-edited local task creation. Origin stays local; no file/model authority.
public struct DecisionWorkIntent: Sendable {
    public let projectID:UUID
    public private(set) var task:ProjectWork
    public init(projectID:UUID,source:ProjectDecisionReference) throws {
        try source.validate();self.projectID=projectID
        var value=ProjectWork(profileID:"project-"+projectID.uuidString.lowercased())
        try value.setDraftSource(source);task=value
        guard try JSONEncoder().encode(value).count<=131072 else {throw SessionStoreError.invalid("The complete decision and its origin exceed the128KB task limit. Nothing was shortened or created; choose a smaller decision.")}
    }
    public func editing(title:String,outcome:String,acceptance:String)->Self {
        var result=self;result.task.title=title;result.task.outcome=outcome;result.task.acceptance=acceptance;return result
    }
    public func validate() throws {
        try task.validate()
        guard task.revision==0,task.scopeVersion==0,task.profileID=="project-"+projectID.uuidString.lowercased(),task.source != nil,
              task.notes.isEmpty,task.builds.isEmpty,task.assessments.isEmpty,task.createdAt==task.updatedAt else {throw SessionStoreError.invalid("A decision task must be an unchanged new-task identity with reviewed criteria and complete local origin.")}
    }
    public func hasSameOriginAndIdentity(as other:Self)->Bool {
        projectID==other.projectID && task.id==other.task.id && task.createdAt==other.task.createdAt && task.source==other.task.source
    }
    /// Only an exact initial creation can acknowledge an uncertain successful save.
    func matchesInitialSave(_ value:ProjectWork)->Bool {
        guard value.revision==1,value.scopeVersion==1 else {return false}
        var normalized=value;normalized.revision=0;normalized.scopeVersion=0;normalized.updatedAt=task.updatedAt
        return normalized==task
    }
}
public protocol DecisionWorkSaving:Sendable {
    func createDecisionWork(_ intent:DecisionWorkIntent) async throws -> ProjectWork
}
extension RoundtableStore:DecisionWorkSaving {
    public func createDecisionWork(_ intent:DecisionWorkIntent) async throws -> ProjectWork {
        try intent.validate();try Task.checkCancellation()
        guard projectID==intent.projectID else {throw SessionStoreError.invalid("The decision task belongs to a different project. No task was created.")}
        func existing() throws -> ProjectWork? {
            guard let value=try projectWork(intent.task.id) else {return nil}
            guard intent.matchesInitialSave(value) else {throw SessionStoreError.invalid("This task identity is occupied by a different or later-edited record. It was not overwritten; inspect saved work.")}
            return value
        }
        // Reconcile before reading current source: a committed historical origin
        // remains valid even if its source session has subsequently changed.
        if let saved=try existing() {return saved}
        do {return try await saveProjectWork(intent.task)}
        catch {
            let original=error
            if let saved=try existing() {return saved}
            throw original
        }
    }
}
