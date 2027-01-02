import SwiftUI

@main
struct FinanceApp: App {
    @State private var session = Session(tokens: Keychain(), defaults: .standard, saved: Saved(folder: URL.applicationSupportDirectory.appending(path: "saved")))
    @State private var lock = Lock(defaults: .standard, prompt: Device.unlock, putAwayKeyboard: Device.putAwayKeyboard)
    @Environment(\.scenePhase) private var phase
    @State private var away = TimeAway()

    var body: some Scene {
        WindowGroup {
            Group { if session.client?.token == nil { SignInView() } else { MainView() } }
            .lockable()
            .tinted()
            .environment(session)
            .environment(lock)
            .onChange(of: phase) { _, now in
                if now == .background { lock.lock() }
                if away.reloads(isActive: now == .active, isBackground: now == .background) { session.refresh() }
            }
        }
    }
}

/// The phone fits five tabs. Settings opens from a gear at the top of each, which leaves one free.
struct MainView: View {
    var body: some View {
        TabView {
            Tab("Overview", systemImage: "chart.line.uptrend.xyaxis") { NavigationStack { OverviewView() } }
            Tab("Retirement", systemImage: "beach.umbrella") { NavigationStack { RetirementView() } }
            Tab("Cash plan", systemImage: "calendar") { NavigationStack { CashView() } }
            Tab("Investments", systemImage: "chart.pie") { NavigationStack { HoldingsView() } }
        }
    }
}
