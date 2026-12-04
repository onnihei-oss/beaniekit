import Foundation
import Darwin

public enum SourcePreviewContract {
    public static let sources = ["creative/SourcePreviewMain.swift", "creative/source_preview.py", "roundtable/live_service.py"]
    public static func hashes(root: URL) throws -> [String:String] {
        try Dictionary(uniqueKeysWithValues: sources.map { name in (name, UIWorkerContract.hash(try UIWorkerFiles.read(Workspace.script(name, inside: root), cap: 131_072))) })
    }
    public static func harness(root: URL, viewType: String) throws -> String {
        guard validType(viewType) else { throw SessionStoreError.invalid("Use a simple standalone SwiftUI View type, such as CandidateView.") }
        let data = try UIWorkerFiles.read(Workspace.script(sources[0], inside: root), cap: 16_384)
        guard let text = String(data: data, encoding: .utf8), text.components(separatedBy: "__BEANIEKIT_VIEW_TYPE__").count == 2 else { throw SessionStoreError.invalid("Trusted preview harness changed.") }
        return text.replacingOccurrences(of: "__BEANIEKIT_VIEW_TYPE__", with: viewType)
    }
    public static func validType(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard (1...64).contains(bytes.count), let first = bytes.first, (65...90).contains(first) else { return false }
        return bytes.dropFirst().allSatisfy { (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }
    }
    static func validHash(_ value: String) -> Bool { value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
}
public struct SourcePreviewBuild: Codable, Equatable, Identifiable, Sendable {
    public let version: Int
    public let id: UUID
    public var revision: Int
    public var updatedAt: Date
    public let source: SourcePatchJob
    public let viewType: String
    public let sources: [String:String]
    public let harnessHash: String
    public var state: String
    public var buildHash: String?
    public var message: String
    public var folder: String { "local-data/source-previews/" + id.uuidString }
    public var candidate: String { get throws { try SourcePatchProposal.decode(source.response).candidate(base: source.base) } }
    public var candidateHash: String { get throws { UIWorkerContract.hash(Data(try candidate.utf8)) } }
    public var patchHash: String { get throws { UIWorkerContract.hash(Data(try SourcePatchProposal.decode(source.response).patch(base: source.base, kind: source.kind).utf8)) } }
    public init(source: SourcePatchJob, viewType: String, sources: [String:String], harnessHash: String) throws {
        version = 1; id = UUID(); revision = 0; updatedAt = Date(); self.source = source; self.viewType = viewType; self.sources = sources; self.harnessHash = harnessHash
        state = "building"; message = ""; try validate()
    }
    public func validate() throws {
        try source.validate()
        guard version == 1, revision >= 0, revision < Int.max, updatedAt.timeIntervalSince1970.isFinite,
              source.state == "staged", source.kind == "swift", source.revision > 0,
              SourcePreviewContract.validType(viewType), Set(sources.keys) == Set(SourcePreviewContract.sources), sources.values.allSatisfy(SourcePreviewContract.validHash),
              SourcePreviewContract.validHash(harnessHash), ["building","built","failed","cancelled","interrupted"].contains(state),
              message.utf8.count <= 1024, buildHash.map(SourcePreviewContract.validHash) ?? true,
              (state == "built") == (buildHash != nil), try JSONEncoder().encode(self).count <= 131_072 else { throw SessionStoreError.invalid("Invalid source preview build record.") }
    }
}
public struct SourcePreviewReview: Identifiable, Sendable {
    public let id = UUID()
    public let attempt: SourcePreviewBuild
    public let candidate: String
    public let harness: String
    public let patch: String
}

public enum SourcePreviewFiles {
    static func folder(root: URL, id: UUID, create: Bool) throws -> Int32 {
        _ = try Workspace.validate(root.path)
        let rootFD = try SourcePatchFiles.directory(root); defer { close(rootFD) }
        let local = try SourcePatchFiles.child(rootFD,"local-data",create:create); defer { close(local) }
        let previews = try SourcePatchFiles.child(local,"source-previews",create:create); defer { close(previews) }
        return try SourcePatchFiles.child(previews,id.uuidString,create:create,exclusive:create)
    }
    static func read(root: URL, id: UUID, path: String, cap: Int) throws -> Data {
        let parts = path.split(separator:"/").map(String.init)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }), !path.hasPrefix("/") else { throw SessionStoreError.invalid("Invalid preview artifact path.") }
        var fd = try folder(root:root,id:id,create:false); defer { close(fd) }
        for part in parts.dropLast() { let next = try SourcePatchFiles.child(fd,part,create:false); close(fd); fd = next }
        return try SourcePatchFiles.read(fd,parts.last!,cap:cap)
    }
    static func request(root: URL, id: UUID, data: Data) throws -> URL {
        guard data.count <= 131_072 else { throw SessionStoreError.invalid("Preview request is too large.") }
        let fd = try folder(root:root,id:id,create:true); defer { close(fd) }
        try SourcePatchFiles.write(fd,"build-request.json",data)
        guard fsync(fd) == 0 else { throw SessionStoreError.invalid("Preview request could not be saved.") }
        return root.appendingPathComponent("local-data/source-previews/" + id.uuidString + "/build-request.json")
    }
    public static func verify(root: URL, attempt: SourcePreviewBuild) throws {
        try attempt.validate()
        guard attempt.state == "built", let buildHash = attempt.buildHash else { throw SessionStoreError.invalid("No completed source build to verify.") }
        struct Receipt: Decodable {
            let version: Int; let id: UUID; let sourceID: UUID; let sourceRevision: Int
            let sourceManifestHash: String; let candidateHash: String; let viewType: String
            let sources: [String:String]; let files: [String:String]
            let generatedCodeExecuted: Bool; let installed: Bool; let runtimeApprovalAvailable: Bool
        }
        let raw = try read(root:root,id:attempt.id,path:"build-receipt.json",cap:16_384)
        let receipt = try JSONDecoder().decode(Receipt.self,from:raw)
        let caps = ["SourcePreview.app/Contents/MacOS/SourcePreview":67_108_864,"SourcePreview.app/Contents/Info.plist":16_384,"SourcePreview.app/Contents/_CodeSignature/CodeResources":65_536,"Candidate.swift":24_576,"PreviewMain.swift":16_384,"compile.sb":16_384,"sign.sb":16_384,"preview.entitlements":4096,"build.log":8192,"compile-result.json":4096,"sign.log":8192,"signature-entitlements.plist":4096,"compiler-scratch.txt":256]
        guard UIWorkerContract.hash(raw) == buildHash, receipt.version == 1, receipt.id == attempt.id, receipt.sourceID == attempt.source.id, receipt.sourceRevision == attempt.source.revision,
              receipt.sourceManifestHash == attempt.source.manifestHash, receipt.candidateHash == (try attempt.candidateHash), receipt.viewType == attempt.viewType, receipt.sources == attempt.sources,
              Set(receipt.files.keys) == Set(caps.keys), receipt.files.values.allSatisfy(SourcePreviewContract.validHash),
              receipt.files["Candidate.swift"] == (try attempt.candidateHash), receipt.files["PreviewMain.swift"] == attempt.harnessHash,
              !receipt.generatedCodeExecuted, !receipt.installed, !receipt.runtimeApprovalAvailable else { throw SessionStoreError.invalid("Source preview provenance changed. Nothing was launched.") }
        let fd = try folder(root:root,id:attempt.id,create:false); defer { close(fd) }; var before = stat(), after = stat()
        guard fstat(fd,&before) == 0 else { throw SessionStoreError.invalid("Preview folder unavailable.") }
        for (path,cap) in caps {
            guard UIWorkerContract.hash(try read(root:root,id:attempt.id,path:path,cap:cap)) == receipt.files[path] else { throw SessionStoreError.invalid("Source preview bytes changed. Nothing was launched.") }
        }
        let visible = try folder(root:root,id:attempt.id,create:false); defer { close(visible) }
        guard fstat(visible,&after) == 0, before.st_dev == after.st_dev, before.st_ino == after.st_ino else { throw SessionStoreError.invalid("Source preview folder changed.") }
    }
}
