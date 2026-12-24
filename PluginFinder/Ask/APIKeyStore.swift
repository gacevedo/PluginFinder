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

    /// What a Keychain read found. A failed read (a denied prompt, a locked Keychain, an access
    /// list that no longer matches after an ad-hoc re-sign) is not the same as no saved key.
    enum Lookup: Equatable, Sendable {
        case found(String)
        case missing
        case failed(OSStatus)

        var key: String? {
            if case .found(let key) = self { return key }
            return nil
        }
    }

    func lookup() -> Lookup {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return Self.lookup(status: status, data: result as? Data)
    }

    static func lookup(status: OSStatus, data: Data?) -> Lookup {
        switch status {
        case errSecSuccess:
            guard let key = data.flatMap({ String(data: $0, encoding: .utf8) })?.nilIfBlank else { return .missing }
            return .found(key)
        case errSecItemNotFound:
            return .missing
        default:
            return .failed(status)
        }
    }

    func read() -> String? { lookup().key }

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
