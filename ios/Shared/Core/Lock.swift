import Foundation
import Observation

/// Optional Face ID, with the phone's passcode as the fallback.
@MainActor @Observable
final class Lock {
    private(set) var isOn: Bool
    private(set) var isLocked: Bool
    private var asking = false
    private let defaults: UserDefaults
    private let prompt: @MainActor (String) async -> Bool
    private let putAwayKeyboard: @MainActor () -> Void

    init(defaults: UserDefaults, prompt: @escaping @MainActor (String) async -> Bool, putAwayKeyboard: @escaping @MainActor () -> Void) {
        self.defaults = defaults
        self.prompt = prompt
        self.putAwayKeyboard = putAwayKeyboard
        isOn = defaults.bool(forKey: "lock")
        isLocked = defaults.bool(forKey: "lock")
    }

    func lock() {
        guard isOn else { return }
        isLocked = true
        // The keyboard is above every screen, so put it away too.
        putAwayKeyboard()
    }
    func unlock() async { if await ask("Unlock your finances") { isLocked = false } }
    /// Asks by itself each time the app comes to the front locked.
    func unlockIfNeeded(isActive: Bool) async { if isActive && isLocked { await unlock() } }
    /// Screens are covered while locked and, with the lock on, in the app switcher.
    func covers(isActive: Bool) -> Bool { isLocked || (isOn && !isActive) }
    /// Asks first, so the lock can't be turned on where it wouldn't open again, or off by someone else.
    func set(_ on: Bool) async {
        guard await ask(on ? "Turn on the lock" : "Turn off the lock") else { return }
        isOn = on
        defaults.set(on, forKey: "lock")
    }
    private func ask(_ reason: String) async -> Bool {
        guard !asking else { return false }
        asking = true
        defer { asking = false }
        return await prompt(reason)
    }
}

/// Screens load by themselves when they open, so they only need to load again after time away.
struct TimeAway {
    private var wasAway = false
    /// Takes each change of the app's phase, and says whether to load again.
    mutating func reloads(isActive: Bool, isBackground: Bool) -> Bool {
        if isBackground { wasAway = true }
        guard isActive, wasAway else { return false }
        wasAway = false
        return true
    }
}
