import LocalAuthentication
import Observation
import Security
import SwiftUI

/// Which server the app talks to, and whether it's signed in.
@MainActor @Observable
final class Session {
    private(set) var client: Client?
    /// Shown on the sign-in screen after the server ends the session.
    private(set) var notice: String?
    /// Goes up when screens should load again.
    private(set) var version = 0
    /// What's typed in Update balances, so going back doesn't lose it. It's only in memory, and ends with the sign-in.
    var checkin = CheckinDraft()
    let saved = Saved(folder: URL.applicationSupportDirectory.appending(path: "saved"))

    init() {
        guard let url = UserDefaults.standard.url(forKey: "server") else { return }
        client = Client(server: url, token: Keychain.read())
    }

    func signIn(address: String, password: String) async throws {
        var c = Client(server: try serverURL(address))
        let token = try await c.signIn(password: password)
        try Keychain.write(token)
        saved.clear()
        UserDefaults.standard.set(c.server, forKey: "server")
        c.token = token
        notice = nil
        client = c
    }

    func signOut() async {
        let old = client
        end(notice: nil)
        // The token is gone from this phone either way; this also ends it on the server.
        _ = try? await old?.data("POST", "/logout")
    }

    /// Runs a request, and goes back to sign-in if the server no longer accepts this phone.
    func run<T>(_ work: (Client) async throws -> T) async throws -> T {
        guard let c = client, c.token != nil else { throw CancellationError() }
        do { return try await work(c) } catch let p as Problem where p.kind == .signedOut {
            if client?.token == c.token { end(notice: "Your sign-in has ended. Please sign in again.") }
            throw CancellationError()
        }
    }

    func refresh() { version += 1 }

    /// A page of the web app, such as /settings.
    func web(_ page: String) -> URL? { client.flatMap { URL(string: "/#\(page)", relativeTo: $0.server)?.absoluteURL } }

    private func end(notice: String?) {
        Keychain.delete()
        saved.clear()
        checkin = CheckinDraft()
        client?.token = nil
        self.notice = notice
    }
}

/// One screen's data: the saved copy straight away, then the server's.
@MainActor @Observable
final class Loader<T: Decodable> {
    private(set) var value: T?
    private(set) var error: String?
    /// Set while the figures shown are a saved copy because the server couldn't be reached.
    private(set) var savedAt: Date?
    private var path: String?

    func load(_ path: String, _ session: Session) async {
        let copy = value == nil || path != self.path ? session.saved.read(path) : nil
        if let copy, let v: T = try? Client.decode(copy.data) { value = v; self.path = path; error = nil; savedAt = nil }
        do {
            let data = try await session.run { try await $0.data("GET", path) }
            let v: T = try Client.decode(data)
            try Task.checkCancellation()
            value = v; self.path = path; error = nil; savedAt = nil
            session.saved.write(path, data)
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
            savedAt = path == self.path ? session.saved.read(path)?.at : nil
        }
    }
}

/// The sign-in token. It stays on this phone and is readable only while the phone is unlocked.
enum Keychain {
    private static let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "finances", kSecAttrAccount: "token"]

    static func read() -> String? {
        var out: CFTypeRef?
        let q = query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func write(_ token: String) throws {
        delete()
        let q = query.merging([kSecValueData: Data(token.utf8), kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 }
        let s = SecItemAdd(q as CFDictionary, nil)
        guard s == errSecSuccess else { throw Problem(message: "Couldn’t save the sign-in on this phone (error \(s)).") }
    }
    static func delete() { SecItemDelete(query as CFDictionary) }
}

/// Optional Face ID, with the phone's passcode as the fallback.
@MainActor @Observable
final class Lock {
    private(set) var isOn = UserDefaults.standard.bool(forKey: "lock")
    private(set) var isLocked = UserDefaults.standard.bool(forKey: "lock")
    private var asking = false

    #if DEBUG
    /// The simulator has no passcode to unlock with, so the screen test starts past the lock.
    init() { if ProcessInfo.processInfo.arguments.contains("-startUnlocked") { isLocked = false } }
    #endif

    func lock() {
        guard isOn else { return }
        isLocked = true
        // The keyboard is above every screen, so put it away too.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
    func unlock() async { if await ask("Unlock your finances") { isLocked = false } }
    /// Asks first, so the lock can't be turned on where it wouldn't open again, or off by someone else.
    func set(_ on: Bool) async {
        guard await ask(on ? "Turn on the lock" : "Turn off the lock") else { return }
        isOn = on
        UserDefaults.standard.set(on, forKey: "lock")
    }
    private func ask(_ reason: String) async -> Bool {
        guard !asking else { return false }
        asking = true
        defer { asking = false }
        return (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}
