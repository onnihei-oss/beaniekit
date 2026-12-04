import Darwin
import Foundation

private struct Request: Decodable {
    let action: Action
    let path: String
    let expectedTrash: TrashDirectory?
    let identity: [Int64]
}

private enum Action: String, Decodable {
    case preflight
    case trash
}

private struct TrashDirectory: Codable, Equatable {
    let path: String
    let device: Int32
    let inode: UInt64
}

private struct Receipt: Encodable {
    let directory: TrashDirectory
    let trash_path: String?
}

private func failure(_ code: Int32, _ message: String) -> NSError {
    NSError(domain: NSPOSIXErrorDomain, code: Int(code),
            userInfo: [NSLocalizedDescriptionKey: message])
}

private func directoryIdentity(_ url: URL, sourceDevice: Int32) throws -> TrashDirectory {
    var info = stat()
    let path = url.path
    guard lstat(path, &info) == 0 else {
        throw failure(errno, "The standard Trash directory is unavailable.")
    }
    guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(),
          info.st_dev == sourceDevice else {
        throw failure(EPERM, "The Trash directory must be owned by this user and on the staging volume.")
    }
    guard let canonical = realpath(path, nil) else {
        throw failure(errno, "The Trash directory could not be resolved.")
    }
    defer { free(canonical) }
    return TrashDirectory(path: String(cString: canonical), device: info.st_dev, inode: info.st_ino)
}

private func perform(_ request: Request) throws -> Receipt {
    let url = URL(fileURLWithPath: request.path)
    var info = stat()
    guard lstat(request.path, &info) == 0 else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
    let identity = [
        Int64(info.st_dev), Int64(info.st_ino), Int64(info.st_size),
        Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec),
        Int64(info.st_ctimespec.tv_sec) * 1_000_000_000 + Int64(info.st_ctimespec.tv_nsec),
        Int64(info.st_nlink)
    ]
    guard let resolved = realpath(request.path, nil) else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
    defer { free(resolved) }
    let staging = url.deletingLastPathComponent()
    let fixture = staging.deletingLastPathComponent()
    let slot = "^[a-f0-9]{32}-[0-9]{1,19}$"
    let isStaged = staging.lastPathComponent == "Recovery"
        && url.lastPathComponent.range(of: slot, options: .regularExpression) != nil
    let isDownloadPreflight = request.action == .preflight && staging.lastPathComponent == "Downloads"
    let inFixture = fixture.lastPathComponent.hasPrefix("guardian-fixture-") && (isStaged || isDownloadPreflight)
    // The signed-in user's own scope: a loose Downloads file for preflight, or an item staged in
    // its own folder under the app's recovery folder. The account record, not $HOME, names the home.
    var inHome = false
    if let account = getpwuid(getuid()), let directory = account.pointee.pw_dir,
       let canonical = realpath(directory, nil) {
        defer { free(canonical) }
        let home = String(cString: canonical)
        let recovery = home + "/Library/Application Support/BeanieKit/StorageReview/Recovery"
        let homeStaged = fixture.path == recovery
            && staging.lastPathComponent.range(of: slot, options: .regularExpression) != nil
        let homePreflight = request.action == .preflight && staging.path == home + "/Downloads"
        inHome = homeStaged || homePreflight
    }
    guard inFixture || inHome,
          info.st_uid == getuid(), info.st_nlink == 1, info.st_mode & S_IFMT == S_IFREG,
          identity == request.identity, String(cString: resolved) == request.path else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM),
                      userInfo: [NSLocalizedDescriptionKey: "The staged fixture did not match the approved item."])
    }
    let manager = FileManager.default
    let trash = try manager.url(for: .trashDirectory, in: .userDomainMask,
                                appropriateFor: nil, create: false)
    let directory = try directoryIdentity(trash, sourceDevice: info.st_dev)
    if request.action == .preflight {
        return Receipt(directory: directory, trash_path: nil)
    }
    guard request.expectedTrash == directory else {
        throw failure(EPERM, "The Trash directory changed since preflight.")
    }
    var destination: NSURL?
    try manager.trashItem(at: url, resultingItemURL: &destination)
    guard let destination, let path = destination.path, !path.isEmpty,
          let canonical = realpath(path, nil) else {
        throw failure(EIO, "The Trash location must be reconciled.")
    }
    defer { free(canonical) }
    let result = URL(fileURLWithPath: String(cString: canonical))
    guard try directoryIdentity(result.deletingLastPathComponent(), sourceDevice: info.st_dev)
        == directory else {
        throw failure(EIO, "The item moved to an unexpected Trash directory.")
    }
    return Receipt(directory: directory, trash_path: result.path)
}

do {
    guard let line = readLine(), line.utf8.count <= 8192 else { exit(2) }
    let request = try JSONDecoder().decode(Request.self, from: Data(line.utf8))
    let result = try perform(request)
    print(String(decoding: try JSONEncoder().encode(result), as: UTF8.self))
} catch {
    let problem = error as NSError
    var result = ["error": problem.localizedDescription, "domain": problem.domain, "code": String(problem.code)]
    if let cause = problem.userInfo[NSUnderlyingErrorKey] as? NSError {
        result["cause"] = "\(cause.domain) \(cause.code)"
    }
    if let data = try? JSONEncoder().encode(result) {
        print(String(decoding: data, as: UTF8.self))
    }
    exit(1)
}
