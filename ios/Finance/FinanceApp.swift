import SwiftUI

@main
struct FinanceApp: App {
    @State private var session = Session()
    @State private var lock = Lock()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group { if session.client?.token == nil { SignInView() } else { MainView() } }
            .lockable()
            .tinted()
            .environment(session)
            .environment(lock)
            .onChange(of: phase) { _, now in
                if now == .background { lock.lock() }
                if now == .active { session.refresh() }
            }
        }
    }
}

/// The phone fits five tabs. Settings opens from Overview, which leaves one free.
struct MainView: View {
    var body: some View {
        TabView {
            NavigationStack { OverviewView() }.tabItem { Label("Overview", systemImage: "chart.line.uptrend.xyaxis") }
            NavigationStack { RetirementView() }.tabItem { Label("Retirement", systemImage: "beach.umbrella") }
            NavigationStack { CashView() }.tabItem { Label("Cash plan", systemImage: "calendar") }
            NavigationStack { HoldingsView() }.tabItem { Label("Investments", systemImage: "chart.pie") }
        }
    }
}
