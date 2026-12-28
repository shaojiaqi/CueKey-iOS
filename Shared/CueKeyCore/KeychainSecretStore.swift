import Foundation
import Security

/// Encrypted Keychain storage for API keys shared across Main App & Keyboard Extension via Keychain Access Group.
/// Security invariant: API keys are NEVER written to UserDefaults, plist, or backup JSON.
public final class KeychainSecretStore: @unchecked Sendable {
    public static let defaultService = "com.shaojiaqi.cuekey.ios.secrets"
    public static let apiKeyAccount = "primary_api_key"
    public static let jevApiKeyAccount = "jev_track_b_api_key"

    private let service: String
    private let accessGroup: String?

    public init(
        service: String = KeychainSecretStore.defaultService,
        accessGroup: String? = CueKeyConstants.resolvedKeychainAccessGroup()
    ) {
        self.service = service
        self.accessGroup = accessGroup
    }

    public func readPrimaryApiKey() -> String {
        readSecret(account: Self.apiKeyAccount) ?? ""
    }

    @discardableResult
    public func savePrimaryApiKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return deleteSecret(account: Self.apiKeyAccount)
        }
        return saveSecret(trimmed, account: Self.apiKeyAccount)
    }

    public func readJevApiKey() -> String {
        readSecret(account: Self.jevApiKeyAccount) ?? ""
    }

    @discardableResult
    public func saveJevApiKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return deleteSecret(account: Self.jevApiKeyAccount)
        }
        return saveSecret(trimmed, account: Self.jevApiKeyAccount)
    }

    public func readSecret(account: String) -> String? {
        // Try shared access group first; gracefully fall back to app-local Keychain when unsigned or in tests.
        if let group = accessGroup, let val = readInternal(account: account, group: group) {
            return val
        }
        return readInternal(account: account, group: nil)
    }

    @discardableResult
    public func saveSecret(_ value: String, account: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }
        if let group = accessGroup {
            if saveInternal(data: data, account: account, group: group) {
                return true
            }
        }
        return saveInternal(data: data, account: account, group: nil)
    }

    @discardableResult
    public func deleteSecret(account: String) -> Bool {
        var deleted = false
        if let group = accessGroup {
            deleted = deleteInternal(account: account, group: group) || deleted
        }
        deleted = deleteInternal(account: account, group: nil) || deleted
        return deleted
    }

    private func baseQuery(account: String, group: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if let group, !group.isEmpty {
            query[kSecAttrAccessGroup as String] = group
        }
        return query
    }

    private func readInternal(account: String, group: String?) -> String? {
        var query = baseQuery(account: account, group: group)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private func saveInternal(data: Data, account: String, group: String?) -> Bool {
        let query = baseQuery(account: account, group: group)
        SecItemDelete(query as CFDictionary)

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        return status == errSecSuccess
    }

    private func deleteInternal(account: String, group: String?) -> Bool {
        let query = baseQuery(account: account, group: group)
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
