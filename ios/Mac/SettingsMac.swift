import SwiftUI

/// The window that ⌘, opens.
struct SettingsView: View {
    @Environment(Session.self) private var session
    @Environment(Lock.self) private var lock
    @AppStorage(Device.iconKey) private var icon = AppIcon.standard.rawValue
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
                    IconGrid(chosen: AppIcon(stored: icon)) { icon = $0.rawValue; Device.showIcon() }
                } header: { Text("App icon") } footer: { Text("Only on this Mac, and only while the app is open. The Dock shows the standard icon when it’s closed.").foregroundStyle(.secondary) }
                Section {
                    Toggle("Lock with Touch ID", isOn: .init(get: { lock.isOn }, set: { on in Task { await lock.set(on) } }))
                } footer: { Text("Asks each time you open the app, and after the Mac or its display sleeps. Your Mac’s password works too.").foregroundStyle(.secondary) }
                ServerSections()
                Section("Server") {
                    if let url = session.client?.server {
                        Text(url.absoluteString).textSelection(.enabled)
                        Link("Open the web app", destination: url)
                    }
                    Button("Sign Out…", role: .destructive) { leaving = true }
                        .confirmationDialog("Sign out?", isPresented: $leaving) { Button("Sign out and clear", role: .destructive) { Task { await session.signOut() } } } message: { Text("This also removes the figures saved on this Mac. Nothing on your server changes.") }
                }
            }
            Section("Version") {
                LabeledContent("This app", value: appVersion(Bundle.main.infoDictionary))
                if let serverVersion { LabeledContent("Server", value: serverVersion) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 640)
        .task(id: session.client?.token) { serverVersion = await ServerVersion.load(session) }
    }

    private func pick(_ c: AppColor) {
        colorError = nil
        Task {
            do { try await Look.shared.choose(c, session) } catch is CancellationError {} catch { colorError = error.localizedDescription }
        }
    }
}

/// What's kept on the server for every device: the birth year, automatic prices, and copies of the data.
private struct ServerSections: View {
    @Environment(Session.self) private var session
    @State private var settings: ServerSettings?
    @State private var backups: Backups?
    @State private var born = ""
    @State private var quotes = false
    @State private var saved = false
    @State private var showsCopies = false
    @State private var error: String?

    var body: some View {
        Group {
            if let settings {
                Section {
                    LabeledContent("Year you were born") {
                        TextField("Year you were born", text: $born).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 70).onSubmit(saveYear)
                        Button("Save", action: saveYear).disabled(born == (settings.birthYear.map(String.init) ?? ""))
                    }
                } footer: { note(saved ? "Saved." : "Optional. The Retirement page works in ages, so it needs this.") }
                Section {
                    Toggle("Look up prices every 6 hours", isOn: .init(get: { quotes }, set: setQuotes))
                } footer: { note("This sends the ticker symbols you hold, and nothing else, to Yahoo Finance. Quantities, balances and account names stay on your server. It’s an unofficial source that can stop working; the last known prices are kept if it does.") }
            }
            if let error { Section { Text(error).foregroundStyle(Color.down) } }
            Section {
                if backups?.failed == true { Text("The last automatic backup didn’t work. The server tries again every 6 hours; its disk may be full, and its log has the reason.").foregroundStyle(Color.down) }
                SaveFileButton(title: "Save a Backup Now…", file: .backup)
                if let b = backups, let title = b.title {
                    Fold(title: title, isOpen: $showsCopies) {
                        ForEach(b.copies) { c in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) { Text(Day.label(c.date)); Text(c.note).font(.callout).foregroundStyle(.secondary) }
                                Spacer()
                                SaveFileButton(title: "Save…", file: .copy(c.name)).accessibilityLabel("Save the copy of \(Day.label(c.date))")
                            }
                        }
                    }
                } else if backups?.failed == false { Text("No copies yet.").foregroundStyle(.secondary) }
            } header: { Text("Backups") } footer: {
                note("The server saves a copy of your data every day and before each database upgrade. It keeps the last 14 daily copies and the last 5 from before an upgrade. The copies are on the server’s disk and aren’t encrypted. The README explains how to restore one.")
            }
            if let plans = settings?.plansNote {
                Section("Old plans") { Text(plans); SaveFileButton(title: "Save Them to a File…", file: .oldPlans) }
            }
        }
        .task(id: session.version) { await load() }
    }

    private func note(_ text: String) -> some View { Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }

    private func load() async {
        do {
            let s: ServerSettings = try await session.run { try await $0.send("GET", "/settings") }
            if settings?.birthYear != s.birthYear || settings == nil { born = s.birthYear.map(String.init) ?? "" }
            settings = s
            quotes = s.quotes
            backups = try await session.run { try await $0.send("GET", "/backups") }
        } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
    private func saveYear() {
        error = nil; saved = false
        Task { do { try await session.save(RetirementChange.birthYear(born)); saved = true } catch is CancellationError {} catch { self.error = error.localizedDescription } }
    }
    private func setQuotes(_ on: Bool) {
        quotes = on; error = nil
        Task {
            do {
                let c = Change(method: "PUT", path: "/settings", body: ["quotes": .bool(on)])
                if on { try await session.saveThenPrice(c) } else { try await session.save(c) }
            } catch is CancellationError {} catch { quotes = !on; self.error = error.localizedDescription }
        }
    }
}
