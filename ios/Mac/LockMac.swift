import AppKit
import SwiftUI

/// Locks when the Mac or its display sleeps, and when someone else switches in. A window beside another app stays readable.
@MainActor @Observable
final class Sleep {
    private(set) var isAway = false

    init(_ lock: Lock) {
        observe([NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification]) {
            $0.isAway = true
            lock.lock()
        }
        observe([NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification]) { $0.isAway = false }
    }

    /// The app holds these for as long as it runs, so they're never removed.
    private func observe(_ names: [Notification.Name], _ change: @escaping @MainActor (Sleep) -> Void) {
        for name in names {
            _ = NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { change(self) } }
            }
        }
    }
}

extension View {
    /// Shows the lock in place of this while the app is locked.
    func lockable() -> some View { modifier(Lockable()) }
}

private struct Lockable: ViewModifier {
    @Environment(Lock.self) private var lock
    func body(content: Content) -> some View {
        if lock.isLocked { LockView() } else { content }
    }
}

private struct LockView: View {
    @Environment(Lock.self) private var lock
    @Environment(Sleep.self) private var sleep
    /// It asks by itself once, so putting the request away doesn't bring it straight back.
    @State private var asked = false

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary)
            Button("Unlock") { Task { await lock.unlock() } }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear(perform: ask)
        .onChange(of: sleep.isAway) { ask() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in ask() }
    }

    private func ask() {
        guard !asked, !sleep.isAway, NSApp.isActive else { return }
        asked = true
        Task { await lock.unlockIfNeeded(isActive: true) }
    }
}
