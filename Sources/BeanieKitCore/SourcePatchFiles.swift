import Foundation
import Darwin

/// Only fixed artifact names under an exclusive UUID directory. Pinned openat
/// traversal refuses links; the selected original is never opened for writing.
public enum SourcePatchFiles {
    private static func invalid() -> SessionStoreError { .invalid("Source patch storage is unavailable, redirected, linked or changed. Existing files were kept.") }
    static func directory(_ url: URL) throws -> Int32 {
        var path = url.path
        guard url.isFileURL, path.hasPrefix("/"), !path.contains("\0"), !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { throw invalid() }
        for name in ["tmp", "var", "etc"] where path.hasPrefix("/" + name + "/") {
            var s = stat(); let alias = "/" + name
            let target = try? FileManager.default.destinationOfSymbolicLink(atPath: alias)
            guard lstat(alias, &s) == 0, s.st_uid == 0, s.st_mode & S_IFMT == S_IFLNK,
                  target == "private/" + name || target == "/private/" + name else { throw invalid() }
            path = "/private/" + name + String(path.dropFirst(alias.count))
        }
        var fd = open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw invalid() }
        do {
            for part in path.split(separator: "/") {
                let next = openat(fd, String(part), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard next >= 0 else { throw invalid() }; close(fd); fd = next
            }
            return fd
        } catch { close(fd); throw error }
    }
    static func child(_ parent: Int32, _ name: String, create: Bool, exclusive: Bool = false) throws -> Int32 {
        if create, mkdirat(parent, name, 0o700) != 0, exclusive || errno != EEXIST { throw invalid() }
        let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw invalid() }; var s = stat()
        guard fstat(fd, &s) == 0, s.st_uid == geteuid(), s.st_mode & 0o022 == 0 else { close(fd); throw invalid() }
        return fd
    }
    private static func folder(root: URL, job: SourcePatchJob, create: Bool) throws -> Int32 {
        // Validation checks the chosen workspace markers; traversal itself never resolves user links.
        _ = try Workspace.validate(root.path)
        let parent = try directory(root); defer { close(parent) }
        let local = try child(parent, "local-data", create: create); defer { close(local) }
        let worker = try child(local, "source-worker", create: create); defer { close(worker) }
        return try child(worker, job.id.uuidString, create: create, exclusive: create)
    }
    private static func stamp(_ s: stat) -> [Int64] { [Int64(s.st_dev),Int64(s.st_ino),s.st_size,Int64(s.st_nlink),Int64(s.st_mode),Int64(s.st_mtimespec.tv_sec),Int64(s.st_mtimespec.tv_nsec),Int64(s.st_ctimespec.tv_sec),Int64(s.st_ctimespec.tv_nsec)] }
    static func read(_ fd: Int32, _ name: String, cap: Int) throws -> Data {
        let file = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { throw invalid() }; defer { close(file) }; var a = stat(), b = stat()
        guard fstat(file, &a) == 0, a.st_mode & S_IFMT == S_IFREG, a.st_nlink == 1, a.st_size >= 0, a.st_size <= cap else { throw invalid() }
        let copy = dup(file); guard copy >= 0 else { throw invalid() }
        let h = FileHandle(fileDescriptor: copy, closeOnDealloc: true); defer { try? h.close() }
        let data = try h.read(upToCount: cap + 1) ?? Data()
        guard data.count == a.st_size, fstat(file, &b) == 0, stamp(a) == stamp(b), fstatat(fd, name, &b, AT_SYMLINK_NOFOLLOW) == 0, stamp(a) == stamp(b) else { throw invalid() }
        return data
    }
    static func write(_ fd: Int32, _ name: String, _ data: Data) throws {
        try Task.checkCancellation()
        let file = openat(fd, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw invalid() }; defer { close(file) }
        try data.withUnsafeBytes { raw in
            var written = 0
            while written < raw.count {
                let count = Darwin.write(file, raw.baseAddress!.advanced(by: written), raw.count - written)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw invalid() }; written += count
            }
        }
        guard fsync(file) == 0 else { throw invalid() }
    }
    private struct Manifest: Codable, Equatable {
        let version: Int; let jobID: UUID; let kind: String; let model: TeamModel
        let briefSHA256: String; let responseSHA256: String; let files: [String: String]
    }
    private static func material(_ job: SourcePatchJob) throws -> ([String: Data], Data) {
        try job.validate()
        let proposal = try SourcePatchProposal.decode(job.response)
        let files = ["base." + job.kind: Data(job.base.utf8), "candidate." + job.kind: Data(try proposal.candidate(base: job.base).utf8), "change.patch": Data(try proposal.patch(base: job.base, kind: job.kind).utf8)]
        let manifest = Manifest(version: 1, jobID: job.id, kind: job.kind, model: job.model, briefSHA256: UIWorkerContract.hash(Data(job.brief.utf8)), responseSHA256: UIWorkerContract.hash(Data(job.response.utf8)), files: files.mapValues(UIWorkerContract.hash))
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return (files, try encoder.encode(manifest))
    }
    public static func stage(root: URL, job: SourcePatchJob) throws -> String {
        guard job.state == "staging" else { throw invalid() }
        let (files,manifest) = try material(job), fd = try folder(root: root, job: job, create: true); defer { close(fd) }
        for name in files.keys.sorted() { try write(fd, name, files[name]!) }
        try write(fd, "manifest.json", manifest); guard fsync(fd) == 0 else { throw invalid() }
        for (name,data) in files { guard try read(fd, name, cap: 65_536) == data else { throw invalid() } }
        guard try read(fd, "manifest.json", cap: 4096) == manifest else { throw invalid() }
        // Ensure this pinned folder still occupies the visible path.
        let visible = try folder(root: root, job: job, create: false); defer { close(visible) }
        var a = stat(), b = stat(); guard fstat(fd, &a) == 0, fstat(visible, &b) == 0, a.st_dev == b.st_dev, a.st_ino == b.st_ino else { throw invalid() }
        return UIWorkerContract.hash(manifest)
    }
    public static func verify(root: URL, job: SourcePatchJob) throws {
        guard job.state == "staged" else { throw invalid() }
        let (files,expected) = try material(job), fd = try folder(root: root, job: job, create: false); defer { close(fd) }
        let manifest = try read(fd, "manifest.json", cap: 4096)
        guard manifest == expected, UIWorkerContract.hash(manifest) == job.manifestHash else { throw invalid() }
        for (name,data) in files { guard try read(fd, name, cap: 65_536) == data else { throw invalid() } }
        let visible = try folder(root: root, job: job, create: false); defer { close(visible) }
        var a = stat(), b = stat(); guard fstat(fd, &a) == 0, fstat(visible, &b) == 0, a.st_dev == b.st_dev, a.st_ino == b.st_ino else { throw invalid() }
    }
}
