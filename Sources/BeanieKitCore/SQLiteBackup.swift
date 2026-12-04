import Foundation
import CSQLite

/// A consistent copy of an open SQLite database, taken with `VACUUM INTO` before a schema migration.
/// The copy goes to a `backups` folder beside the database and is never removed by BeanieKit.
public enum SQLiteBackup {
    public static func beforeMigration(_ db: OpaquePointer, database file: URL, fromVersion version: Int,
                                       now: Date = Date()) throws -> URL {
        let folder = file.deletingLastPathComponent().appendingPathComponent("backups", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        } catch let error as CocoaError where error.code == .fileWriteFileExists { }
        guard folder.resolvingSymlinksInPath() == folder.standardizedFileURL.resolvingSymlinksInPath(),
              (try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]))
                .map({ $0.isDirectory == true && $0.isSymbolicLink != true }) == true else {
            throw SessionStoreError.invalid("The backup folder must be a real folder. Existing data was kept.")
        }
        let stamp = ISO8601DateFormatter.string(from: now, timeZone: TimeZone(identifier: "UTC")!,
                                                formatOptions: [.withYear, .withMonth, .withDay, .withTime])
        let name = file.deletingPathExtension().lastPathComponent + "-v\(version)-" + stamp
        let target = folder.appendingPathComponent(name + ".sqlite")
        guard !FileManager.default.fileExists(atPath: target.path) else {
            throw SessionStoreError.invalid("A backup with this name already exists. Existing data was kept.")
        }
        let quoted = target.path.replacingOccurrences(of: "'", with: "''")
        guard sqlite3_exec(db, "VACUUM INTO '\(quoted)'", nil, nil, nil) == SQLITE_OK else {
            let message = String(cString: sqlite3_errmsg(db))
            throw SessionStoreError.invalid("Could not back up the database before upgrading it: \(message). Existing data was kept.")
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        BKLog.storage.notice("Backed up \(file.lastPathComponent, privacy: .public) v\(version) before migration")
        return target
    }
}
