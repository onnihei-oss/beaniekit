import Foundation
import Darwin

/// Ephemeral owner-selected capabilities; paths are never recovered from history.
public struct WorkSelection: Sendable {
    public let file:WorkFile
    public let projectID:UUID
    private let root:URL
    private let rootDevice:Int64
    private let rootInode:UInt64
    private let identity:[Int64]?
    public init(project:WorkspaceProject,url:URL,id:String) throws {
        projectID=project.id;root=URL(fileURLWithPath:project.folder).standardizedFileURL
        let fd=try SourcePatchFiles.directory(root);defer {close(fd)};var info=stat();guard fstat(fd,&info)==0 else {throw SessionStoreError.invalid("Project folder unavailable.")}
        rootDevice=Int64(info.st_dev);rootInode=info.st_ino
        let path=url.standardizedFileURL.path
        guard path.hasPrefix(root.path+"/") else {throw SessionStoreError.invalid("Select files inside the selected project folder.")}
        let relative=String(path.dropFirst(root.path.count+1))
        guard MultiFileContract.path(relative) else {throw SessionStoreError.invalid("Unsupported project-relative file path.")}
        let snapshot=try Self.snapshot(root:root,path:relative);identity=snapshot.1
        file=try WorkFile(id:id,path:relative,base:snapshot.0)
    }
    public init(project:WorkspaceProject,newPath:String,id:String) throws {
        projectID=project.id;root=URL(fileURLWithPath:project.folder).standardizedFileURL
        let fd=try SourcePatchFiles.directory(root);defer {close(fd)};var info=stat();guard fstat(fd,&info)==0 else {throw SessionStoreError.invalid("Project folder unavailable.")}
        rootDevice=Int64(info.st_dev);rootInode=info.st_ino;identity=nil
        file=try WorkFile(id:id,path:newPath,base:"",isNew:true);try Self.requireAbsent(root:root,path:newPath)
    }
    private static func stamp(_ s:stat)->[Int64] {[Int64(s.st_dev),Int64(s.st_ino),s.st_size,Int64(s.st_nlink),Int64(s.st_mode),Int64(s.st_mtimespec.tv_sec),Int64(s.st_mtimespec.tv_nsec),Int64(s.st_ctimespec.tv_sec),Int64(s.st_ctimespec.tv_nsec)]}
    private static func snapshot(root:URL,path:String) throws -> (String,[Int64]) {
        var fd=try SourcePatchFiles.directory(root);defer {close(fd)};let parts=path.split(separator:"/").map(String.init)
        for part in parts.dropLast() {let next=openat(fd,part,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);guard next>=0 else {throw SessionStoreError.invalid("Selected file parent is redirected or unavailable.")};close(fd);fd=next}
        var before=stat(),after=stat()
        guard fstatat(fd,parts.last!,&before,AT_SYMLINK_NOFOLLOW)==0 else {throw SessionStoreError.invalid("Selected file is unavailable.")}
        let data=try SourcePatchFiles.read(fd,parts.last!,cap:16384)
        guard fstatat(fd,parts.last!,&after,AT_SYMLINK_NOFOLLOW)==0,stamp(before)==stamp(after),let text=String(data:data,encoding:.utf8),SourcePatchContract.text(text,cap:16384,empty:true) else {throw SessionStoreError.invalid("Selected file changed or is not bounded UTF-8 source.")}
        return (text,stamp(after))
    }
    private static func requireAbsent(root:URL,path:String) throws {
        var fd=try SourcePatchFiles.directory(root);defer {close(fd)}
        let parts=path.split(separator:"/").map(String.init)
        for part in parts.dropLast() {
            let next=openat(fd,part,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
            if next<0,errno==ENOENT {return}
            guard next>=0 else {throw SessionStoreError.invalid("New file path traverses an unavailable or linked folder.")};close(fd);fd=next
        }
        var value=stat()
        guard fstatat(fd,parts.last!,&value,AT_SYMLINK_NOFOLLOW) != 0,errno==ENOENT else {throw SessionStoreError.invalid("Declared new file already exists or cannot be checked.")}
    }
    func belongs(to project:WorkspaceProject)->Bool {projectID==project.id && root==URL(fileURLWithPath:project.folder).standardizedFileURL}
    public func recheck() throws {
        let fd=try SourcePatchFiles.directory(root);defer {close(fd)};var info=stat()
        guard fstat(fd,&info)==0,Int64(info.st_dev)==rootDevice,info.st_ino==rootInode else {throw SessionStoreError.invalid("Project folder identity changed.")}
        if let identity {let current=try Self.snapshot(root:root,path:file.path);guard current.0==file.base,current.1==identity else {throw SessionStoreError.invalid("An original file changed. Choose and review it again.")}}
        else {try Self.requireAbsent(root:root,path:file.path)}
    }
}
public enum WorkBundleFiles {
    static func directory(root:URL,kind:String,id:UUID,create:Bool) throws -> Int32 {
        guard ["work-bundles","work-checks"].contains(kind) else {throw SessionStoreError.invalid("Unknown task artifact kind.")}
        _ = try Workspace.validate(root.path)
        let parent=try SourcePatchFiles.directory(root);defer {close(parent)}
        let local=try SourcePatchFiles.child(parent,"local-data",create:create);defer {close(local)}
        let work=try SourcePatchFiles.child(local,kind,create:create);defer {close(work)}
        return try SourcePatchFiles.child(work,id.uuidString,create:create,exclusive:create)
    }
    static func write(_ fd:Int32,path:String,data:Data) throws {
        var parent=dup(fd);guard parent>=0 else {throw SessionStoreError.invalid("Task folder unavailable.")};defer {close(parent)}
        let parts=path.split(separator:"/").map(String.init)
        for part in parts.dropLast() {let next=try SourcePatchFiles.child(parent,part,create:true);close(parent);parent=next}
        try SourcePatchFiles.write(parent,parts.last!,data)
        guard fsync(parent)==0 else {throw SessionStoreError.invalid("Task files could not be synchronized.")}
    }
    static func read(_ fd:Int32,path:String,cap:Int) throws -> Data {
        let parts=path.split(separator:"/",omittingEmptySubsequences:false).map(String.init)
        guard !parts.isEmpty,parts.allSatisfy({!$0.isEmpty && $0 != "." && $0 != ".."}) else {throw SessionStoreError.invalid("Invalid task artifact path.")}
        var parent=dup(fd);guard parent>=0 else {throw SessionStoreError.invalid("Task folder unavailable.")};defer {close(parent)}
        for part in parts.dropLast() {let next=try SourcePatchFiles.child(parent,part,create:false);close(parent);parent=next}
        return try SourcePatchFiles.read(parent,parts.last!,cap:cap)
    }
    public static func material(_ attempt:WorkAttempt) throws -> (files:[String:Data],manifest:Data) {
        try attempt.validate();let proposal=try MultiFileProposal.decode(attempt.response,files:attempt.files)
        var files:[String:Data]=[:]
        for file in attempt.files {files["original/"+file.path]=Data(file.base.utf8);files["candidate/"+file.path]=Data(proposal.candidates[file.id]!.utf8)}
        files["comparison.txt"]=Data(try attempt.diff().utf8)
        let manifest:[String:Any]=["version":1,"id":attempt.id.uuidString,"projectID":attempt.projectID.uuidString,"taskID":attempt.task.id.uuidString,"scopeVersion":attempt.task.scopeVersion,
                                  "responseHash":UIWorkerContract.hash(Data(attempt.response.utf8)),"skills":Dictionary(uniqueKeysWithValues:attempt.skills.map {($0.id,$0.hash)}),"files":files.mapValues(UIWorkerContract.hash)]
        return (files,try JSONSerialization.data(withJSONObject:manifest,options:[.sortedKeys]))
    }
    public static func stage(root:URL,attempt:WorkAttempt) throws -> String {
        guard attempt.state=="staging" else {throw SessionStoreError.invalid("Review the complete multi-file change before staging.")}
        let (files,manifest)=try material(attempt),fd=try directory(root:root,kind:"work-bundles",id:attempt.id,create:true);defer {close(fd)}
        for name in files.keys.sorted() {try write(fd,path:name,data:files[name]!)}
        try SourcePatchFiles.write(fd,"manifest.json",manifest);guard fsync(fd)==0 else {throw SessionStoreError.invalid("Task manifest could not be synchronized.")}
        try verifyBytes(root:root,attempt:attempt,fd:fd);return UIWorkerContract.hash(manifest)
    }
    private static func verifyBytes(root:URL,attempt:WorkAttempt,fd:Int32) throws {
        let (files,manifest)=try material(attempt)
        guard try SourcePatchFiles.read(fd,"manifest.json",cap:16384)==manifest else {throw SessionStoreError.invalid("Task manifest differs.")}
        for (name,data) in files {guard try read(fd,path:name,cap:262144)==data else {throw SessionStoreError.invalid("Staged task bytes differ.")}}
        let current=try directory(root:root,kind:"work-bundles",id:attempt.id,create:false);defer {close(current)};var a=stat(),b=stat()
        guard fstat(fd,&a)==0,fstat(current,&b)==0,a.st_dev==b.st_dev,a.st_ino==b.st_ino else {throw SessionStoreError.invalid("Task folder moved or changed.")}
    }
    public static func verify(root:URL,attempt:WorkAttempt) throws {
        guard attempt.state=="staged",attempt.manifestHash==UIWorkerContract.hash(try material(attempt).manifest) else {throw SessionStoreError.invalid("No matching staged task evidence.")}
        let fd=try directory(root:root,kind:"work-bundles",id:attempt.id,create:false);defer {close(fd)};try verifyBytes(root:root,attempt:attempt,fd:fd)
    }
}
