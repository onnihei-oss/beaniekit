import Foundation
import Darwin

public enum UIWorkerFiles {
    public static func read(_ url: URL, cap: Int) throws -> Data {
        guard url.standardizedFileURL.resolvingSymlinksInPath() == url.standardizedFileURL else { throw SessionStoreError.invalid("Redirected UI worker file.") }
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw SessionStoreError.invalid("UI worker file unavailable.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true); defer { try? handle.close() }
        var before = stat(), after = stat()
        guard fstat(fd, &before) == 0, before.st_mode & S_IFMT == S_IFREG, before.st_nlink == 1, before.st_size >= 0, before.st_size <= cap,
              let data = try handle.read(upToCount: cap + 1), data.count == before.st_size, fstat(fd, &after) == 0,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec, before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec, before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec else { throw SessionStoreError.invalid("UI worker file changed or is not a bounded regular file.") }
        return data
    }
    static func request(root: URL, id: UUID, action: String, data: Data) throws -> URL {
        guard ["stage", "build"].contains(action), data.count <= 16_384 else { throw SessionStoreError.invalid("Invalid UI worker request.") }
        let valid = try Workspace.validate(root.path)
        var fd = open(valid.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw SessionStoreError.invalid("Workspace unavailable.") }
        defer { close(fd) }
        for name in ["local-data", "ui-worker", id.uuidString] {
            let created = mkdirat(fd, name, 0o700)
            guard created == 0 || (errno == EEXIST && !(action == "stage" && name == id.uuidString)) else { throw SessionStoreError.invalid("Candidate folder already exists or is unavailable; no overwrite.") }
            let next = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard next >= 0 else { throw SessionStoreError.invalid("Candidate folder is redirected.") }
            close(fd); fd = next
        }
        let name = action + "-request.json"
        let file = openat(fd, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw SessionStoreError.invalid("This candidate attempt was consumed; no overwrite or retry.") }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true); defer { try? handle.close() }
        try handle.write(contentsOf: data); try handle.synchronize()
        return valid.appendingPathComponent("local-data/ui-worker/" + id.uuidString + "/" + name)
    }
}
