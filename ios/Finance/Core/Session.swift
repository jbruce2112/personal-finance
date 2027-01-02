import Foundation
import Observation

/// Where the sign-in token is kept: the keychain, on the phone.
protocol TokenStore {
    func read() -> String?
    func write(_ token: String) throws
    func delete()
}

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
    let saved: Saved
    private let tokens: any TokenStore
    private let defaults: UserDefaults
    private let transport: Client.Transport

    init(tokens: any TokenStore, defaults: UserDefaults, saved: Saved, transport: @escaping Client.Transport = Client.overTheNetwork) {
        self.tokens = tokens
        self.defaults = defaults
        self.saved = saved
        self.transport = transport
        guard let url = defaults.url(forKey: "server") else { return }
        client = Client(server: url, token: tokens.read(), transport: transport)
    }

    func signIn(address: String, password: String) async throws {
        var c = Client(server: try serverURL(address), transport: transport)
        let token = try await c.signIn(password: password)
        try tokens.write(token)
        saved.clear()
        defaults.set(c.server, forKey: "server")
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
    func web(_ page: String) -> URL? { client?.web(page) }

    private func end(notice: String?) {
        tokens.delete()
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

    /// What to say about a load, besides showing the figures.
    enum Status: Equatable {
        case fine, loading
        /// The latest load failed and there's nothing to show.
        case failed(String)
        /// The latest load failed, so the figures shown are from before it.
        case behind(String, savedAt: Date?)
    }
    var status: Status {
        guard let error else { return value == nil ? .loading : .fine }
        return value == nil ? .failed(error) : .behind(error, savedAt: savedAt)
    }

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
