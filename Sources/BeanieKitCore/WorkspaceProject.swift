import Foundation

/// Owner-entered metadata, not permission to read a folder or start a model.
public struct WorkspaceProject: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let goal: String
    public let folder: String
    public init(id: UUID = UUID(), name: String, goal: String, folder: String) throws {
        self.id=id; self.name=name.trimmingCharacters(in:.whitespacesAndNewlines)
        self.goal=goal.trimmingCharacters(in:.whitespacesAndNewlines); self.folder=folder
        try validate()
    }
    public func validate() throws {
        guard SourcePatchContract.text(name,cap:96), !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              !name.contains("\n"), !name.contains("\r"), SourcePatchContract.text(goal,cap:1000),
              !goal.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              SourcePatchContract.text(folder,cap:4096), folder.hasPrefix("/"), !folder.contains("\n"), !folder.contains("\r"),
              !folder.contains("//"), !folder.split(separator:"/").contains(where: {$0 == "." || $0 == ".."}) else {
            throw SessionStoreError.invalid("Enter a project name (96 bytes), goal (1000 bytes) and one absolute selected folder. Nothing was registered.")
        }
    }
    public var profile: ProjectProfile {
        ProjectProfile(id:"project-"+id.uuidString.lowercased(),description:goal,reviewGate:"Review the proposed changes and the project's acceptance checks before applying anything.",skills:[],mcp:[],cli:[],displayTitle:name)
    }
    public var planningQuestion: String {
        "Project: \(name)\nOwner goal: \(goal)\n\nPlan one useful next step and an acceptance check. Separate facts from assumptions. The project folder is not shared or scanned. This context grants no tools or execution permission."
    }
    public var sourceTask: String {
        "Project: \(name)\nOwner goal: \(goal)\n\nDescribe one change to the separately selected file, including what should stay working."
    }
}

public struct WorkspaceProjectCatalog: Codable, Equatable, Sendable {
    public var version=1
    public var revision=0
    public var projects: [WorkspaceProject]=[]
    public var selectedID: UUID?
    public init() {}
    public var selected: WorkspaceProject? {projects.first {$0.id==selectedID}}
    /// Append-only order gives same-name projects a stable visible distinction.
    public func displayName(for project: WorkspaceProject) -> String {
        guard projects.filter({$0.name.caseInsensitiveCompare(project.name) == .orderedSame}).count>1,
              let index=projects.firstIndex(where:{$0.id==project.id}) else {return project.name}
        return project.name+" · Project "+String(index+1)
    }
    public func validate() throws {
        guard version==1, revision>=0, revision<Int.max, projects.count<=32,
              Set(projects.map(\.id)).count==projects.count,
              selectedID == nil || selected != nil else {throw SessionStoreError.invalid("Unsupported project registry. Existing projects were kept.")}
        for project in projects {try project.validate()}
    }
}
