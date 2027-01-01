import SwiftUI

@main
struct FinanceApp: App {
    @State private var session = Session()
    @State private var lock = Lock()
    @Environment(\.scenePhase) private var phase
    /// Screens load by themselves when they open, so they only need to load again after time away.
    @State private var wasAway = false

    var body: some Scene {
        WindowGroup {
            Group { if session.client?.token == nil { SignInView() } else { MainView() } }
            .lockable()
            .tinted()
            .environment(session)
            .environment(lock)
            .onChange(of: phase) { _, now in
                if now == .background { lock.lock(); wasAway = true }
                if now == .active && wasAway { wasAway = false; session.refresh() }
            }
        }
    }
}

/// The phone fits five tabs. Settings opens from Overview, which leaves one free.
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
