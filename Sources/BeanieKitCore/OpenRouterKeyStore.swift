import Foundation
import Security

/// Saves the OpenRouter key from inside the app, so the app creates (and owns) the Keychain item and macOS does not
/// ask again while the app's signature stays the same. Never returns, logs or displays the key.
public enum OpenRouterKeyStore {
    public enum Presence: Equatable, Sendable { case present, absent, unknown(Int32) }

    public enum SaveError: Error, Equatable, LocalizedError, Sendable {
        case invalidKey
        /// A key is already saved and the owner has not confirmed replacing it.
        case needsConfirmation
        case keychain(Int32)
        /// The old key was deleted but the new one could not be added: no key is saved now.
        case removedNotSaved(Int32)
        public var errorDescription: String? {
            switch self {
            case .invalidKey: return "That doesn't look like an OpenRouter key. Keys start with sk-or- and have no spaces."
            case .needsConfirmation: return "An OpenRouter key is already saved. Confirm to replace it."
            case .keychain(let status): return "The Keychain did not save the key (OSStatus \(status)). Nothing was changed."
            case .removedNotSaved(let status): return "The old key was removed, but the new one could not be saved (OSStatus \(status)). No key is saved now. Paste it again and save."
            }
        }
    }

    /// The trimmed key when it looks like an OpenRouter key: starts with "sk-or-", printable ASCII, no whitespace,
    /// 20 to 400 bytes. Anything else is refused before the Keychain is touched.
    public static func validated(_ raw: String) -> String? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasPrefix("sk-or-"), (20...400).contains(key.utf8.count),
              key.utf8.allSatisfy({ (0x21...0x7E).contains($0) }) else { return nil }
        return key
    }

    /// Whether the item exists, without reading its secret (attributes only, never a dialog).
    public static func presence() -> Presence {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: OpenRouterKeychain.service,
                                    kSecAttrAccount as String: OpenRouterKeychain.account,
                                    kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
                                    kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail]
        var item: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &item) {
        case errSecSuccess, errSecInteractionNotAllowed, errSecAuthFailed: return .present
        case errSecItemNotFound: return .absent
        case let status: return .unknown(status)
        }
    }

    /// Saves the key. With an existing item, `replace` must be true (the owner confirmed); the old item is deleted and
    /// a new one added, so this app becomes its creator. macOS may ask once to delete an item another tool created.
    public static func save(_ raw: String, replace: Bool,
                            presence: () -> Presence = presence,
                            delete: (CFDictionary) -> OSStatus = SecItemDelete,
                            add: (CFDictionary) -> OSStatus = { SecItemAdd($0, nil) }) throws {
        guard let key = validated(raw) else { throw SaveError.invalidKey }
        let identity: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                       kSecAttrService as String: OpenRouterKeychain.service,
                                       kSecAttrAccount as String: OpenRouterKeychain.account]
        let existing = presence()
        if existing != .absent {
            guard replace else { throw SaveError.needsConfirmation }
            let status = delete(identity as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw SaveError.keychain(status) }
        }
        var item = identity
        item[kSecAttrLabel as String] = OpenRouterKeychain.service
        item[kSecValueData as String] = Data(key.utf8)
        let status = add(item as CFDictionary)
        guard status == errSecSuccess else { throw existing != .absent ? SaveError.removedNotSaved(status) : SaveError.keychain(status) }
    }
}
