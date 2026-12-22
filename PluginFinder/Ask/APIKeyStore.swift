import Foundation
import Security

/// The Claude API key, kept in the login Keychain as a generic password. Never written to
/// UserDefaults or logs.
nonisolated struct APIKeyStore: Sendable {
    let service: String
    let account: String

    static let claude = APIKeyStore(service: "com.gabrielacevedo.pluginfinder.claude", account: "api-key")

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    func read() -> String? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let key = String(data: data, encoding: .utf8)?.nilIfBlank
        else { return nil }
        return key
    }

    var hasKey: Bool { read() != nil }

    /// Saves or replaces the key; a blank key removes it.
    @discardableResult
    func save(_ key: String) -> Bool {
        guard let key = key.nilIfBlank, let data = key.data(using: .utf8) else { return delete() }
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return true }
        guard update == errSecItemNotFound else { return false }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    func delete() -> Bool {
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
