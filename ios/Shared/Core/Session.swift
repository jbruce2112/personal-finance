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
    /// The same for the retirement page.
    var retirement = RetirementDraft()
    /// Files being imported, kept while someone looks at another page.
    private(set) var importer = Importer()
    let saved: Saved
    /// Loads the other pages before they're asked for.
    let ahead = Ahead()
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
        try await enter(address) { try await $0.signIn(password: password) }
    }

    /// Chooses the password of a server that has none yet, and signs in.
    func setUp(address: String, password: String) async throws {
        try await enter(address) { try await $0.setUp(password: password) }
    }

    private func enter(_ address: String, _ token: (Client) async throws -> String) async throws {
        var c = Client(server: try serverURL(address), transport: transport)
        let token = try await token(c)
        try tokens.write(token)
        saved.clear()
        ahead.reset()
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

    func refresh() {
        version += 1
        ahead.reset()
    }

    /// A page of the web app, such as /settings.
    func web(_ page: String) -> URL? { client?.web(page) }

    private func end(notice: String?) {
        tokens.delete()
        ahead.reset()
        saved.clear()
        checkin = CheckinDraft()
        retirement = RetirementDraft()
        importer = Importer()
        client?.token = nil
        self.notice = notice
    }
}

extension Session {
    /// A page from the server, or the saved copy when the server says that still stands. It's kept only if the sign-in it was asked with is still on.
    /// `at` is when the figures were last known to be right, and `isNews` is false once there's been a reason to load again.
    func page<T: Decodable>(_ path: String) async throws -> (value: T, at: Date, isNews: Bool) {
        try await page(path, tag: saved.read(path)?.tag)
    }
    private func page<T: Decodable>(_ path: String, tag: String?) async throws -> (value: T, at: Date, isNews: Bool) {
        let asked = version
        let (answer, token) = try await run { c in (try await c.page(path, tag: tag), c.token) }
        try Task.checkCancellation()
        let isMine = client?.token == token, value: T
        switch answer {
        case .changed(let data, let new):
            value = try Client.decode(data)
            if isMine { saved.write(path, data, tag: new) }
        case .unchanged:
            guard isMine else { throw CancellationError() }
            let copy = saved.read(path)
            guard let copy, let v: T = try? Client.decode(copy.data) else {
                saved.remove(path)
                return try await page(path, tag: nil)
            }
            value = v
            if copy.tag == tag { saved.confirm(path) }
        }
        return (value, (isMine ? saved.read(path)?.at : nil) ?? .now, isMine && version == asked)
    }
}

/// One screen's data: the saved copy straight away, then the server's.
@MainActor @Observable
final class Loader<T: Decodable> {
    private(set) var value: T?
    private(set) var error: String?
    /// Set while the figures shown are a saved copy because the server couldn't be reached.
    private(set) var savedAt: Date?
    /// The page the figures shown are from, and when they were last known to be right.
    private var path: String?
    private var shownAt = Date.distantPast
    /// The page asked for last, which an earlier request may still be behind.
    private var asked: String?
    private var missed = false
    /// Said after the error when something else was picked and it can't be shown.
    var missedNote: String? { missed ? "What you picked isn’t saved on this \(Platform.current.name) yet." : nil }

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

    /// `settled` hears true when what's shown is what was asked for, and false when it couldn't be and the choice should go back.
    func load(_ path: String, _ session: Session, settled: (Bool) -> Void = { _ in }) async {
        asked = path
        // Going back to the page that's shown isn't asking for another one, so what was missed is still said.
        let isOther = value == nil || path != self.path
        if path != self.path { missed = false }
        if let copy = session.saved.read(path), isOther || copy.at > shownAt, let v: T = try? Client.decode(copy.data) {
            show(v, path, at: copy.at)
            if isOther { error = nil; savedAt = nil }
        }
        if path == self.path { settled(true) }
        do {
            let page: (value: T, at: Date, isNews: Bool) = try await session.page(path)
            // Only the newest request says what's shown.
            guard asked == path else { return }
            show(page.value, path, at: page.at); error = nil; savedAt = nil; missed = false
            settled(true)
            if page.isNews { session.ahead.loaded(path, session) }
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, asked == path else { return }
            self.error = error.localizedDescription
            savedAt = value == nil ? nil : shownAt
            if value != nil, path != self.path, (error as? Problem)?.kind == .offline {
                missed = true
                settled(false)
            }
        }
    }

    private func show(_ value: T, _ path: String, at: Date) {
        self.value = value
        self.path = path
        shownAt = at
    }
}
