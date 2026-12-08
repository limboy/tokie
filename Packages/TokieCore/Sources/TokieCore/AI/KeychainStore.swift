import Foundation
import Security

/// API keys for BYOK providers live in the login keychain, never in the database.
public enum KeychainStore {
    static let service = "com.tokie.ai"

    public static func get(_ account: String) -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    public static func set(_ account: String, _ value: String?) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return true }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    /// `sk-ant-••••Q2xd`
    public static func masked(_ key: String?) -> String {
        guard let key, key.count > 8 else { return key == nil ? "" : "••••" }
        let prefix = key.prefix(key.hasPrefix("sk-ant-") ? 7 : 3)
        return prefix + String(repeating: "•", count: 16) + key.suffix(4)
    }
}
