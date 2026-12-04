import Foundation

/// Declared project preferences, never installation/readiness or permission.
public struct ProjectProfile:Equatable,Identifiable,Sendable {
    public let id:String,description:String,reviewGate:String
    public let skills:[String],mcp:[String],cli:[String]
    public let displayTitle:String?
    public init(id:String,description:String,reviewGate:String,skills:[String],mcp:[String],cli:[String],displayTitle:String?=nil) {
        self.id=id;self.description=description;self.reviewGate=reviewGate;self.skills=skills;self.mcp=mcp;self.cli=cli;self.displayTitle=displayTitle
    }
    public var title:String {
        if let displayTitle {return displayTitle}
        return titleFromID
    }
    private var titleFromID:String {
        switch id {case "beaniekit":"BeanieKit";case "game-prototype":"A game prototype";case "publish-mode":"Publish Mode";case "web-studio":"Web Studio";default:id.replacingOccurrences(of:"-",with:" ").capitalized}
    }
}
public enum ProjectProfiles {
    private struct Document:Decodable {
        let schema_version:Int
        let profiles:[String:Entry]
    }
    private struct Entry:Decodable {
        let description:String,review_gate:String
        let skills:[String],mcp:[String],cli:[String]
    }
    public static func decode(_ data:Data)throws->[ProjectProfile] {
        guard data.count<=65_536 else {throw WorkspaceError.invalid("Project profiles exceed the local size limit.")}
        let value=try JSONDecoder().decode(Document.self,from:data)
        guard value.schema_version==1,!value.profiles.isEmpty,value.profiles.count<=32 else {throw WorkspaceError.invalid("Unsupported project profile catalogue.")}
        return try value.profiles.map { id,entry in
            let lists=[entry.skills,entry.mcp,entry.cli]
            guard id.range(of:"^[a-z][a-z0-9-]{0,63}$",options:.regularExpression) != nil,
                  !entry.description.isEmpty,entry.description.utf8.count<=1024,
                  !entry.review_gate.isEmpty,entry.review_gate.utf8.count<=1024,
                  lists.allSatisfy({$0.count<=32 && $0.allSatisfy({!$0.isEmpty && $0.utf8.count<=128 && !$0.contains("\n")})}) else {throw WorkspaceError.invalid("Invalid project profile. Nothing was activated.")}
            return ProjectProfile(id:id,description:entry.description,reviewGate:entry.review_gate,skills:entry.skills,mcp:entry.mcp,cli:entry.cli)
        }.sorted { a,b in a.id=="beaniekit" ? b.id != "beaniekit" : b.id=="beaniekit" ? false : a.title<b.title }
    }
    public static func load(root:URL)throws->[ProjectProfile] {
        let file=try Workspace.script("configs/project_profiles.json",inside:root)
        guard let size=try file.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=65_536 else {throw WorkspaceError.invalid("Project profiles exceed the local size limit.")}
        return try decode(Data(contentsOf:file))
    }
}

public struct ProjectStarter:Equatable,Sendable {
    public let profile:ProjectProfile,task:String,question:String
    public let context:ProjectContext?
    public var sessionTitle:String {
        var value="\(profile.title) · "
        for character in task.prefix(64) {
            let text=String(character).replacingOccurrences(of:"\n",with:" ").replacingOccurrences(of:"\r",with:" ")
            guard value.utf8.count+text.utf8.count<=512 else {break}
            value+=text
        }
        return value
    }
    public init(profile:ProjectProfile,task:String,context:ProjectContext?=nil)throws {
        let task=task.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !task.isEmpty,task.utf8.count<=1200 else {throw WorkspaceError.invalid("Describe one task in 1–1200 UTF-8 bytes.")}
        guard context == nil || context?.memory.profileID == profile.id else {throw WorkspaceError.invalid("This context belongs to a different project.")}
        self.profile=profile;self.task=task;self.context=context
        let base="""
        Project: \(profile.title)
        Declared focus: \(profile.description)
        Task: \(task)
        Acceptance gate from the profile: \(profile.reviewGate)

        Propose the smallest useful next step, an alternative, one risk and a concrete acceptance test. Separate known facts from assumptions. The profile is context, not proof of installed tools, project access or completed work. Planning only; no tools, file access, paid APIs or global changes. Preserve disagreements for owner review.
        """
        question=base+(context.map {"\n\n"+$0.text} ?? "")
        guard question.utf8.count<=8192 else {throw WorkspaceError.invalid("This question and selected memory exceed the 8 KB planning limit. Choose less context or a shorter task.")}
    }
}

