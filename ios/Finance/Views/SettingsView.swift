import SwiftUI

struct SettingsView: View {
    @Environment(Session.self) private var session
    @Environment(Lock.self) private var lock
    @State private var leaving = false

    var body: some View {
        List {
            Section {
                Toggle("Lock with Face ID", isOn: .init(get: { lock.isOn }, set: { on in Task { await lock.set(on) } }))
            } footer: { Text("Asks each time you open the app. Your phone’s passcode works too.") }
            Section("Server") {
                if let url = session.client?.server {
                    Text(url.absoluteString).textSelection(.enabled)
                    Link("Open the web app", destination: url)
                }
                Button("Sign out", role: .destructive) { leaving = true }
                    .confirmationDialog("Sign out?", isPresented: $leaving, titleVisibility: .visible) { Button("Sign out and clear", role: .destructive) { Task { await session.signOut() } } } message: { Text("This also removes the figures saved on this phone. Nothing on your server changes.") }
            }
            Section { LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–") } footer: { Text("Imports, retirement figures and account details are in the web app.") }
        }
        .navigationTitle("Settings")
    }
}
