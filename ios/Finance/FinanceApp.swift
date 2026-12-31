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
            .environment(session)
            .environment(lock)
            .onChange(of: phase) { _, now in
                if now == .background { lock.lock() }
                if now == .active { session.refresh() }
            }
        }
    }
}

/// The phone fits five tabs. A sixth would fold the last two into a More list, so Settings opens from Overview instead.
struct MainView: View {
    var body: some View {
        TabView {
            NavigationStack { OverviewView() }.tabItem { Label("Overview", systemImage: "chart.line.uptrend.xyaxis") }
            NavigationStack { PlanView() }.tabItem { Label("Plan", systemImage: "flag.checkered") }
            NavigationStack { RetirementView() }.tabItem { Label("Retirement", systemImage: "beach.umbrella") }
            NavigationStack { CashView() }.tabItem { Label("Cash", systemImage: "calendar") }
            NavigationStack { HoldingsView() }.tabItem { Label("Holdings", systemImage: "chart.pie") }
        }
    }
}
