import Foundation
import Darwin

public enum WorkBuildContract {
    public static let sources=["creative/work_build.py","creative/source_preview.py","roundtable/live_service.py"]
    public static func hashes(root:URL) throws -> [String:String] {
        try Dictionary(uniqueKeysWithValues:sources.map {($0,UIWorkerContract.hash(try UIWorkerFiles.read(Workspace.script($0,inside:root),cap:131072)))})
    }
}
public protocol WorkChecking: Sendable {
    func check(root:URL,attempt:WorkAttempt,record:WorkCheck,deadline:ExecutionDeadline) async throws -> String
}
public struct WorkBuildRunner: WorkChecking {
    public init() {}
    public func check(root:URL,attempt:WorkAttempt,record:WorkCheck,deadline:ExecutionDeadline) async throws -> String {
        try WorkBundleFiles.verify(root:root,attempt:attempt)
        let next=try MultiFileProposal.decode(attempt.response,files:attempt.files).candidates
        var request:[String:Any]=["version":1,"id":record.id.uuidString,"projectID":record.projectID.uuidString,"attemptID":record.attemptID.uuidString,"attemptRevision":record.attemptRevision,
                                  "taskID":record.taskID.uuidString,"scopeVersion":record.scopeVersion,"manifestHash":record.manifestHash,"plugin":record.plugin.rawValue,"sources":record.sources,
                                  "files":Dictionary(uniqueKeysWithValues:attempt.files.map {($0.path,UIWorkerContract.hash(Data(next[$0.id]!.utf8)))})]
        request.merge(try deadline.requestFields) {_,new in new}
        let data=try JSONSerialization.data(withJSONObject:request,options:[.sortedKeys]),fd=try WorkBundleFiles.directory(root:root,kind:"work-checks",id:record.id,create:true);defer {close(fd)}
        try SourcePatchFiles.write(fd,"request.json",data)
        let file=root.appendingPathComponent("local-data/work-checks/"+record.id.uuidString+"/request.json")
        let script=try Workspace.script("creative/work_build.py",inside:root)
        let result=await ScriptRunner.run(ProcessRequest(executable:PythonRuntime.executable,arguments:PythonRuntime.standard+[script.path,"--request",file.path,"--approved-sha256",UIWorkerContract.hash(data)],directory:root,
            environment:["PATH":"/usr/bin:/bin:/usr/sbin:/sbin","PYTHONDONTWRITEBYTECODE":"1","PYTHONNOUSERSITE":"1"],timeout:try deadline.remaining(),outputLimit:8192,isolatedProcessGroup:true))
        try Task.checkCancellation();_ = try deadline.remaining()
        guard result.status == .succeeded else {throw SessionStoreError.invalid("Local task check stopped (\(result.status.rawValue)). Inspect retained diagnostics; no retry, source apply or launch.")}
        return UIWorkerContract.hash(try SourcePatchFiles.read(fd,"receipt.json",cap:16384))
    }
}
public enum WorkCheckFiles {
    public static func log(root:URL,id:UUID) throws -> String {
        let fd=try WorkBundleFiles.directory(root:root,kind:"work-checks",id:id,create:false);defer {close(fd)}
        return String(decoding:try SourcePatchFiles.read(fd,"build.log",cap:8192),as:UTF8.self)
    }
    public static func verify(root:URL,attempt:WorkAttempt,record:WorkCheck) throws {
        try record.validate();try WorkBundleFiles.verify(root:root,attempt:attempt)
        guard ["built","reviewed"].contains(record.state),record.attemptID==attempt.id,record.attemptRevision==attempt.revision,record.projectID==attempt.projectID,
              record.taskID==attempt.task.id,record.scopeVersion==attempt.task.scopeVersion,record.manifestHash==attempt.manifestHash else {throw SessionStoreError.invalid("Check does not match this exact task/candidate.")}
        let fd=try WorkBundleFiles.directory(root:root,kind:"work-checks",id:record.id,create:false);defer {close(fd)}
        let raw=try SourcePatchFiles.read(fd,"receipt.json",cap:16384)
        struct Receipt:Decodable {let version:Int;let id:UUID;let projectID:UUID;let attemptID:UUID;let attemptRevision:Int;let taskID:UUID;let scopeVersion:Int;let manifestHash:String;let plugin:String;let sources:[String:String];let files:[String:String];let executed:Bool;let installed:Bool}
        let receipt=try JSONDecoder().decode(Receipt.self,from:raw)
        guard UIWorkerContract.hash(raw)==record.receiptHash,receipt.version==1,receipt.id==record.id,receipt.projectID==record.projectID,receipt.attemptID==record.attemptID,receipt.attemptRevision==record.attemptRevision,
              receipt.taskID==record.taskID,receipt.scopeVersion==record.scopeVersion,receipt.manifestHash==record.manifestHash,receipt.plugin==record.plugin.rawValue,receipt.sources==record.sources,!receipt.executed,!receipt.installed else {throw SessionStoreError.invalid("Task check receipt/provenance changed.")}
        let candidates=try MultiFileProposal.decode(attempt.response,files:attempt.files).candidates
        var expected=Dictionary(uniqueKeysWithValues:attempt.files.map {("input/"+$0.path,UIWorkerContract.hash(Data(candidates[$0.id]!.utf8)))})
        if record.plugin == .swiftLibrary {
            for (index,file) in attempt.files.filter({($0.path as NSString).pathExtension.lowercased()=="swift"}).sorted(by:{Array($0.path.utf8).lexicographicallyPrecedes(Array($1.path.utf8))}).enumerated() {expected["compile-units/"+String(index)+".swift"]=UIWorkerContract.hash(Data(candidates[file.id]!.utf8))}
        }
        let compile=[WorkPlugin.swiftLibrary,.cppLibrary].contains(record.plugin)
        let fixed=compile ? ["build.log","compile-result.json","compile.sb","compiler-scratch.txt","invocation.json","SourcePreview.app/Contents/MacOS/Candidate.dylib"] : ["build.log","findings.json"]
        for name in fixed {guard let hash=receipt.files[name] else {throw SessionStoreError.invalid("Required task check evidence is missing.")};expected[name]=hash}
        guard Set(receipt.files.keys)==Set(expected.keys),receipt.files.values.allSatisfy(SourcePreviewContract.validHash),expected==receipt.files,
              record.state==(compile ? "built":"reviewed") else {throw SessionStoreError.invalid("Unexpected task check outputs.")}
        for (path,hash) in receipt.files {
            guard UIWorkerContract.hash(try WorkBundleFiles.read(fd,path:path,cap:path.hasSuffix(".dylib") ? 67108864:262144))==hash else {throw SessionStoreError.invalid("Task check input/output bytes changed.")}
        }
        let visible=try WorkBundleFiles.directory(root:root,kind:"work-checks",id:record.id,create:false);defer {close(visible)};var a=stat(),b=stat()
        guard fstat(fd,&a)==0,fstat(visible,&b)==0,a.st_dev==b.st_dev,a.st_ino==b.st_ino else {throw SessionStoreError.invalid("Task check folder moved or changed.")}
    }
}
