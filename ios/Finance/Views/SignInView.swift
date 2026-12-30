import SwiftUI

struct SignInView: View {
    @Environment(Session.self) private var session
    @State private var address = ""
    @State private var password = ""
    @State private var error: String?
    @State private var busy = false
    @FocusState private var focus: Field?
    private enum Field { case address, password }

    var body: some View {
        NavigationStack {
            Form {
                if let n = session.notice, error == nil { Section { Text(n) } }
                Section {
                    TextField("192.168.1.20:8080", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focus, equals: .address).submitLabel(.next).onSubmit { focus = .password }
                        .accessibilityLabel("Server address")
                } header: { Text("Server address") } footer: { Text("The address you open the web app with.") }
                Section("Password") {
                    SecureField("The one you use in the web app", text: $password)
                        .textContentType(.password)
                        .focused($focus, equals: .password).submitLabel(.go).onSubmit(signIn)
                        .accessibilityLabel("Password")
                }
                if let error { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Color.down) } }
                Section {
                    Button(action: signIn) { HStack { Text("Sign in"); if busy { Spacer(); ProgressView() } } }
                        .disabled(busy || address.isEmpty || password.isEmpty)
                } footer: { Text("If your phone asks to find devices on your local network, allow it. That’s how the app reaches your server.") }
            }
            .navigationTitle("Finances")
        }
        .onAppear { if address.isEmpty { address = session.client?.server.absoluteString ?? "" } }
    }

    private func signIn() {
        guard !busy, !address.isEmpty, !password.isEmpty else { return }
        focus = nil; busy = true; error = nil
        Task {
            do { try await session.signIn(address: address, password: password) } catch let p as Problem where p.kind == .offline {
                error = "Can’t reach a server at that address. Check that your phone is on your home Wi-Fi, and that Settings > Privacy & Security > Local Network allows Finances."
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}
