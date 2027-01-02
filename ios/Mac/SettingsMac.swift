import SwiftUI

/// The window that ⌘, opens.
struct SettingsView: View {
    @Environment(Session.self) private var session
    @Environment(Lock.self) private var lock
    @State private var leaving = false
    @State private var colorError: String?
    @State private var serverVersion: String?

    var body: some View {
        Form {
            if session.client?.token == nil {
                Section { Text("Sign in first, in the main window.") }
            } else {
                Section {
                    Picker("Color", selection: .init(get: { Look.shared.color }, set: pick)) {
                        ForEach(AppColor.allCases) { Text($0.label).tag($0) }
                    }
                } footer: {
                    if let colorError { Text(colorError).foregroundStyle(Color.down) } else { Text("Changes the web app too.").foregroundStyle(.secondary) }
                }
                Section {
                    Toggle("Lock with Touch ID", isOn: .init(get: { lock.isOn }, set: { on in Task { await lock.set(on) } }))
                } footer: { Text("Asks each time you open the app, and after the Mac or its display sleeps. Your Mac’s password works too.").foregroundStyle(.secondary) }
                Section("Server") {
                    if let url = session.client?.server {
                        Text(url.absoluteString).textSelection(.enabled)
                        Link("Open the web app", destination: url)
                    }
                    Button("Sign out…", role: .destructive) { leaving = true }
                        .confirmationDialog("Sign out?", isPresented: $leaving) { Button("Sign out and clear", role: .destructive) { Task { await session.signOut() } } } message: { Text("This also removes the figures saved on this Mac. Nothing on your server changes.") }
                }
            }
            Section("Version") {
                LabeledContent("This app", value: appVersion(Bundle.main.infoDictionary))
                if let serverVersion { LabeledContent("Server", value: serverVersion) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .task(id: session.client?.token) { serverVersion = await ServerVersion.load(session) }
    }

    private func pick(_ c: AppColor) {
        colorError = nil
        Task {
            do { try await Look.shared.choose(c, session) } catch is CancellationError {} catch { colorError = error.localizedDescription }
        }
    }
}
