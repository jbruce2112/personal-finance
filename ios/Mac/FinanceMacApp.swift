import AppKit
import SwiftUI

@main
struct FinanceMacApp: App {
    @State private var session: Session
    @State private var lock: Lock
    @State private var sleep: Sleep
    @State private var desk = Desk()

    init() {
        let lock = Lock(defaults: .standard, prompt: Device.unlock, putAwayKeyboard: Device.putAwayKeyboard)
        _session = State(initialValue: Session(tokens: Keychain(), defaults: .standard, saved: Saved(folder: URL.applicationSupportDirectory.appending(path: "saved"))))
        _lock = State(initialValue: lock)
        _sleep = State(initialValue: Sleep(lock))
    }

    var body: some Scene {
        Window("Finances", id: "main") {
            Group { if session.client?.token == nil { SignInView() } else { MainView() } }
                .lockable()
                .frame(minWidth: 1000, minHeight: 600)
                .tinted()
                .environment(session)
                .environment(lock)
                .environment(sleep)
                .environment(desk)
                .onAppear { Device.showIcon() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in session.refresh() }
        }
        .defaultSize(width: 1150, height: 780)
        .windowResizability(.contentMinSize)
        .commands { FinanceCommands(session: session, lock: lock, desk: desk) }

        Settings {
            SettingsView()
                .lockable()
                .frame(minWidth: 440, minHeight: 200)
                .tinted()
                .environment(session)
                .environment(lock)
                .environment(sleep)
        }
    }
}

struct FinanceCommands: Commands {
    let session: Session
    let lock: Lock
    let desk: Desk
    @AppStorage("page") private var page = DeskPage.overview.id

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Finances") {
                NSApp.orderFrontStandardAboutPanel(options: [.applicationVersion: appVersion(Bundle.main.infoDictionary), .version: ""])
            }
        }
        CommandGroup(replacing: .newItem) { NewCommands(session: session, lock: lock, desk: desk) }
        CommandGroup(replacing: .saveItem) { SaveCommands(session: session, lock: lock, desk: desk) }
        CommandGroup(before: .sidebar) {
            ForEach(Array(DeskPage.main.enumerated()), id: \.element) { i, p in
                Button(p.title) { page = p.id }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
            Divider()
            HideAmountsCommand()
            Button("Refresh") { session.refresh() }.keyboardShortcut("r")
            Divider()
        }
        CommandGroup(replacing: .help) {
            Button("Open the Web App") { if let url = session.client?.server { NSWorkspace.shared.open(url) } }
        }
    }
}

// Each group is a view of its own, so it notices a sign-in or the lock.

private struct NewCommands: View {
    let session: Session
    let lock: Lock
    let desk: Desk
    @AppStorage("page") private var page = DeskPage.overview.id
    var body: some View {
        Group {
            Button("New Account…") { desk.isAddingAccount = true }.keyboardShortcut("n")
            Button("Import Files…") { desk.isChoosingFiles = true }.keyboardShortcut("o")
            Button("Update Balances") { page = DeskPage.checkin.id }.keyboardShortcut("u")
        }
        .disabled(session.client?.token == nil || lock.isLocked)
    }
}

private struct SaveCommands: View {
    let session: Session
    let lock: Lock
    let desk: Desk
    var body: some View {
        Group {
            Button("Save a Backup…") { desk.save(.backup, session) }
            Button("Save Cash Plan…") { desk.save(.cashPlan, session) }
            Button("Save Retirement Figures…") { desk.save(.retirement, session) }
        }
        .disabled(session.client?.token == nil || lock.isLocked)
    }
}

private struct HideAmountsCommand: View {
    var body: some View {
        Button(Privacy.shared.isHidden ? "Show Amounts" : "Hide Amounts") { Privacy.shared.isHidden.toggle() }.keyboardShortcut("h", modifiers: [.command, .shift])
    }
}
