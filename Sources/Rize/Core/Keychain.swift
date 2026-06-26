import Foundation
import Security

/// Minimal Keychain wrapper for secrets (the DeepSeek API key). The Claude-CLI
/// provider needs no key, so this is only used when DeepSeek is selected.
enum Keychain {
    private static let service = "com.local.rizeclone"

    static func set(_ value: String, for account: String) {
        let data = Data(value.utf8)
        // Remove any existing item, then add fresh.
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var add = query
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static var hasDeepSeekKey: Bool { (get("deepseek_api_key") ?? "").isEmpty == false }
}
