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

    static let iconKey = "icon"
    /// Puts the icon chosen in Settings in the Dock. macOS forgets it when the app quits, so this runs at each start too.
    static func showIcon() {
        let icon = AppIcon(stored: UserDefaults.standard.string(forKey: iconKey))
        guard icon != .standard, let art = NSImage(named: icon.image) else { NSApp.applicationIconImage = nil; return }
        // macOS rounds an app's own icon but not this one, so it gets the same shape and margin here.
        NSApp.applicationIconImage = NSImage(size: NSSize(width: 512, height: 512), flipped: false) { all in
            let tile = all.insetBy(dx: 50, dy: 50)
            NSBezierPath(roundedRect: tile, xRadius: 92, yRadius: 92).addClip()
            art.draw(in: tile)
            return true
        }
    }
}
