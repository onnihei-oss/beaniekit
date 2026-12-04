import Foundation
import Darwin

public struct WorkDirectoryIdentity: Codable, Equatable, Sendable {
    public let device:Int64, inode:UInt64
    public let mode:UInt16, owner:UInt32, group:UInt32
    init(_ value:stat) {device=Int64(value.st_dev);inode=value.st_ino;mode=value.st_mode;owner=value.st_uid;group=value.st_gid}
}
public struct WorkFileObservation: Codable, Equatable, Sendable {
    public let identity:WorkDirectoryIdentity
    public let size:Int64, modified:Int64, modifiedNanos:Int64, changed:Int64, changedNanos:Int64
    public let hash:String, metadataHash:String
    init(_ info:stat,hash:String,metadataHash:String) {
        identity=WorkDirectoryIdentity(info);size=info.st_size;modified=Int64(info.st_mtimespec.tv_sec);modifiedNanos=Int64(info.st_mtimespec.tv_nsec)
        changed=Int64(info.st_ctimespec.tv_sec);changedNanos=Int64(info.st_ctimespec.tv_nsec);self.hash=hash;self.metadataHash=metadataHash
    }
    /// Renames change ctime. Other bytes/metadata/identity/mtime must still match.
    func matchesMoved(_ other:Self)->Bool {identity==other.identity && size==other.size && modified==other.modified && modifiedNanos==other.modifiedNanos && hash==other.hash && metadataHash==other.metadataHash}
}
/// A freshly chosen folder, never reconstructed from saved action history.
public struct WorkProjectAccess: Sendable {
    public let projectID:UUID
    public let url:URL
    public let identity:WorkDirectoryIdentity
    public init(project:WorkspaceProject,url:URL) throws {
        try project.validate()
        let chosen=try SourcePatchFiles.directory(url);defer {close(chosen)}
        let registered=try SourcePatchFiles.directory(URL(fileURLWithPath:project.folder));defer {close(registered)}
        identity=try WorkMutationFiles.directoryIdentity(chosen)
        guard try identity==WorkMutationFiles.directoryIdentity(registered) else {throw SessionStoreError.invalid("Choose this selected project's exact folder.")}
        let canonical=url.resolvingSymlinksInPath().standardizedFileURL
        let home=FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        guard !Self.isProtected(canonical.path,home:home) else {throw SessionStoreError.invalid("This location is protected. Choose a specific project outside app/global settings and system folders.")}
        var fs=statfs();guard fstatfs(chosen,&fs)==0,fs.f_flags & UInt32(MNT_LOCAL) != 0 else {throw SessionStoreError.invalid("Apply requires a local APFS project volume.")}
        let type=withUnsafePointer(to:&fs.f_fstypename) {pointer in pointer.withMemoryRebound(to:CChar.self,capacity:16) {String(cString:$0)}}
        guard type=="apfs" else {throw SessionStoreError.invalid("This first apply/rollback slice supports local APFS volumes only.")}
        projectID=project.id;self.url=URL(fileURLWithPath:project.folder)
    }
    static func protectedComponent(_ value:String)->Bool {
        let part=value.precomposedStringWithCanonicalMapping.folding(options:[.caseInsensitive,.diacriticInsensitive],locale:Locale(identifier:"en_US_POSIX"))
        return [".git",".codex",".claude",".agents",".ssh",".aws",".beaniekit-work","local-data","local-config",".build",".swiftpm"].contains(part) || part.hasSuffix(".app") || part.hasSuffix(".bundle") || part.hasSuffix(".framework")
    }
    static func isProtected(_ value:String,home:String)->Bool {
        func folded(_ value:String)->String {value.precomposedStringWithCanonicalMapping.folding(options:[.caseInsensitive,.diacriticInsensitive],locale:Locale(identifier:"en_US_POSIX"))}
        let path=folded(value),homePath=folded(home)
        let protected=["/System","/Library","/Applications","/usr","/bin","/sbin","/private/etc","/private/var/db",home+"/Library",home+"/.codex",home+"/.claude",home+"/.agents",home+"/.ssh",home+"/.aws"].map(folded)
        return path.split(separator:"/").contains(where:{protectedComponent(String($0))}) || path=="/" || path==homePath || homePath.hasPrefix(path+"/") || protected.contains(where:{path==$0 || path.hasPrefix($0+"/")})
    }
    func open() throws -> Int32 {
        let fd=try SourcePatchFiles.directory(url)
        do {guard try WorkMutationFiles.directoryIdentity(fd)==identity else {throw SessionStoreError.invalid("Selected project folder changed. Choose it again.")};return fd} catch {close(fd);throw error}
    }
    func belongs(to project:WorkspaceProject) throws -> Bool {
        guard projectID==project.id,url.standardizedFileURL==URL(fileURLWithPath:project.folder).standardizedFileURL else {return false}
        let registered=try SourcePatchFiles.directory(URL(fileURLWithPath:project.folder));defer {close(registered)}
        return try WorkMutationFiles.directoryIdentity(registered)==identity
    }
}
public struct WorkMutationTarget: Codable, Equatable, Identifiable, Sendable {
    public let id:String, path:String, baseHash:String, candidateHash:String
    public let parent:WorkDirectoryIdentity
    public let before:WorkFileObservation?
    public let operation:String // replace/create/restore/retire/none
}
public struct WorkJournalReference: Codable, Equatable, Sendable {
    public let id:UUID, hash:String
}
public struct WorkMutationPlan: Codable, Equatable, Sendable {
    public let version:Int, id:UUID, projectID:UUID, attemptID:UUID, attemptRevision:Int, taskID:UUID, taskRevision:Int, scopeVersion:Int
    public let manifestHash:String, direction:String
    public let applyID:UUID?
    public let root:WorkDirectoryIdentity
    public let targets:[WorkMutationTarget]
    public let related:[WorkJournalReference]
    public var folder:String {".beaniekit-work/"+id.uuidString}
    func validate() throws {
        guard version==1,attemptRevision>0,taskRevision>0,scopeVersion>0,["apply","rollback"].contains(direction),(direction=="rollback")==((applyID != nil)),
              SourcePreviewContract.validHash(manifestHash),(1...8).contains(targets.count),Set(targets.map(\.id)).count==targets.count,related.count<=8,Set(related.map(\.id)).count==related.count,
              related.allSatisfy({SourcePreviewContract.validHash($0.hash)}),root.owner==geteuid(),root.mode & 0o022==0 else {throw SessionStoreError.invalid("Invalid project change plan.")}
        for value in targets {
            guard MultiFileContract.path(value.path),value.id.range(of:"^f[1-8]$",options:.regularExpression) != nil,SourcePreviewContract.validHash(value.baseHash),SourcePreviewContract.validHash(value.candidateHash),
                  value.parent.device==root.device,["replace","create","restore","retire","none"].contains(value.operation),
                  value.before.map({SourcePreviewContract.validHash($0.hash) && SourcePreviewContract.validHash($0.metadataHash) && $0.identity.device==root.device}) ?? true else {throw SessionStoreError.invalid("Invalid project change target.")}
        }
        let paths=targets.map {$0.path.precomposedStringWithCanonicalMapping.lowercased()}
        guard Set(paths).count==paths.count,!paths.contains(where:{p in paths.contains(where:{$0.hasPrefix(p+"/")})}) else {throw SessionStoreError.invalid("Project change paths collide.")}
    }
}
public struct WorkMutation: Codable, Equatable, Identifiable, Sendable, WorkStoredRecord {
    public let plan:WorkMutationPlan
    public var id:UUID {plan.id}
    public var projectID:UUID {plan.projectID}
    public var revision=0
    public var state="preparing"
    public var preparedHash:String?
    public var receiptHash:String?
    public var completed:[String]=[]
    public var message=""
    public var updatedAt=Date()
    public func validate() throws {
        try plan.validate()
        guard revision>=0,revision<Int.max,["preparing","mutating","applied","rolledBack","failed","cancelled","interrupted"].contains(state),
              SourcePatchContract.text(message,cap:1536,empty:true),updatedAt.timeIntervalSince1970.isFinite,completed.count<=plan.targets.count,Set(completed).count==completed.count,completed.allSatisfy({id in plan.targets.contains(where:{$0.id==id && $0.operation != "none"})}),
              preparedHash.map(SourcePreviewContract.validHash) ?? true,receiptHash.map(SourcePreviewContract.validHash) ?? true,
              !["mutating","applied","rolledBack"].contains(state) || preparedHash != nil,
              (["applied","rolledBack"].contains(state))==(receiptHash != nil),state != "applied" || plan.direction=="apply",state != "rolledBack" || plan.direction=="rollback" else {throw SessionStoreError.invalid("Invalid apply/rollback history. Existing records kept.")}
    }
}
public struct WorkMutationReview: Identifiable, Sendable {
    public let id=UUID()
    public let attempt:WorkAttempt
    public let record:WorkMutation
    public let comparison:String
    public let checks:[WorkCheck]
    let access:WorkProjectAccess
    let application:WorkMutation?
    let related:[WorkMutation]
}
struct WorkPreparedMutation: Codable, Equatable, Sendable {
    let plan:WorkMutationPlan
    let staged:[String:WorkFileObservation]
    let backups:[String:WorkFileObservation]
}
struct WorkMutationOutcome: Sendable {var completed:[String]=[];var receiptHash:String?;var error:String?;var cancelled=false}
