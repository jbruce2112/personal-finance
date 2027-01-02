import AppKit
import LocalAuthentication

/// What the lock needs from the Mac.
@MainActor enum Device {
    /// Touch ID, with the Mac's password as the fallback.
    static func unlock(_ reason: String) async -> Bool {
        (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
    /// So nothing typed goes into a box behind the lock.
    static func putAwayKeyboard() { for w in NSApp.windows { w.makeFirstResponder(nil) } }
}
