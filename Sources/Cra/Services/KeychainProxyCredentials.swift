import CraCore
import Foundation
import Security

enum ProxyCredentialStoreError: Error, Equatable {
    case saveFailed(OSStatus)
    case readFailed(OSStatus)
    case deleteFailed(OSStatus)
}

/// HTTP and HTTPS proxy passwords, one macOS Keychain item per exact proxy account. The account
/// string identifies the profile and endpoint but contains no password; Chromium's auth hook reads
/// the same item without copying credentials into URLs, logs, preferences or process arguments.
enum KeychainProxyCredentials {
    static func save(password: String, account: String) throws {
        let data = Data(password.utf8)
        let query = baseQuery(account: account)
        let status: OSStatus
        if try self.password(account: account) != nil {
            status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        } else {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            item[kSecAttrSynchronizable as String] = false
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ProxyCredentialStoreError.saveFailed(status) }
    }

    static func password(account: String) throws -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw ProxyCredentialStoreError.readFailed(status) }
        guard let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func has(account: String) throws -> Bool {
        var query = baseQuery(account: account)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return false }
        guard status == errSecSuccess else { throw ProxyCredentialStoreError.readFailed(status) }
        return result != nil
    }

    static func delete(account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ProxyCredentialStoreError.deleteFailed(status)
        }
    }

    /// Every account belonging to one profile, found from item attributes so changing endpoints
    /// never leaves an old password behind when the profile or proxy configuration is removed.
    static func accounts(profileKey: String) throws -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: ProxyCredentialKey.service,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw ProxyCredentialStoreError.readFailed(status) }
        let prefix = ProxyCredentialKey.profilePrefix(profileKey)
        return ((result as? [[String: Any]]) ?? []).compactMap { item in
            (item[kSecAttrAccount as String] as? String).flatMap { $0.hasPrefix(prefix) ? $0 : nil }
        }
    }

    static func deleteAll(profileKey: String) throws {
        for account in try accounts(profileKey: profileKey) {
            try delete(account: account)
        }
    }

    private static func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: ProxyCredentialKey.service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
        ]
    }
}
