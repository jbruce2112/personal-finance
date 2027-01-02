import XCTest
@testable import FinanceCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Stand-ins for the network, the keychain and the phone's settings.

/// A server made of a closure. It keeps every request it was sent, and whether each was a slow one.
final class FakeServer: @unchecked Sendable {
    typealias Answer = @Sendable (URLRequest) async throws -> (Int, Data)
    private(set) var requests: [URLRequest] = []
    private(set) var slow: [Bool] = []
    var answer: Answer
    /// What the server sends beside an answer.
    var headers: @Sendable (URLRequest) -> [String: String] = { _ in [:] }
    private let lock = NSLock()
    init(_ answer: @escaping Answer = { _ in (200, Data("{}".utf8)) }) { self.answer = answer }

    var transport: Client.Transport {
        { request, slow in
            self.lock.withLock {
                self.requests.append(request)
                self.slow.append(slow)
            }
            let (code, data) = try await self.answer(request)
            return (data, HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: self.headers(request))!)
        }
    }
    /// "GET /api/session" and so on.
    var log: [String] { requests.map { "\($0.httpMethod!) \($0.url!.path)" } }
}

func reply(_ code: Int = 200, _ object: JSON = [:]) -> (Int, Data) { (code, try! JSONSerialization.data(withJSONObject: object)) }
func sent(_ request: URLRequest) -> NSDictionary? { request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? NSDictionary } }
func bearer(_ request: URLRequest) -> String? { request.value(forHTTPHeaderField: "Authorization") }

/// The finance server's side of signing in. It hands out `token` for the password "right".
func signInAnswer(_ request: URLRequest, token: String = "new") -> (Int, Data) {
    switch request.url!.path {
    case "/api/session": reply(200, ["setup": false, "authed": false])
    case "/api/login": sent(request)?["password"] as? String == "right" ? reply(200, ["token": token]) : reply(401, ["error": "That password isn’t right."])
    default: reply()
    }
}

final class FakeTokens: TokenStore {
    var token: String?
    var failure: Problem?
    /// Called before a token is kept, to see what else has happened by then.
    var onWrite: () -> Void = {}
    init(_ token: String? = nil) { self.token = token }
    func read() -> String? { token }
    func write(_ token: String) throws {
        onWrite()
        if let failure { throw failure }
        self.token = token
    }
    func delete() { token = nil }
}

/// Foundation outside Apple's systems loses a URL put into UserDefaults, so there the tests keep it as text.
private final class TestDefaults: UserDefaults {
    #if !canImport(Darwin)
    override func set(_ url: URL?, forKey key: String) { set(url?.absoluteString as Any?, forKey: key) }
    override func url(forKey key: String) -> URL? { string(forKey: key).flatMap { URL(string: $0) } }
    #endif
}

extension XCTestCase {
    /// Settings of this test's own, removed afterwards.
    func freshDefaults() -> UserDefaults {
        let name = "test-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return TestDefaults(suiteName: name)!
    }
    func freshSaved() -> Saved {
        let saved = Saved(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        addTeardownBlock { saved.clear() }
        return saved
    }

    /// A phone that has signed in to `server` before, unless `token` or `address` is nil.
    @MainActor func phone(_ server: FakeServer, token: String? = "old", address: String? = "http://nas:8080") -> (session: Session, tokens: FakeTokens, defaults: UserDefaults, saved: Saved) {
        let tokens = FakeTokens(token), defaults = freshDefaults(), saved = freshSaved()
        if let address { defaults.set(URL(string: address)!, forKey: "server") }
        return (Session(tokens: tokens, defaults: defaults, saved: saved, transport: server.transport), tokens, defaults, saved)
    }
}
