import SwiftUI

struct SignInView: View {
    @Environment(Session.self) private var session
    @State private var address = ""
    @State private var password = ""
    /// The server has no password yet, so this one becomes it.
    @State private var isChoosing = false
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        Form {
            if let n = session.notice, error == nil { Section { Text(n) } }
            Section {
                TextField("Server address", text: $address, prompt: Text("192.168.1.20:8080"))
                    .autocorrectionDisabled()
                    // Another server may have a password already.
                    .onChange(of: address) { isChoosing = false }
                SecureField(isChoosing ? "New password" : "Password", text: $password)
                    .textContentType(.password)
            } header: {
                Text(isChoosing ? "Choose a password" : "Sign in").font(.title2.bold())
            } footer: {
                Text(isChoosing
                    ? "Anyone on your network can reach your server, so your data stays behind this password. It can’t be recovered by email. Use at least \(Credentials.shortest) characters."
                    : "Use the address and password of the web app. If your Mac asks to find devices on your local network, allow it.")
                    .foregroundStyle(.secondary)
            }
            if let error { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Color.down) } }
            Section {
                HStack {
                    if busy { ProgressView().controlSize(.small) }
                    Spacer()
                    Button(isChoosing ? "Get started" : "Sign in", action: submit)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!Credentials.canSend(address: address, password: password, busy: busy))
                }
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onSubmit(submit)
        .onAppear { if address.isEmpty { address = session.client?.server.absoluteString ?? "" } }
    }

    private func submit() {
        guard Credentials.canSend(address: address, password: password, busy: busy) else { return }
        busy = true; error = nil
        Task {
            do {
                if isChoosing { try await session.setUp(address: address, password: password) } else { try await session.signIn(address: address, password: password) }
            } catch let p as Problem where p.kind == .noPassword {
                isChoosing = true
                password = ""
            } catch let p as Problem {
                error = p.signInMessage
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}
