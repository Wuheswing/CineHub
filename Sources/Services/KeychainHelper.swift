import Foundation
import Security

enum KeychainHelper {
    private static let service = "com.cinehub.ipad.credentials"

    static func save(_ value: String, forKey key: String) {
        guard let data = value.data(using: .utf8) else { return }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]

        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var newItem = query
            newItem[kSecValueData as String] = data
            newItem[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(newItem as CFDictionary, nil)
        }
    }

    static func read(forKey key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func delete(forKey key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: - Source-scoped Helpers

    static func saveWebDAVPassword(_ password: String, sourceID: UUID) {
        save(password, forKey: "webdav_pwd_\(sourceID.uuidString)")
    }

    static func webDAVPassword(for sourceID: UUID) -> String {
        read(forKey: "webdav_pwd_\(sourceID.uuidString)") ?? ""
    }

    static func saveBaiduCredentials(
        accessToken: String,
        refreshToken: String? = nil,
        appSecret: String? = nil,
        sourceID: UUID
    ) {
        save(accessToken, forKey: "baidu_access_\(sourceID.uuidString)")
        if let refreshToken, !refreshToken.isEmpty {
            save(refreshToken, forKey: "baidu_refresh_\(sourceID.uuidString)")
        }
        if let appSecret, !appSecret.isEmpty {
            save(appSecret, forKey: "baidu_secret_\(sourceID.uuidString)")
        }
    }

    static func baiduAccessToken(for sourceID: UUID) -> String {
        read(forKey: "baidu_access_\(sourceID.uuidString)") ?? ""
    }

    static func baiduRefreshToken(for sourceID: UUID) -> String {
        read(forKey: "baidu_refresh_\(sourceID.uuidString)") ?? ""
    }

    static func baiduAppSecret(for sourceID: UUID) -> String {
        read(forKey: "baidu_secret_\(sourceID.uuidString)") ?? ""
    }

    static func deleteCredentials(for sourceID: UUID) {
        delete(forKey: "webdav_pwd_\(sourceID.uuidString)")
        delete(forKey: "baidu_access_\(sourceID.uuidString)")
        delete(forKey: "baidu_refresh_\(sourceID.uuidString)")
        delete(forKey: "baidu_secret_\(sourceID.uuidString)")
    }

    // MARK: - Global Defaults & Persistent Config Vault

    static func saveGlobalBaiduAppSecret(_ secret: String) {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            delete(forKey: "global_baidu_app_secret")
        } else {
            save(trimmed, forKey: "global_baidu_app_secret")
        }
    }

    static func globalBaiduAppSecret() -> String {
        read(forKey: "global_baidu_app_secret") ?? ""
    }

    static func saveConfigVault(_ jsonString: String) {
        save(jsonString, forKey: "cinehub_config_vault_v1")
    }

    static func readConfigVault() -> String? {
        read(forKey: "cinehub_config_vault_v1")
    }
}
