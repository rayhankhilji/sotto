import Foundation
import Security
import SottoKit

/// Provider keys live only in the login Keychain (generic passwords, service `app.sotto.mac`). The daemon
/// gets them in memory via `config.setSecrets`; they are never written anywhere else or logged.
enum Keychain {
    static func read(_ kind: ProviderKind) -> String? { read(account: SecretNames.account(for: kind)) }

    @discardableResult
    static func write(_ kind: ProviderKind, _ secret: String) -> Bool { write(account: SecretNames.account(for: kind), secret) }

    static func delete(_ kind: ProviderKind) { delete(account: SecretNames.account(for: kind)) }

    static func read(account: String) -> String? {
        var query = base(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func write(account: String, _ secret: String) -> Bool {
        let data = Data(secret.utf8)
        let status = SecItemUpdate(base(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = base(account)
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    static func delete(account: String) {
        SecItemDelete(base(account) as CFDictionary)
    }

    /// Every stored provider key.
    static func all() -> [ProviderKind: String] {
        var out: [ProviderKind: String] = [:]
        for kind in SecretNames.keyed { out[kind] = read(kind) }
        return out
    }

    private static func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: SecretNames.service,
         kSecAttrAccount as String: account]
    }

    /// The Sotto Cloud device id, created once and kept so a reinstall keeps the same trial.
    static func cloudDeviceId() -> String {
        if let id = read(account: "cloud.device-id"), CloudTrial.isValidDeviceId(id) { return id }
        let id = CloudTrial.newDeviceId()
        write(account: "cloud.device-id", id)
        return id
    }
}
