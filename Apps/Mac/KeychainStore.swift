import Foundation
import Security
import AIUsageCore

enum KeychainStore {
    static let service = "com.aiusage.meter"
    static let pairingAccount = "pairingToken"
    static let openRouter = "openRouterKey"
    static let openAI = "openAIAdminKey"
    static let anthropic = "anthropicAdminKey"
    static let xaiKey = "xaiManagementKey"
    static let xaiTeam = "xaiTeamID"
    static let cursor = "cursorCookie"
    static let claudeOverride = "claudeOAuthToken"

    static func set(_ value: String, account: String) throws {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let added = SecItemAdd(add as CFDictionary, nil)
            guard added == errSecSuccess else { throw KeychainError(status: added) }
        } else if status != errSecSuccess {
            throw KeychainError(status: status)
        }
    }

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func delete(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func has(_ account: String) -> Bool {
        guard let value = get(account) else { return false }
        return !value.isEmpty
    }

    /// Best-effort read of Claude Code's own Keychain item. macOS may prompt.
    /// The value is JSON with `claudeAiOauth.accessToken` on current Claude Code builds.
    static func claudeCodeToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Claude Code-credentials",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return ClaudeCredentials.accessToken(from: data)
    }
}

struct KeychainError: Error {
    var status: OSStatus
}
