import Foundation

/// Named tables the owner chose to keep, stored as one small JSON file in the workspace's `local-data/roundtable/`.
/// It holds seat definitions only: no question, no answer and no key. Writes are atomic and refuse a link in place
/// of the folder or the file.
public enum TableSavedTables {
    public static let maxTables = 50
    public static let fileName = "saved-tables.json"

    private static func folder(_ root: URL) -> URL {
        root.appendingPathComponent("local-data", isDirectory: true).appendingPathComponent("roundtable", isDirectory: true)
    }
    public static func file(root: URL) -> URL { folder(root).appendingPathComponent(fileName) }

    private static func refuseLinks(_ urls: [URL]) throws {
        for url in urls where FileManager.default.fileExists(atPath: url.path) {
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                throw SessionStoreError.invalid("\(url.lastPathComponent) is a link; saved tables were not touched.")
            }
        }
    }

    public static func load(root: URL) throws -> [String: TableSetup] {
        let url = file(root: root)
        try refuseLinks([folder(root), url])
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        let data = try Data(contentsOf: url)
        guard data.count <= 2_000_000 else { throw SessionStoreError.invalid("The saved tables file is too large to read.") }
        let tables = try JSONDecoder().decode([String: TableSetup].self, from: data)
        guard tables.count <= maxTables else { throw SessionStoreError.invalid("The saved tables file holds too many tables.") }
        for (name, setup) in tables {
            guard !name.isEmpty, name.utf8.count <= 60 else { throw SessionStoreError.invalid("A saved table has an invalid name.") }
            try setup.validate()
        }
        return tables
    }

    public static func save(_ tables: [String: TableSetup], root: URL) throws {
        guard tables.count <= maxTables else { throw SessionStoreError.invalid("Keep at most \(maxTables) saved tables.") }
        let dir = folder(root)
        try refuseLinks([dir.deletingLastPathComponent(), dir, file(root: root)])
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try refuseLinks([dir, file(root: root)])
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(tables).write(to: file(root: root), options: [.atomic])
    }
}
