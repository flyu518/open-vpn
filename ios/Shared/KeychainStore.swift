import Foundation
import Security

enum KeychainStore {
    private static var accessGroup: String? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "KeychainAccessGroup") as? String else {
            return nil
        }
        let trimmed = group.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("."), !trimmed.hasPrefix(".") else {
            return nil
        }
        return trimmed
    }

    static func save(_ credentials: VPNCredentials, profileID: String) throws {
        let data = try JSONEncoder().encode(credentials)
        var query = baseQuery(account: profileID)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        SecItemDelete(baseQuery(account: profileID) as CFDictionary)
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw keychainError(status, operation: "保存凭据")
        }
    }

    static func load(profileID: String) throws -> VPNCredentials? {
        var query = baseQuery(account: profileID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = result as? Data else {
            throw keychainError(status, operation: "读取凭据")
        }
        return try JSONDecoder().decode(VPNCredentials.self, from: data)
    }

    static func delete(profileID: String) throws {
        let status = SecItemDelete(baseQuery(account: profileID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw keychainError(status, operation: "删除凭据")
        }
    }

    static func migrateLegacy(to profileID: String) throws {
        guard profileID != OpenVPNAppGroup.legacyKeychainAccount else {
            return
        }
        guard let legacy = try load(profileID: OpenVPNAppGroup.legacyKeychainAccount) else {
            return
        }
        try save(legacy, profileID: profileID)
        try delete(profileID: OpenVPNAppGroup.legacyKeychainAccount)
    }

    private static func baseQuery(account: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: OpenVPNAppGroup.keychainService,
            kSecAttrAccount as String: account
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        return query
    }

    private static func keychainError(_ status: OSStatus, operation: String) -> NSError {
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "状态码 \(status)"
        return openVPNError("\(operation)失败：\(message)")
    }
}
