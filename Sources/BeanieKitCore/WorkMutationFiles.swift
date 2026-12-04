import Foundation
import Darwin

final class WorkMutationLease: @unchecked Sendable {
    let root:Int32, container:Int32, job:Int32, lock:Int32
    init(root:Int32,container:Int32,job:Int32,lock:Int32) {self.root=root;self.container=container;self.job=job;self.lock=lock}
    deinit {flock(lock,LOCK_UN);close(lock);close(job);close(container);close(root)}
}
enum WorkMutationFiles {
    static let marker=Data("BeanieKit project-local Work backups v1\n".utf8)
    static func fail(_ text:String)->SessionStoreError {.invalid(text+" No automatic retry or rollback. All retained versions stay in the reviewed backup folder.")}
    static func encoded<T:Encodable>(_ value:T) throws -> Data {let e=JSONEncoder();e.outputFormatting=[.sortedKeys];return try e.encode(value)}
    static func noACL(_ fd:Int32) throws {
        guard let acl=acl_get_fd(fd) else {if errno==ENOENT {return};throw fail("Cannot inspect file ACL.")};defer {acl_free(UnsafeMutableRawPointer(acl))}
        var entry:acl_entry_t?
        guard acl_valid(acl)==0 else {throw fail("File ACL validation failed.")}
        errno=0;let status=acl_get_entry(acl,ACL_FIRST_ENTRY.rawValue,&entry)
        guard status == -1,errno==EINVAL,entry==nil else {throw fail("Custom ACLs are unsupported by this first apply/rollback slice.")}
    }
    static func directoryIdentity(_ fd:Int32) throws -> WorkDirectoryIdentity {
        var s=stat();guard fstat(fd,&s)==0,s.st_mode & S_IFMT==S_IFDIR,s.st_uid==geteuid(),s.st_mode & 0o022==0,s.st_flags==0 else {throw fail("Use an owned project directory without special flags or group/world write access.")}
        try noACL(fd);return WorkDirectoryIdentity(s)
    }
    private static func metadata(_ fd:Int32,_ info:stat) throws -> String {
        try noACL(fd)
        let count=flistxattr(fd,nil,0,0);guard count>=0,count<=8192 else {throw fail("File metadata is unavailable or exceeds the supported limit.")}
        var names=[CChar](repeating:0,count:Int(count));if count>0 {guard flistxattr(fd,&names,names.count,0)==count else {throw fail("File metadata changed.")}}
        let list=Data(names.map {UInt8(bitPattern:$0)}).split(separator:0).map {String(decoding:$0,as:UTF8.self)}
        guard list.count<=32 else {throw fail("Too many extended attributes.")}
        var hashes:[String:String]=[:],total=0
        for name in list {
            let size=name.withCString {fgetxattr(fd,$0,nil,0,0,0)}
            guard size>=0,size<=16384,total+size<=16384 else {throw fail("Extended attributes exceed16KiB/file.")}
            total+=size;var data=Data(count:Int(size))
            if size>0 {let read=data.withUnsafeMutableBytes {raw in name.withCString {fgetxattr(fd,$0,raw.baseAddress,raw.count,0,0)}};guard read==size else {throw fail("Extended attributes changed.")}}
            hashes[name]=UIWorkerContract.hash(data)
        }
        struct Metadata:Encodable {let mode:UInt16,owner:UInt32,group:UInt32;let attributes:[String:String]}
        return UIWorkerContract.hash(try encoded(Metadata(mode:info.st_mode,owner:info.st_uid,group:info.st_gid,attributes:hashes)))
    }
    static func inspect(_ parent:Int32,_ name:String) throws -> (Data,WorkFileObservation)? {
        var visible=stat()
        if fstatat(parent,name,&visible,AT_SYMLINK_NOFOLLOW) != 0 {if errno==ENOENT {return nil};throw fail("Cannot inspect a project file.")}
        let fd=openat(parent,name,O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC);guard fd>=0 else {throw fail("A project file is redirected or unavailable.")};defer {close(fd)}
        var s=stat(),after=stat()
        guard fstat(fd,&s)==0,s.st_mode & S_IFMT==S_IFREG,s.st_uid==geteuid(),s.st_nlink==1,s.st_size>=0,s.st_size<=24576,s.st_flags==0,s.st_mode & 0o7022==0,s.st_mode & 0o200 != 0 else {throw fail("Only owned, writable, single-link regular files up to24KiB with supported metadata can be changed.")}
        let bytes=try SourcePatchFiles.read(parent,name,cap:24576),meta=try metadata(fd,s)
        guard fstat(fd,&after)==0,fstatat(parent,name,&visible,AT_SYMLINK_NOFOLLOW)==0 else {throw fail("Project file changed during inspection.")}
        let first=WorkFileObservation(s,hash:UIWorkerContract.hash(bytes),metadataHash:meta)
        guard first==WorkFileObservation(after,hash:first.hash,metadataHash:try metadata(fd,after)),first==WorkFileObservation(visible,hash:first.hash,metadataHash:meta) else {throw fail("Project file changed during inspection.")}
        return (bytes,first)
    }
    static func parent(_ root:Int32,path:String,device:Int64) throws -> Int32 {
        guard MultiFileContract.path(path),!path.split(separator:"/").contains(where:{WorkProjectAccess.protectedComponent(String($0))}) else {throw fail("This path is outside the supported project source scope.")}
        var fd=dup(root);guard fd>=0 else {throw fail("Project folder unavailable.")}
        do {
            for component in path.split(separator:"/").dropLast() {
                let next=openat(fd,String(component),O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
                guard next>=0 else {throw fail("Every destination parent must already exist and must not be linked: "+path)}
                close(fd);fd=next
                guard try directoryIdentity(fd).device==device else {throw fail("Nested filesystems are unsupported.")}
            }
            guard try directoryIdentity(fd).device==device else {throw fail("Destination parent is on another device.")};return fd
        } catch {close(fd);throw error}
    }
    static func target(_ root:Int32,_ slot:WorkMutationTarget) throws -> (Data,WorkFileObservation)? {
        let fd=try parent(root,path:slot.path,device:slot.parent.device);defer {close(fd)}
        guard try directoryIdentity(fd)==slot.parent else {throw fail("Destination parent changed: "+slot.path)}
        return try inspect(fd,(slot.path as NSString).lastPathComponent)
    }
    static func validateTargets(_ access:WorkProjectAccess,_ plan:WorkMutationPlan) throws {
        let root=try access.open();defer {close(root)}
        guard access.identity==plan.root,access.projectID==plan.projectID else {throw fail("Folder access belongs to another project or folder version.")}
        for slot in plan.targets {guard try target(root,slot)?.1==slot.before else {throw fail("Project file changed after review: "+slot.path)}}
    }
    static func capacity(_ root:URL) throws {
        var fs=statfs();guard statfs(root.path,&fs)==0,UInt64(fs.f_bavail)*UInt64(fs.f_bsize)>=8388608 else {throw fail("At least8MiB free space is required on both app and project volumes.")}
    }
    static func container(_ root:Int32,create:Bool) throws -> Int32 {
        var created=false
        if create {
            if mkdirat(root,".beaniekit-work",0o700)==0 {created=true}
            else if errno != EEXIST {throw fail("Could not create the private backup folder.")}
        }
        let fd=try SourcePatchFiles.child(root,".beaniekit-work",create:false)
        do {
            let id=try directoryIdentity(fd);guard id.mode & 0o077==0 else {throw fail("The reserved Work backup folder must be private.")}
            if created {try SourcePatchFiles.write(fd,"format.txt",marker);guard fsync(fd)==0,fsync(root)==0 else {throw fail("Could not synchronize backup format.")}}
            guard try SourcePatchFiles.read(fd,"format.txt",cap:128)==marker else {throw fail("Unknown reserved backup folder; nothing was adopted.")};return fd
        } catch {close(fd);throw error}
    }
    static func begin(_ access:WorkProjectAccess,plan:WorkMutationPlan) throws -> WorkMutationLease {
        try validateTargets(access,plan);let root=try access.open()
        var box:Int32 = -1,lock:Int32 = -1,job:Int32 = -1
        do {
            box=try container(root,create:true)
            lock=openat(box,"mutation.lock",O_RDWR|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0o600)
            if lock<0,errno==EEXIST {lock=openat(box,"mutation.lock",O_RDWR|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC)}
            var s=stat();guard lock>=0,fstat(lock,&s)==0,s.st_mode & S_IFMT==S_IFREG,s.st_uid==geteuid(),s.st_nlink==1,s.st_mode & 0o077==0,flock(lock,LOCK_EX|LOCK_NB)==0 else {throw fail("Another Work mutation is active, or its lock is unavailable.")}
            try validateTargets(access,plan)
            job=try SourcePatchFiles.child(box,plan.id.uuidString,create:true,exclusive:true)
            guard fsync(box)==0 else {throw fail("Could not synchronize transaction folder.")}
            return WorkMutationLease(root:root,container:box,job:job,lock:lock)
        } catch {if job>=0 {close(job)};if lock>=0 {close(lock)};if box>=0 {close(box)};close(root);throw error}
    }
    static func job(_ access:WorkProjectAccess,_ id:UUID) throws -> Int32 {
        let root=try access.open();defer {close(root)};let box=try container(root,create:false);defer {close(box)}
        return try SourcePatchFiles.child(box,id.uuidString,create:false)
    }
    static func copy(_ parent:Int32,_ name:String,to job:Int32,name destination:String) throws -> WorkFileObservation {
        guard let before=try inspect(parent,name) else {throw fail("Backup source is missing.")}
        let source=openat(parent,name,O_RDONLY|O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC),output=openat(job,destination,O_RDWR|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard source>=0,output>=0 else {if source>=0 {close(source)};if output>=0 {close(output)};throw fail("Could not exclusively create a backup.")};defer {close(source);close(output)}
        guard fcopyfile(source,output,nil,copyfile_flags_t(COPYFILE_ALL))==0,fsync(output)==0 else {throw fail("Backup copy or metadata synchronization failed.")}
        guard let after=try inspect(job,destination),before.0==after.0,before.1.metadataHash==after.1.metadataHash,try inspect(parent,name)?.1==before.1 else {throw fail("Backup did not independently verify.")};return after.1
    }
    static func writeCandidate(_ job:Int32,name:String,data:Data,metadataFrom:String?) throws -> WorkFileObservation {
        if let metadataFrom {_ = try copy(job,metadataFrom,to:job,name:name)
            let file=openat(job,name,O_WRONLY|O_TRUNC|O_NOFOLLOW|O_CLOEXEC);guard file>=0 else {throw fail("Prepared file is unavailable.")};defer {close(file)}
            try data.withUnsafeBytes {raw in var offset=0;while offset<raw.count {let n=Darwin.write(file,raw.baseAddress!.advanced(by:offset),raw.count-offset);if n<0,errno==EINTR {continue};guard n>0 else {throw fail("Prepared file write failed.")};offset+=n}}
            guard fsync(file)==0 else {throw fail("Prepared file synchronization failed.")}
        } else {try SourcePatchFiles.write(job,name,data)}
        guard let file=try inspect(job,name),file.0==data else {throw fail("Prepared file does not match reviewed bytes.")};return file.1
    }
    static func prepared(_ access:WorkProjectAccess,_ record:WorkMutation) throws -> WorkPreparedMutation {
        guard let hash=record.preparedHash,record.projectID==access.projectID,record.plan.root==access.identity else {throw fail("No sealed mutation was dispatched for this folder.")}
        let fd=try job(access,record.id);defer {close(fd)};let raw=try SourcePatchFiles.read(fd,"prepared.json",cap:32768)
        guard UIWorkerContract.hash(raw)==hash else {throw fail("Backup journal changed.")}
        let value=try JSONDecoder().decode(WorkPreparedMutation.self,from:raw)
        guard value.plan==record.plan,Set(value.staged.keys)==Set(record.plan.targets.filter {!["none","retire"].contains($0.operation)}.map(\.id)),Set(value.backups.keys)==Set(record.plan.targets.filter {$0.before != nil && $0.operation != "none"}.map(\.id)) else {throw fail("Backup journal scope differs.")}
        for (id,proof) in value.backups {guard let actual=try inspect(fd,"backup-"+id),proof.matchesMoved(actual.1) else {throw fail("Verified backup changed or disappeared.")}}
        try validateHeld(fd,plan:record.plan)
        return value
    }
    static func prepare(_ access:WorkProjectAccess,record:WorkMutation,attempt:WorkAttempt,application:WorkMutation?,lease:WorkMutationLease,hook:(String)throws->Void={_ in}) throws -> String {
        let plan=record.plan;try validateTargets(access,plan)
        var backups:[String:WorkFileObservation]=[:],staged:[String:WorkFileObservation]=[:]
        let candidates=try MultiFileProposal.decode(attempt.response,files:attempt.files).candidates
        var originalFD:Int32 = -1
        if let application { _ = try prepared(access,application);originalFD=try job(access,application.id)}
        defer {if originalFD>=0 {close(originalFD)}}
        for slot in plan.targets where slot.operation != "none" {
            try Task.checkCancellation()
            if let before=slot.before {
                let parent=try parent(lease.root,path:slot.path,device:plan.root.device);defer {close(parent)}
                guard try target(lease.root,slot)?.1==before else {throw fail("File changed before backup: "+slot.path)}
                backups[slot.id]=try copy(parent,(slot.path as NSString).lastPathComponent,to:lease.job,name:"backup-"+slot.id)
            }
            if slot.operation=="restore" {
                let copied=try copy(originalFD,"backup-"+slot.id,to:lease.job,name:"stage-"+slot.id)
                guard copied.hash==slot.baseHash else {throw fail("Original backup hash differs.")};staged[slot.id]=copied
            } else if slot.operation != "retire" {
                guard let text=candidates[slot.id],UIWorkerContract.hash(Data(text.utf8))==slot.candidateHash else {throw fail("Candidate source differs.")}
                staged[slot.id]=try writeCandidate(lease.job,name:"stage-"+slot.id,data:Data(text.utf8),metadataFrom:slot.before == nil ? nil:"backup-"+slot.id)
            }
            try hook("backup."+slot.id)
        }
        try validateTargets(access,plan)
        let value=WorkPreparedMutation(plan:plan,staged:staged,backups:backups),raw=try encoded(value)
        guard raw.count<=32768 else {throw fail("Backup journal exceeds its bound.")}
        try SourcePatchFiles.write(lease.job,"prepared.json",raw);guard fsync(lease.job)==0 else {throw fail("Backup journal synchronization failed.")}
        try hook("prepared");return UIWorkerContract.hash(raw)
    }
    private static func validateHeld(_ fd:Int32,plan:WorkMutationPlan) throws {
        for slot in plan.targets where slot.operation != "none" && slot.before != nil {
            if let held=try inspect(fd,"held-"+slot.id) {
                guard slot.before!.matchesMoved(held.1) else {throw fail("A displaced version received later edits; preserve and inspect it before recovery: "+slot.path)}
            }
        }
    }
    private static func visibleParent(_ access:WorkProjectAccess,_ slot:WorkMutationTarget,_ pinned:Int32) throws {
        let root=try access.open();defer {close(root)}
        let visible=try parent(root,path:slot.path,device:slot.parent.device);defer {close(visible)}
        guard try directoryIdentity(visible)==slot.parent,try directoryIdentity(pinned)==slot.parent else {throw fail("Destination parent moved: "+slot.path)}
    }
    private static func mark(_ job:Int32,_ name:String) throws {try SourcePatchFiles.write(job,name,Data((name+"\n").utf8));guard fsync(job)==0 else {throw fail("Write-ahead journal synchronization failed.")}}
    static func execute(_ access:WorkProjectAccess,record:WorkMutation,lease:WorkMutationLease,hook:(String)throws->Void={_ in}) -> WorkMutationOutcome {
        var outcome=WorkMutationOutcome()
        do {
            let proof=try prepared(access,record);try validateTargets(access,record.plan)
            for slot in record.plan.targets where slot.operation != "none" {
                try Task.checkCancellation();try hook("before."+slot.id);try validateVisible(access,record,lease)
                let parent=try parent(lease.root,path:slot.path,device:record.plan.root.device);defer {close(parent)}
                guard try directoryIdentity(parent)==slot.parent,try inspect(parent,(slot.path as NSString).lastPathComponent)?.1==slot.before else {throw fail("File changed before publication: "+slot.path)}
                let name=(slot.path as NSString).lastPathComponent
                if let before=slot.before {
                    try mark(lease.job,"move-"+slot.id+".intent");try hook("moveIntent."+slot.id)
                    try visibleParent(access,slot,parent);try validateVisible(access,record,lease)
                    guard try inspect(parent,name)?.1==before else {throw fail("Original changed at publication boundary: "+slot.path)}
                    guard renameatx_np(parent,name,lease.job,"held-"+slot.id,UInt32(RENAME_EXCL))==0 else {throw fail("Could not preserve the current file without overwriting: "+slot.path)}
                    try hook("moved."+slot.id)
                    guard let moved=try inspect(lease.job,"held-"+slot.id),before.matchesMoved(moved.1) else {throw fail("A concurrent writer changed the displaced file: "+slot.path)}
                    guard fsync(parent)==0,fsync(lease.job)==0 else {throw fail("Preserved-file synchronization failed.")}
                    try mark(lease.job,"move-"+slot.id+".done");try hook("moveDone."+slot.id)
                }
                if slot.operation != "retire" {
                    guard let expected=proof.staged[slot.id],let stage=try inspect(lease.job,"stage-"+slot.id),expected.matchesMoved(stage.1) else {throw fail("Prepared candidate changed.")}
                    try mark(lease.job,"publish-"+slot.id+".intent");try hook("publishIntent."+slot.id)
                    try visibleParent(access,slot,parent);try validateVisible(access,record,lease)
                    guard renameatx_np(lease.job,"stage-"+slot.id,parent,name,UInt32(RENAME_EXCL))==0 else {throw fail("A file appeared at the destination; it was not overwritten: "+slot.path)}
                    try hook("published."+slot.id)
                    guard let actual=try inspect(parent,name),expected.matchesMoved(actual.1) else {throw fail("Published file changed: "+slot.path)}
                } else {guard try inspect(parent,name)==nil else {throw fail("A file appeared during rollback and was kept: "+slot.path)}}
                guard fsync(parent)==0,fsync(lease.job)==0 else {throw fail("Publication synchronization failed.")}
                try mark(lease.job,"finish-"+slot.id+".done");outcome.completed.append(slot.id);try hook("finished."+slot.id)
            }
            try validateHeld(lease.job,plan:record.plan)
            try validateVisible(access,record,lease);try verifyAfter(access,record:record,proof:proof)
            struct Receipt:Codable {let plan:WorkMutationPlan;let preparedHash:String;let completed:[String]}
            let raw=try encoded(Receipt(plan:record.plan,preparedHash:record.preparedHash!,completed:outcome.completed))
            try SourcePatchFiles.write(lease.job,"result.json",raw);guard fsync(lease.job)==0 else {throw fail("Result synchronization failed.")};try hook("result")
            outcome.receiptHash=UIWorkerContract.hash(raw)
        } catch {outcome.error=error.localizedDescription;outcome.cancelled=Task.isCancelled || error is CancellationError}
        return outcome
    }
    private static func validateVisible(_ access:WorkProjectAccess,_ record:WorkMutation,_ lease:WorkMutationLease) throws {
        let visible=try job(access,record.id);defer {close(visible)}
        guard try directoryIdentity(visible)==directoryIdentity(lease.job) else {throw fail("Backup folder moved.")}
        var lock=stat(),visibleLock=stat()
        guard fstat(lease.lock,&lock)==0,fstatat(lease.container,"mutation.lock",&visibleLock,AT_SYMLINK_NOFOLLOW)==0,WorkDirectoryIdentity(lock)==WorkDirectoryIdentity(visibleLock) else {throw fail("Work mutation lock was replaced.")}
        let root=try access.open();close(root)
    }
    private static func verifyAfter(_ access:WorkProjectAccess,record:WorkMutation,proof:WorkPreparedMutation) throws {
        let root=try access.open();defer {close(root)}
        for slot in record.plan.targets {
            let current=try target(root,slot)?.1
            if slot.operation=="retire" {guard current==nil else {throw fail("Rolled-back new file reappeared: "+slot.path)}}
            else if slot.operation=="none" {guard current==slot.before else {throw fail("An unchanged file changed: "+slot.path)}}
            else {guard let current,let expected=proof.staged[slot.id],expected.matchesMoved(current) else {throw fail("Final file verification failed: "+slot.path)}}
        }
    }
    static func verify(_ access:WorkProjectAccess,record:WorkMutation) throws {
        let proof=try prepared(access,record),fd=try job(access,record.id);defer {close(fd)}
        guard let hash=record.receiptHash,UIWorkerContract.hash(try SourcePatchFiles.read(fd,"result.json",cap:32768))==hash else {throw fail("No matching completed mutation receipt.")}
        try verifyAfter(access,record:record,proof:proof)
    }
    static func rollbackTargets(_ access:WorkProjectAccess,application:WorkMutation,related:[WorkMutation]) throws -> [WorkMutationTarget] {
        let applied=try prepared(access,application),appFD=try job(access,application.id);defer {close(appFD)}
        let root=try access.open();defer {close(root)}
        let previous=try related.map {record -> (WorkMutation,WorkPreparedMutation) in guard record.plan.applyID==application.id,record.projectID==application.projectID else {throw fail("Recovery history differs.")};return (record,try prepared(access,record))}
        var result:[WorkMutationTarget]=[]
        for slot in application.plan.targets {
            let observed=try target(root,slot)?.1
            if slot.operation=="none" {
                result.append(WorkMutationTarget(id:slot.id,path:slot.path,baseHash:slot.baseHash,candidateHash:slot.candidateHash,parent:slot.parent,before:observed,operation:"none"));continue
            }
            guard let candidate=applied.staged[slot.id] else {throw fail("Applied candidate identity is missing.")}
            var operation=""
            if let observed {
                if slot.before?.matchesMoved(observed)==true {operation="none"}
                else if candidate.matchesMoved(observed) {
                    if let before=slot.before {guard let held=try inspect(appFD,"held-"+slot.id),before.matchesMoved(held.1) else {throw fail("Displaced original is missing or changed: "+slot.path)}}
                    operation=slot.before==nil ? "retire":"restore"
                }
                else if previous.contains(where:{$0.1.staged[slot.id]?.hash==slot.baseHash && $0.1.staged[slot.id]?.matchesMoved(observed)==true}) {operation="none"}
            } else {
                let candidateStillStaged=try inspect(appFD,"stage-"+slot.id).map {candidate.matchesMoved($0.1)} ?? false
                let heldOriginal=try inspect(appFD,"held-"+slot.id).map {slot.before?.matchesMoved($0.1)==true} ?? false
                var rollbackHeld=false,rollbackGap=false
                for (record,proof) in previous {
                    let fd=try job(access,record.id);defer {close(fd)}
                    let held=try inspect(fd,"held-"+slot.id).map {candidate.matchesMoved($0.1)} ?? false
                    rollbackHeld = rollbackHeld || held
                    let restoreStaged=try inspect(fd,"stage-"+slot.id).map {proof.staged[slot.id]?.matchesMoved($0.1)==true} ?? false
                    rollbackGap = rollbackGap || (held && restoreStaged)
                }
                if slot.before==nil,(candidateStillStaged || rollbackHeld) {operation="none"}
                if slot.before != nil,((candidateStillStaged && heldOriginal) || rollbackGap) {operation="restore"}
            }
            guard !operation.isEmpty else {throw fail("Rollback conflict; later edits, replacement or missing bytes must be kept: "+slot.path)}
            result.append(WorkMutationTarget(id:slot.id,path:slot.path,baseHash:slot.baseHash,candidateHash:slot.candidateHash,parent:slot.parent,before:observed,operation:operation))
        }
        guard result.contains(where:{$0.operation != "none"}) else {throw fail("All recorded paths are already original or safely retired. No rollback is needed.")};return result
    }
}
