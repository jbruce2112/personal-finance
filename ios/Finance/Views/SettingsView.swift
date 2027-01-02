import SwiftUI

struct SettingsView: View {
    @Environment(Session.self) private var session
    @Environment(Lock.self) private var lock
    @State private var leaving = false
    @State private var colorError: String?
    @State private var icon = AppIcon(stored: UIApplication.shared.alternateIconName)
    @State private var iconError: String?
    @State private var serverVersion: String?

    var body: some View {
        let chosen = Look.shared.color
        List {
            Section {
                Toggle("Lock with Face ID", isOn: .init(get: { lock.isOn }, set: { on in Task { await lock.set(on) } }))
            } footer: { Text("Asks each time you open the app. Your phone’s passcode works too.") }
            Section {
                ForEach(AppColor.allCases) { c in
                    let on = c == chosen
                    Button { pick(c) } label: {
                        HStack(spacing: 12) {
                            Circle().fill(c.main).frame(width: 24, height: 24)
                            Text(c.label).foregroundStyle(Color.primary)
                            Spacer()
                            if on { Image(systemName: "checkmark").fontWeight(.semibold) }
                        }
                    }
                    .accessibilityLabel(c.label)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            } header: { Text("Color") } footer: {
                if let colorError { Text(colorError).foregroundStyle(Color.down) } else { Text("Changes the web app too.") }
            }
            Section {
                IconGrid(chosen: icon, pick: pick)
            } header: { Text("App icon") } footer: {
                if let iconError { Text(iconError).foregroundStyle(Color.down) } else { Text("Only on this phone.") }
            }
            Section("Server") {
                if let url = session.client?.server {
                    Text(url.absoluteString).textSelection(.enabled)
                    Link("Open the web app", destination: url)
                }
                Button("Sign out", role: .destructive) { leaving = true }
                    .confirmationDialog("Sign out?", isPresented: $leaving, titleVisibility: .visible) { Button("Sign out and clear", role: .destructive) { Task { await session.signOut() } } } message: { Text("This also removes the figures saved on this phone. Nothing on your server changes.") }
            }
            Section {
                LabeledContent("This app", value: appVersion(Bundle.main.infoDictionary))
                if let serverVersion { LabeledContent("Server", value: serverVersion) }
            } header: { Text("Version") } footer: { Text("Imports, retirement figures and account details are in the web app.") }
        }
        .navigationTitle("Settings")
        .task { serverVersion = await ServerVersion.load(session) }
    }

    private func pick(_ new: AppIcon) {
        guard new != icon else { return }
        iconError = nil
        Task {
            do { try await UIApplication.shared.setAlternateIconName(new.alternateName) } catch { iconError = error.localizedDescription }
            icon = AppIcon(stored: UIApplication.shared.alternateIconName)
        }
    }
    private func pick(_ c: AppColor) {
        colorError = nil
        Task {
            do { try await Look.shared.choose(c, session) } catch is CancellationError {} catch { colorError = error.localizedDescription }
        }
    }
}
