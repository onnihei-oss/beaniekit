import Foundation

/// The bundle id changed in M2 (`local.beaniekit.sprint0` to the final id), which starts a new preferences
/// domain. This copies BeanieKit's own few settings across once. The old domain is only read, never changed.
public enum LegacyPreferences {
    public static let oldDomain = "local.beaniekit.sprint0"
    public static let doneKey = "bk.legacyPreferencesCopied"
    static let keys = ["bk.shell", WorkbenchScreenEffects.defaultsKey, LiveExecutables.claudePathKey]
    static let prefixes = ["roundtable.quota."]

    /// Runs only in the app with the final bundle id, so test builds never pick up the owner's settings.
    @discardableResult
    public static func copyIfNeeded(bundleID: String? = Bundle.main.bundleIdentifier,
                                    old: UserDefaults? = UserDefaults(suiteName: oldDomain),
                                    new: UserDefaults = .standard) -> [String] {
        guard bundleID == BKLog.subsystem, !new.bool(forKey: doneKey) else { return [] }
        var copied: [String] = []
        for (key, value) in old?.persistentDomain(forName: oldDomain) ?? [:]
        where (keys.contains(key) || prefixes.contains(where: key.hasPrefix)) && new.object(forKey: key) == nil {
            new.set(value, forKey: key)
            copied.append(key)
        }
        new.set(true, forKey: doneKey)
        BKLog.app.notice("Copied \(copied.count, privacy: .public) settings from the old bundle id")
        return copied.sorted()
    }
}
