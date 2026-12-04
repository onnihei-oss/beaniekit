import XCTest
import Security
@testable import BeanieKitCore

/// Never touches the real Keychain: every Keychain call is injected.
final class OpenRouterKeyStoreTests: XCTestCase {
    private final class Recorder {
        var calls: [String] = []
        var added: [String: Any]?
        var deleteStatus: OSStatus = errSecSuccess
        var addStatus: OSStatus = errSecSuccess
    }
    private let key = "sk-or-v1-" + String(repeating: "0123456789abcdef", count: 4)

    private func save(_ raw: String, replace: Bool, presence: OpenRouterKeyStore.Presence, _ r: Recorder) throws {
        try OpenRouterKeyStore.save(raw, replace: replace, presence: { presence },
            delete: { query in r.calls.append("delete"); XCTAssertNil((query as NSDictionary)[kSecValueData as String]); return r.deleteStatus },
            add: { item in r.calls.append("add"); r.added = item as? [String: Any]; return r.addStatus })
    }

    func testValidation() {
        XCTAssertEqual(OpenRouterKeyStore.validated("  \(key)\n"), key)
        XCTAssertNil(OpenRouterKeyStore.validated(""))
        XCTAssertNil(OpenRouterKeyStore.validated("sk-ant-" + String(repeating: "a", count: 40)))
        XCTAssertNil(OpenRouterKeyStore.validated("sk-or-short"))
        XCTAssertNil(OpenRouterKeyStore.validated("sk-or-v1-abc def ghi jkl mno pqr"))
        XCTAssertNil(OpenRouterKeyStore.validated("sk-or-v1-" + String(repeating: "é", count: 20)))
        XCTAssertNil(OpenRouterKeyStore.validated("sk-or-" + String(repeating: "a", count: 400)))
    }

    func testInvalidKeyTouchesNothing() {
        let r = Recorder()
        XCTAssertThrowsError(try save("not a key", replace: true, presence: .present, r)) {
            XCTAssertEqual($0 as? OpenRouterKeyStore.SaveError, .invalidKey)
        }
        XCTAssertEqual(r.calls, [])
    }

    func testNewKeyIsAddedWithServiceAccountAndLabel() throws {
        let r = Recorder()
        try save(key, replace: false, presence: .absent, r)
        XCTAssertEqual(r.calls, ["add"])
        let item = try XCTUnwrap(r.added)
        XCTAssertEqual(item[kSecAttrService as String] as? String, "BeanieKit OpenRouter")
        XCTAssertEqual(item[kSecAttrAccount as String] as? String, "openrouter")
        XCTAssertEqual(item[kSecValueData as String] as? Data, Data(key.utf8))
    }

    func testExistingKeyNeedsConfirmationThenIsReplaced() throws {
        let r = Recorder()
        XCTAssertThrowsError(try save(key, replace: false, presence: .present, r)) {
            XCTAssertEqual($0 as? OpenRouterKeyStore.SaveError, .needsConfirmation)
        }
        XCTAssertEqual(r.calls, [], "nothing changes before the owner confirms")
        try save(key, replace: true, presence: .present, r)
        XCTAssertEqual(r.calls, ["delete", "add"])
        // An unknown presence is treated like an existing key: confirm first.
        let unknown = Recorder()
        XCTAssertThrowsError(try save(key, replace: false, presence: .unknown(-1), unknown))
        XCTAssertEqual(unknown.calls, [])
    }

    func testKeychainFailuresAreReportedWithoutTheKey() {
        let r = Recorder(); r.deleteStatus = errSecAuthFailed
        XCTAssertThrowsError(try save(key, replace: true, presence: .present, r)) { error in
            XCTAssertEqual(error as? OpenRouterKeyStore.SaveError, .keychain(errSecAuthFailed))
            XCTAssertFalse(error.localizedDescription.contains("sk-or"))
        }
        XCTAssertEqual(r.calls, ["delete"], "a failed delete never adds a second item")
        // Review item 8: the old key was deleted but the new one was not added; the message says so.
        let r2 = Recorder(); r2.addStatus = errSecIO
        XCTAssertThrowsError(try save(key, replace: true, presence: .present, r2)) { error in
            XCTAssertEqual(error as? OpenRouterKeyStore.SaveError, .removedNotSaved(errSecIO))
            XCTAssertTrue(error.localizedDescription.contains("No key is saved now"))
        }
        let a = Recorder(); a.addStatus = errSecDuplicateItem
        XCTAssertThrowsError(try save(key, replace: false, presence: .absent, a)) {
            XCTAssertEqual($0 as? OpenRouterKeyStore.SaveError, .keychain(errSecDuplicateItem))
        }
    }
}
