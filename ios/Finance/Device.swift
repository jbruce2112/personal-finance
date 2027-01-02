import LocalAuthentication
import Security
import UIKit

/// The sign-in token. It stays on this phone and is readable only while the phone is unlocked.
struct Keychain: TokenStore {
    private static let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "finances", kSecAttrAccount: "token"]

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
        guard s == errSecSuccess else { throw Problem(message: "Couldn’t save the sign-in on this phone (error \(s)).") }
    }
    func delete() { SecItemDelete(Self.query as CFDictionary) }
}

/// What the lock needs from the phone.
@MainActor enum Device {
    /// Face ID, with the phone's passcode as the fallback.
    static func unlock(_ reason: String) async -> Bool {
        (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
    static func putAwayKeyboard() { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
}
