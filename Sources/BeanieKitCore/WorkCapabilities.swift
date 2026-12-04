import Foundation

public struct WorkSkill: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let instructions: String
    public let source: String
    public var hash: String {UIWorkerContract.hash(Data(instructions.utf8))}
    public init(id:String,title:String,instructions:String,source:String) throws {
        self.id=id;self.title=title;self.instructions=instructions;self.source=source;try validate()
    }
    public func validate() throws {
        guard id.range(of:"^[a-z][a-z0-9-]{0,63}$",options:.regularExpression) != nil,
              SourcePatchContract.text(title,cap:96),SourcePatchContract.text(instructions,cap:8192),SourcePatchContract.text(source,cap:128) else {throw SessionStoreError.invalid("Skill needs a short name and at most8KB of plain instructions.")}
    }
    public static let bundledIDs=["multi-file-implementation","build-evidence-review","plan-implement-verify","review-and-handoff","web-implementation","godot-gameplay","juce-dsp","macos-swiftui-app"]
    public static func bundled(root:URL,id:String) throws -> WorkSkill {
        guard bundledIDs.contains(id) else {throw SessionStoreError.invalid("Unknown bundled skill.")}
        let bytes=try UIWorkerFiles.read(Workspace.script("skills/"+id+"/SKILL.md",inside:root),cap:8192)
        guard let text=String(data:bytes,encoding:.utf8) else {throw SessionStoreError.invalid("Skill must be UTF-8 text.")}
        return try WorkSkill(id:id,title:id.replacingOccurrences(of:"-",with:" "),instructions:text,source:"Bundled BeanieKit skill")
    }
    public static func imported(_ url:URL) throws -> WorkSkill {
        let value=try SelectedProjectSource.read(url)
        return try WorkSkill(id:"imported-"+UUID().uuidString.lowercased(),title:String(url.deletingPathExtension().lastPathComponent.prefix(64)),instructions:value.text,source:"Owner-selected local instruction file")
    }
}
public enum WorkPlugin: String, Codable, CaseIterable, Identifiable, Sendable {
    case swiftLibrary="swift-library", cppLibrary="cpp-library", webReview="web-review", jsonCheck="json-check"
    public var id:String {rawValue}
    public var title:String {switch self {case .swiftLibrary:"Swift multi-file library build";case .cppLibrary:"C++ multi-file library build";case .webReview:"Website source review";case .jsonCheck:"JSON validation"}}
    public var detail:String {switch self {
    case .swiftLibrary:"Installed Xcode compiles selected Swift files into an isolated library. No package scripts, downloads or launch."
    case .cppLibrary:"Installed Xcode compiles selected C++/headers into an isolated library. No project scripts, downloads or launch."
    case .webReview:"Checks selected HTML for title, image alternatives and referenced local files. Findings are source indicators, not browser testing."
    case .jsonCheck:"Parses every selected JSON file. This does not validate an application schema or run code."
    }}
}
public struct WorkCapabilities: Codable, Equatable, Sendable {
    public let version:Int
    public let projectID:UUID
    public var revision:Int
    public var skills:[WorkSkill]
    public var plugins:[WorkPlugin]
    public var behavior:String
    public init(projectID:UUID) {version=1;self.projectID=projectID;revision=0;skills=[];plugins=[];behavior="Keep changes focused. Preserve existing behavior. Explain assumptions and remaining checks."}
    public func validate() throws {
        guard version==1,revision>=0,revision<Int.max,skills.count<=16,Set(skills.map(\.id)).count==skills.count,
              Set(plugins).count==plugins.count,SourcePatchContract.text(behavior,cap:2048,empty:true) else {throw SessionStoreError.invalid("Invalid project skills or behavior. Existing settings were kept.")}
        for skill in skills {try skill.validate()}
    }
}

protocol WorkStoredRecord: Codable {
    var id:UUID {get}
    var projectID:UUID {get}
    var revision:Int {get set}
    func validate() throws
}
extension WorkCapabilities: WorkStoredRecord {public var id:UUID {projectID}}
extension WorkAttempt: WorkStoredRecord {}
extension WorkCheck: WorkStoredRecord {}
