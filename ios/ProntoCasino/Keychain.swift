import Foundation
import Security

// Tokens never go to UserDefaults or logs. Separate sessions for each API origin.
enum Keychain {
    static func query(_ server: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "cl.prontocasino.session",
         kSecAttrAccount as String: server]
    }
    static func save(_ credentials: Credentials, server: String) throws {
        let data = try JSONEncoder().encode(credentials)
        let status = SecItemUpdate(query(server) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query(server)
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let result = SecItemAdd(item as CFDictionary, nil)
            guard result == errSecSuccess else { throw APIError(status: Int(result), message: "No se pudo guardar la sesión de forma segura.") }
        } else if status != errSecSuccess {
            throw APIError(status: Int(status), message: "No se pudo actualizar la sesión segura.")
        }
    }
    static func load(server: String) -> Credentials? {
        var q = query(server)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Credentials.self, from: data)
    }
    static func delete(server: String) { SecItemDelete(query(server) as CFDictionary) }
}
