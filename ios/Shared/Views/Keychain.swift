import Foundation
import Security

/// The sign-in token. It stays on this device and is readable only while the device is unlocked.
struct Keychain: TokenStore {
    #if os(macOS)
    // The data protection keychain, as on the iPhone. macOS would otherwise use its old file-based one.
    private static let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "finances", kSecAttrAccount: "token", kSecUseDataProtectionKeychain: true]
    #else
    private static let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "finances", kSecAttrAccount: "token"]
    #endif

    func read() -> String? {
        var out: CFTypeRef?
        let q = Self.query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    func write(_ token: String) throws {
        delete()
        let q = Self.query.merging([kSecValueData: Data(token.utf8), kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 }
        let s = SecItemAdd(q as CFDictionary, nil)
        guard s == errSecSuccess else { throw Problem(message: "Couldn’t save the sign-in on this \(Platform.current.name) (error \(s)).") }
    }
    func delete() { SecItemDelete(Self.query as CFDictionary) }
}
