import XCTest
@testable import BeanieKitCore

final class LegacyPreferencesTests: XCTestCase {
    private func domain() -> (UserDefaults, String) {
        let name = "beaniekit.test.prefs." + UUID().uuidString
        return (UserDefaults(suiteName: name)!, name)
    }

    func testCopiesOnlyKnownMissingKeysOnceAndNeverWritesTheOldDomain() {
        let (new, newName) = domain()
        defer { new.removePersistentDomain(forName: newName) }
        let seeded: [String: Any] = ["bk.shell": "classic", "bk.screenEffects": "off", "roundtable.quota.codex": Data([1]),
                                     "unrelated.key": "x"]
        let fake = StubDefaults(domain: seeded)
        new.set("workbench", forKey: "bk.shell")
        let copied = LegacyPreferences.copyIfNeeded(bundleID: BKLog.subsystem, old: fake, new: new)
        XCTAssertEqual(copied, ["bk.screenEffects", "roundtable.quota.codex"])
        XCTAssertEqual(new.string(forKey: "bk.shell"), "workbench")
        XCTAssertNil(new.object(forKey: "unrelated.key"))
        XCTAssertEqual(LegacyPreferences.copyIfNeeded(bundleID: BKLog.subsystem, old: fake, new: new), [])
        XCTAssertEqual(fake.writes, 0)
    }

    func testTestBuildsNeverCopy() {
        let (new, newName) = domain()
        defer { new.removePersistentDomain(forName: newName) }
        let fake = StubDefaults(domain: ["bk.shell": "classic"])
        XCTAssertEqual(LegacyPreferences.copyIfNeeded(bundleID: "local.beaniekit.creative-acceptance", old: fake, new: new), [])
        XCTAssertNil(new.object(forKey: "bk.shell"))
        XCTAssertFalse(new.bool(forKey: LegacyPreferences.doneKey))
    }
}

/// Serves a fixed old domain without touching the real one, and counts any write.
private final class StubDefaults: UserDefaults {
    let domain: [String: Any]
    var writes = 0
    init(domain: [String: Any]) {
        self.domain = domain
        super.init(suiteName: "beaniekit.test.stub." + UUID().uuidString)!
    }
    override func persistentDomain(forName domainName: String) -> [String: Any]? { domain }
    override func set(_ value: Any?, forKey defaultName: String) { writes += 1 }
    override func removeObject(forKey defaultName: String) { writes += 1 }
}
