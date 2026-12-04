import Foundation

/// Detects that the installed app was built from an older checkout than the one it runs engines from.
/// The app runs `roundtable/`, `guardian/` and `scripts/` from the checkout on every call, so a pull or merge
/// changes them under an older binary. `scripts/make-dev-app.sh` records the build commit in the bundle.
public enum EngineDrift {
    /// Info.plist key set by `scripts/make-dev-app.sh`.
    public static let commitKey = "BeanieKitSourceCommit"
    public static let message = "BeanieKit was built from an older checkout. Run `bash scripts/install-app.sh` to update."

    /// The checkout's current HEAD commit, read from `.git` without running git. Nil when it cannot be read
    /// plainly: no `.git`, a worktree or submodule (`.git` is a file), an unreadable or odd ref.
    public static func currentCommit(root: URL, fileManager: FileManager = .default) -> String? {
        let git = root.appendingPathComponent(".git")
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: git.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        guard let head = try? String(contentsOf: git.appendingPathComponent("HEAD"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if head.hasPrefix("ref:") {
            let ref = head.dropFirst(4).trimmingCharacters(in: .whitespaces)
            guard ref.hasPrefix("refs/"), !ref.contains("..") else { return nil }
            if let loose = try? String(contentsOf: git.appendingPathComponent(ref), encoding: .utf8) {
                let value = loose.trimmingCharacters(in: .whitespacesAndNewlines)
                return isCommit(value) ? value : nil
            }
            guard let packed = try? String(contentsOf: git.appendingPathComponent("packed-refs"), encoding: .utf8) else { return nil }
            for line in packed.split(separator: "\n") where !line.hasPrefix("#") && !line.hasPrefix("^") {
                let parts = line.split(separator: " ", maxSplits: 1)
                if parts.count == 2, parts[1].trimmingCharacters(in: .whitespaces) == ref, isCommit(String(parts[0])) { return String(parts[0]) }
            }
            return nil
        }
        return isCommit(head) ? head : nil
    }

    /// The notice to show, or nil. Nil when the app has no recorded commit (a `swift run` build), when the
    /// checkout's HEAD cannot be read, or when they match.
    public static func notice(builtCommit: String?, root: URL, fileManager: FileManager = .default) -> String? {
        guard let built = builtCommit?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), isCommit(built),
              let current = currentCommit(root: root, fileManager: fileManager)?.lowercased() else { return nil }
        return built == current ? nil : message
    }

    private static func isCommit(_ text: String) -> Bool {
        text.count >= 40 && text.count <= 64 && text.allSatisfy { $0.isHexDigit }
    }
}
