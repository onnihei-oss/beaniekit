import Foundation

/// Decides whether the Storage review screen may open the account's real home folders.
///
/// Test and fixture sessions must never reach the owner's Downloads, Documents or Code,
/// and must not create Guardian's Recovery folder in the real home. Every UI fixture
/// workspace lives in a temporary folder, and every fixture switch is an environment
/// variable, so either signal blocks home access.
public enum GuardianHomeAccess {
    static let fixturePrefixes = ["BEANIEKIT_FIXTURE", "BEANIEKIT_TEST", "BEANIEKIT_STORAGE_FIXTURE",
                                  "BEANIEKIT_STORAGE_NATIVE_FIXTURE", "BEANIEKIT_UI_FIXTURE"]

    /// Returns why home access is blocked, or nil when the real home may be used.
    public static func blockReason(root: String,
                                   environment: [String: String] = ProcessInfo.processInfo.environment,
                                   temporaryDirectory: String = NSTemporaryDirectory()) -> String? {
        if environment.keys.contains(where: { key in
            fixturePrefixes.contains(where: { key.hasPrefix($0) }) && !(environment[key] ?? "").isEmpty
        }) {
            return "Storage review is off in test and sample workspaces."
        }
        let trimmed = root.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return "Select a BeanieKit project folder in Settings first." }
        let path = URL(fileURLWithPath: trimmed).standardizedFileURL.resolvingSymlinksInPath().path + "/"
        var temporary = ["/tmp/", "/private/tmp/", "/var/folders/", "/private/var/folders/"]
        if !temporaryDirectory.isEmpty {
            let resolved = URL(fileURLWithPath: temporaryDirectory).standardizedFileURL.resolvingSymlinksInPath().path
            temporary.append(resolved.hasSuffix("/") ? resolved : resolved + "/")
        }
        if temporary.contains(where: { path.hasPrefix($0) }) {
            return "Storage review is off in test and sample workspaces."
        }
        return nil
    }

    /// Shows a home-relative path as `~/…` so screens and screenshots never print the account name.
    public static func display(_ path: String, home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> String {
        let base = home.hasSuffix("/") ? String(home.dropLast()) : home
        guard !base.isEmpty else { return path }
        if path == base { return "~" }
        if path.hasPrefix(base + "/") { return "~" + path.dropFirst(base.count) }
        return path
    }
}
