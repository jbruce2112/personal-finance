import SwiftUI

@main
struct FinanceApp: App {
    @State private var session = Session()
    @State private var lock = Lock()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ZStack {
                if session.client?.token == nil { SignInView() } else { MainView() }
                // Also hides the figures in the app switcher.
                if lock.isLocked || (lock.isOn && phase != .active) { LockView() }
            }
            .environment(session)
            .environment(lock)
            .onChange(of: phase) { _, now in
                if now == .background { lock.lock() }
                if now == .active { session.refresh() }
            }
        }
    }
}

struct MainView: View {
    var body: some View {
        TabView {
            NavigationStack { OverviewView() }.tabItem { Label("Overview", systemImage: "chart.line.uptrend.xyaxis") }
            NavigationStack { PlanView() }.tabItem { Label("Plan", systemImage: "flag.checkered") }
            NavigationStack { RetirementView() }.tabItem { Label("Retirement", systemImage: "beach.umbrella") }
            NavigationStack { CashView() }.tabItem { Label("Cash", systemImage: "calendar") }
            NavigationStack { MoreView() }.tabItem { Label("More", systemImage: "ellipsis") }
        }
    }
}

/// The phone shows five tabs, so the rest are listed here.
struct MoreView: View {
    var body: some View {
        List {
            NavigationLink { HoldingsView() } label: { Label("Holdings", systemImage: "chart.pie") }
            NavigationLink { SettingsView() } label: { Label("Settings", systemImage: "gearshape") }
        }
        .navigationTitle("More")
    }
}
