import Foundation
import CryptoKit
import Darwin

/// The Workbench palette (design/tokens.json): panes, ink and the state colours. Colour marks state only.
public enum WorkshopPalette {
    public static let colors = [("Ground", "171A26"), ("Rail", "131521"), ("Surface", "1E2232"), ("Raised", "272C3F"),
                                ("Line", "343A50"), ("Ink", "F5EAD4"), ("Ink 2", "C3BCAA"), ("Mute", "A9A493"),
                                ("Needs you", "E2B44C"), ("Running", "65C9BC"), ("Roundtable", "F08770"), ("Failed", "FF6369")]
    /// The theme id new kits record, and the earlier one that saved kits still carry.
    public static let theme = "workbench-v1"
    public static let acceptedThemes: Set<String> = ["workbench-v1", "workshop-v1"]
}
public struct CreativeKitRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let created: Date
    public let version: Int
    public let theme: String
    public let ownerReview: String
    public let hashes: [String: String]
    public var folder: String { "local-data/creative-kits/" + id.uuidString }
}
public struct CreativeKitReview: Identifiable, Sendable {
    public let id: UUID
    public let record: CreativeKitRecord
    public let brief: String
    public let palette: String
    public let portraitBytes: Int
    fileprivate let files: [String: Data]
}

/// Fixed local reference output, independent of model execution. No model text is executed.
/// Permission exists only in this actor's memory and is consumed before any filesystem effect.
public actor CreativeKitStore {
    private let root: URL
    private var pending: CreativeKitReview?
    public init(root: URL) { self.root = root }
    public func revoke(_ id: UUID? = nil) { if id == nil || pending?.id == id { pending = nil } }
    public func review(brief: String, portrait: Data) throws -> CreativeKitReview {
        pending = nil
        _ = try Workspace.validate(root.path)
        guard !brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, brief.utf8.count <= 2048,
              portrait.count > 8, portrait.count <= 4_194_304,
              portrait.prefix(8) == Data([137,80,78,71,13,10,26,10]) else {
            throw SessionStoreError.invalid("Use a brief of 1–2048 UTF-8 bytes and the bundled PNG (up to 4 MiB).")
        }
        let paletteData = try JSONSerialization.data(withJSONObject: ["theme": WorkshopPalette.theme, "colors": Dictionary(uniqueKeysWithValues: WorkshopPalette.colors.map { ($0.0, "#" + $0.1) })], options: [.prettyPrinted, .sortedKeys])
        // A code fence longer than any user fence keeps the supplied brief literal Markdown data.
        let fence = String(repeating: "`", count: max(3, brief.split(whereSeparator: { $0 != "`" }).map(\.count).max().map { $0 + 1 } ?? 3))
        let text = "# BeanieKit · UI + Harri design reference\n\nOwner review: pending. Candidate artwork and palette, not an approved final design.\n\n## Your brief (literal text)\n\n" + fence + "text\n" + brief + "\n" + fence + "\n\n## Design direction\n\nCalm Workbench: dark blue-grey panes, cream ink, square keys with a hard bottom edge, Atkinson Hyperlegible text at 12 pt or larger and pixel type only for page titles. Colour marks state only: needs you, running, failed. Harri is a small pixel-art wizard with a pointed hat and a staff; he reports and never acts.\n\n## Build and check\n\n- Use native SwiftUI. Preserve exact approvals, errors, cancellation and truthful progress.\n- Keep the help dock compact. Hidden-avatar and static modes retain all help.\n- Check wide and compact windows, keyboard focus, long content and empty/error states.\n- Review contrast and small-size character readability before accepting the art.\n\n## Provenance and limits\n\nPortrait: built-in image generation using the owner's supplied Harri concepts, 2026-10-24. Bundled candidate v1. This kit is fixed local reference output; no model, external editor, project editing or animation was run by building it. Model proposals require their own separate one-use approval.\n"
        let files = ["brief.md": Data(text.utf8), "palette.json": paletteData, "Butler.png": portrait]
        let record = CreativeKitRecord(id: UUID(), created: Date(), version: 1, theme: WorkshopPalette.theme, ownerReview: "pending", hashes: files.mapValues(Self.hash))
        let value = CreativeKitReview(id: record.id, record: record, brief: text, palette: String(decoding: paletteData, as: UTF8.self), portraitBytes: portrait.count, files: files)
        pending = value; return value
    }
    public func approve(_ review: CreativeKitReview) throws -> CreativeKitRecord {
        guard let allowed = pending, allowed.id == review.id else { throw SessionStoreError.invalid("Review this kit again; its one-use approval is unavailable.") }
        pending = nil
        try Task.checkCancellation()
        let directory = try openKits(create: true); defer { close(directory) }
        guard try names(in: directory).count < 200 else { throw failure("This preview supports 200 kit folders. Existing kits were retained.") }
        guard mkdirat(directory, allowed.id.uuidString, 0o700) == 0 else { throw failure("A new kit folder could not be created. Existing output was retained.") }
        let kit = openat(directory, allowed.id.uuidString, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard kit >= 0 else { throw failure("The new kit folder is unavailable.") }; defer { close(kit) }
        for name in allowed.files.keys.sorted() {
            try Task.checkCancellation()
            let data = allowed.files[name]!
            try write(data, name: name, directory: kit)
            guard Self.hash(try read(name, directory: kit, cap: 4_194_304)) == allowed.record.hashes[name] else { throw failure("Kit verification failed; partial output was retained.") }
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try write(encoder.encode(allowed.record), name: "manifest.json", directory: kit)
        guard fsync(kit) == 0, fsync(directory) == 0 else { throw failure("Kit directory sync failed; output was retained. Review files before reuse.") }
        return allowed.record
    }
    public func history() throws -> [CreativeKitRecord] {
        let directory = try openKits(create: false); defer { close(directory) }
        var result: [CreativeKitRecord] = []
        for name in try names(in: directory) {
            let kit = openat(directory, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard kit >= 0 else { continue }; defer { close(kit) }
            // Only complete, independently rechecked reference kits are presented as saved.
            guard let data = try? read("manifest.json", directory: kit, cap: 8192),
                  let record = try? JSONDecoder().decode(CreativeKitRecord.self, from: data),
                  record.id.uuidString == name, record.version == 1, WorkshopPalette.acceptedThemes.contains(record.theme), record.ownerReview == "pending",
                  Set(record.hashes.keys) == Set(["brief.md", "palette.json", "Butler.png"]) else { continue }
            let valid = record.hashes.allSatisfy { name, hash in
                guard let file = try? read(name, directory: kit, cap: 4_194_304) else { return false }
                return Self.hash(file) == hash
            }
            if valid { result.append(record) }
        }
        return result.sorted { $0.created > $1.created }
    }
    private func names(in directory: Int32) throws -> [String] {
        guard let stream = fdopendir(dup(directory)) else { throw failure("Cannot read the local kit library.") }
        defer { closedir(stream) }
        var names: [String] = []
        while let entry = readdir(stream) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: 1024) { String(cString: $0) }
            }
            guard UUID(uuidString: name)?.uuidString == name else { continue }
            names.append(name)
            guard names.count <= 200 else { throw failure("Kit library exceeds this preview's 200-folder limit. Files were retained.") }
        }
        return names
    }
    private static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    private func failure(_ message: String) -> SessionStoreError { .invalid(message) }
    private func openKits(create: Bool) throws -> Int32 {
        let valid = try Workspace.validate(root.path)
        var fd = open(valid.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw failure("Workspace unavailable.") }
        do {
            for name in ["local-data", "creative-kits"] {
                if create && mkdirat(fd, name, 0o700) != 0 && errno != EEXIST { throw failure("Cannot create the local kit library.") }
                let next = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard next >= 0 else { throw failure(create ? "Kit library is missing or redirected." : "No readable kit library yet.") }
                close(fd); fd = next
                var info = stat()
                guard fstat(fd, &info) == 0, info.st_uid == getuid() else { throw failure("Kit library must belong to the current user.") }
            }
            return fd
        } catch { close(fd); throw error }
    }
    private func write(_ data: Data, name: String, directory: Int32) throws {
        let fd = openat(directory, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw failure("Cannot create \(name); no file was overwritten. Partial output was retained.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true); defer { try? handle.close() }
        try handle.write(contentsOf: data); try handle.synchronize()
    }
    private func read(_ name: String, directory: Int32, cap: Int) throws -> Data {
        let fd = openat(directory, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw failure("Kit file unavailable.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true); defer { try? handle.close() }
        var before = stat(); var after = stat()
        guard fstat(fd, &before) == 0, before.st_mode & S_IFMT == S_IFREG, before.st_nlink == 1,
              before.st_uid == getuid(), before.st_size >= 0, before.st_size <= cap,
              let data = try handle.read(upToCount: cap + 1), data.count == before.st_size,
              fstat(fd, &after) == 0, before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec, before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec, before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec else {
            throw failure("Kit file changed, is oversized or is redirected.")
        }
        return data
    }
}
