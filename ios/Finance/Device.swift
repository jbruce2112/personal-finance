import LocalAuthentication
import UIKit

/// What the lock needs from the phone.
@MainActor enum Device {
    /// Face ID, with the phone's passcode as the fallback.
    static func unlock(_ reason: String) async -> Bool {
        (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
    static func putAwayKeyboard() { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
}
