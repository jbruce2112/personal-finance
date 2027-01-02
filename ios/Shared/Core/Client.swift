import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The device the app is on, for the messages that name it.
struct Platform: Equatable {
    let name: String
    /// How to say it should be on the network the server is on.
    let onHomeNetwork: String
    /// Where the app is allowed onto the local network.
    let localNetwork: String

    static let phone = Platform(name: "phone", onHomeNetwork: "your phone is on your home Wi-Fi", localNetwork: "Settings > Privacy & Security > Local Network")
    static let mac = Platform(name: "Mac", onHomeNetwork: "your Mac is on your home network", localNetwork: "System Settings > Privacy & Security > Local Network")
    #if os(macOS)
    static let current = mac
    #else
    static let current = phone
    #endif
}

struct Problem: LocalizedError, Equatable {
    /// `noPassword` is a server that nobody has chosen a password for yet.
    enum Kind { case offline, signedOut, noPassword, other }
    var kind = Kind.other
    let message: String
    /// The server turned the request down as it was, so sending it again won't help.
    var refused = false
    var errorDescription: String? { message }
    /// On the sign-in screen, not reaching the server can also mean the device hasn't allowed the app onto the network.
    func signInMessage(on device: Platform) -> String {
        kind == .offline ? "Can’t reach a server at that address. Check that \(device.onHomeNetwork), and that \(device.localNetwork) allows Finances." : message
    }
    var signInMessage: String { signInMessage(on: .current) }
}

/// Turns what someone types into the server's address.
///
/// Plain HTTP carries the password and balances unencrypted, so it's allowed only for addresses on a home
/// network or Tailscale (whose traffic is already encrypted). Anywhere else must use HTTPS.
func serverURL(_ text: String) throws -> URL {
    let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let typedScheme = s.contains("://")
    guard !s.isEmpty, var c = URLComponents(string: typedScheme ? s : "http://\(s)"), let host = c.host?.lowercased(), !host.isEmpty, c.user == nil, c.password == nil else {
        throw Problem(message: "Enter the address you use for the web app, such as 192.168.1.20:8080.")
    }
    let local = isLocal(host)
    if !typedScheme {
        c.scheme = local ? "http" : "https"
        if local && c.port == nil { c.port = 8080 }
    }
    c.scheme = c.scheme?.lowercased()
    guard c.scheme == "https" || c.scheme == "http" else { throw Problem(message: "The address should start with http:// or https://.") }
    guard c.scheme == "https" || local else { throw Problem(message: "\(host) isn’t on your home network, so it needs https:// to keep your password private.") }
    c.path = ""; c.query = nil; c.fragment = nil
    guard let url = c.url else { throw Problem(message: "That address isn’t valid.") }
    return url
}

func isLocal(_ host: String) -> Bool {
    let h = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    if h.contains(":") {
        return h == "::1" || ["fe8", "fe9", "fea", "feb", "fc", "fd"].contains { h.hasPrefix($0) }
    }
    let parts = h.split(separator: ".", omittingEmptySubsequences: false)
    let n = parts.compactMap { UInt8($0) }
    if parts.count == 4 && n.count == 4 {
        return n[0] == 10 || n[0] == 127 || (n[0] == 192 && n[1] == 168) || (n[0] == 172 && (16...31).contains(n[1])) || (n[0] == 169 && n[1] == 254) || (n[0] == 100 && (64...127).contains(n[1]))
    }
    // A bare number such as 134744072 is another way to write an IP address, so it isn't a local name.
    if parts.count == 1 { return h.contains { $0.isLetter } && !h.hasPrefix("0x") }
    return [".local", ".localdomain", ".lan", ".home", ".home.arpa", ".internal", ".ts.net"].contains { h.hasSuffix($0) }
}

/// What to check when the server can't be reached, which depends on where it is.
func reachHint(_ server: URL, on device: Platform = .current) -> String {
    let host = server.host?.lowercased() ?? ""
    if isTailscale(host) { return "Check that Tailscale is connected on this \(device.name) and that the server is on." }
    return isLocal(host) ? "Check that \(device.onHomeNetwork) and that the server is on." : "Check your internet connection and that the server is on."
}

private func isTailscale(_ host: String) -> Bool {
    let n = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
    return host.hasSuffix(".ts.net") || (n.count == 4 && n[0] == 100 && n[1].map { (64...127).contains($0) } == true && n[2] != nil && n[3] != nil)
}

/// Following a redirect could send the sign-in somewhere else, so none are followed.
final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private extension URLResponse {
    var status: Int { (self as? HTTPURLResponse)?.statusCode ?? 0 }
}

/// What the server says about one page.
enum PageAnswer: Equatable {
    /// The copy whose tag was sent still stands.
    case unchanged
    case changed(Data, tag: String?)
}

struct Client: Sendable {
    /// Sends one request. Tests put their own here.
    typealias Transport = @Sendable (URLRequest, _ slow: Bool) async throws -> (Data, URLResponse)
    static let overTheNetwork: Transport = { try await session(slow: $1).data(for: $0) }

    let server: URL
    var token: String?
    var transport: Transport = Client.overTheNetwork

    /// No cookies and no URL cache: the token lives in the keychain, and saved figures in `Saved`.
    private static let quick = session(timeout: 15), patient = session(timeout: 120)
    private static func session(slow: Bool) -> URLSession { slow ? patient : quick }
    private static func session(timeout: TimeInterval) -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieStorage = nil
        c.urlCache = nil
        c.timeoutIntervalForRequest = timeout
        return URLSession(configuration: c, delegate: NoRedirects(), delegateQueue: nil)
    }

    /// `slow` is for work that keeps the server busy for a while before it answers.
    func data(_ method: String, _ path: String, body: (any Encodable)? = nil, slow: Bool = false) async throws -> Data {
        let (data, response) = try await exchange(method, path, body: body, slow: slow)
        guard (200..<300).contains(response.status) else { throw problem(response.status, data) }
        return data
    }

    /// Sends one file, the way a form on a web page does.
    func upload<T: Decodable>(_ path: String, filename: String, _ file: Data) async throws -> T {
        let mark = "finances-\(UUID().uuidString)"
        let name = filename.replacingOccurrences(of: "\"", with: "%22").replacingOccurrences(of: "\r", with: "%0D").replacingOccurrences(of: "\n", with: "%0A")
        let body = Data("--\(mark)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8) + file + Data("\r\n--\(mark)--\r\n".utf8)
        let (data, response) = try await exchange("POST", path, slow: true, raw: (body, "multipart/form-data; boundary=\(mark)"))
        guard (200..<300).contains(response.status) else { throw problem(response.status, data) }
        return try Self.decode(data)
    }

    /// A page, unless the server says the copy with this tag still stands.
    func page(_ path: String, tag: String?) async throws -> PageAnswer {
        let (data, response) = try await exchange("GET", path, tag: tag)
        if response.status == 304, tag != nil { return .unchanged }
        guard (200..<300).contains(response.status) else { throw problem(response.status, data) }
        // Something in front of the server may mark the tag as weak, and it comes in quotes.
        let new = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag")?.replacingOccurrences(of: "W/", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        return .changed(data, tag: new)
    }

    /// Many pages in one request. Nil when the server is too old to have it.
    func pages(_ asks: [PagesRequest.Ask]) async throws -> [PagesResult.Page]? {
        let (data, response) = try await exchange("POST", "/pages", body: PagesRequest(pages: asks), slow: true)
        if response.status == 404 { return nil }
        guard (200..<300).contains(response.status) else { throw problem(response.status, data) }
        return try (Self.decode(data) as PagesResult).pages
    }

    /// Sends a request and gets whatever the server says.
    private func exchange(_ method: String, _ path: String, body: (any Encodable)? = nil, slow: Bool = false, tag: String? = nil, raw: (data: Data, type: String)? = nil) async throws -> (Data, URLResponse) {
        guard let url = URL(string: "/api\(path)", relativeTo: server) else { throw Problem(message: "That address isn’t valid.") }
        var r = URLRequest(url: url)
        r.httpMethod = method
        // A request has a limit of its own, 60 seconds unless it says otherwise.
        r.timeoutInterval = Self.session(slow: slow).configuration.timeoutIntervalForRequest
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let tag { r.setValue("\"\(tag)\"", forHTTPHeaderField: "If-None-Match") }
        if let body {
            r.httpBody = try JSONEncoder().encode(body)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let raw {
            r.httpBody = raw.data
            r.setValue(raw.type, forHTTPHeaderField: "Content-Type")
        }
        do { return try await transport(r, slow) } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            if slow, (error as? URLError)?.code == .timedOut { throw Problem(kind: .offline, message: "Your server is taking a long time to answer. It may still finish, so look again in a few minutes.") }
            throw Problem(kind: .offline, message: "Can’t reach your server. \(reachHint(server))")
        }
    }

    /// What an answer other than success means.
    private func problem(_ code: Int, _ data: Data) -> Problem {
        if (300..<400).contains(code) { return Problem(message: "That address sends you to another one. Enter the final address, as your browser shows it.") }
        let message = (try? JSONDecoder().decode(ServerError.self, from: data))?.error
        // Something in front of the server answered for it.
        if (502...504).contains(code) { return Problem(kind: .offline, message: message ?? "Your server isn’t answering. Check that it’s on.") }
        return Problem(kind: code == 401 ? .signedOut : .other, message: message ?? "The server answered \(code).", refused: (400..<500).contains(code))
    }

    /// A page of the web app, such as /settings.
    func web(_ page: String) -> URL? { URL(string: "/#\(page)", relativeTo: server)?.absoluteURL }

    func send<T: Decodable>(_ method: String, _ path: String, body: (any Encodable)? = nil) async throws -> T {
        try Self.decode(try await data(method, path, body: body))
    }

    static func decode<T: Decodable>(_ data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) } catch {
            throw Problem(message: "The app didn’t understand the server’s answer. Check that the server and this app are both up to date.")
        }
    }

    /// Checks that this really is the finance server, then trades the password for a token.
    func signIn(password: String) async throws -> String {
        guard let info = try? JSONDecoder().decode(SessionInfo.self, from: try await data("GET", "/session")) else {
            throw Problem(message: "Something answered at that address, but it isn’t the finance app.")
        }
        if info.setup { throw Problem(kind: .noPassword, message: "Choose a password in the web app first, then sign in here.") }
        let r: SignedIn = try await send("POST", "/login", body: Credentials(password: password))
        return r.token
    }

    /// Chooses the first password of a new server, which also signs in.
    func setUp(password: String) async throws -> String {
        // The server's rule, said in words a person would use.
        guard password.count >= Credentials.shortest else { throw Problem(message: "Use at least \(Credentials.shortest) characters.") }
        let r: SignedIn = try await send("POST", "/setup", body: Credentials(password: password))
        return r.token
    }
}

/// The last answer for each screen, so the app still shows something away from home.
struct Saved: Sendable {
    let folder: URL

    private func file(_ path: String, _ ending: String = "json") -> URL {
        folder.appendingPathComponent(path.map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined() + ".\(ending)")
    }
    /// `at` is when the copy was last known to be right, and `tag` is the server's fingerprint of it.
    func read(_ path: String) -> (data: Data, at: Date, tag: String?)? {
        let f = file(path)
        guard let data = try? Data(contentsOf: f), let at = (try? FileManager.default.attributesOfItem(atPath: f.path))?[.modificationDate] as? Date else { return nil }
        return (data, at, try? String(contentsOf: file(path, "tag"), encoding: .utf8))
    }
    func write(_ path: String, _ data: Data, tag: String? = nil) {
        // An overview lists every account there is, closed ones too, so pages of any other are left over.
        if path.hasPrefix("/overview?"), let overview = try? JSONDecoder().decode(Overview.self, from: data) {
            let there = Set(overview.accounts.map(\.id))
            removeAccounts { !there.contains($0) }
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if os(iOS) || os(macOS)
        // Left out of backups.
        var dir = folder, v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? dir.setResourceValues(v)
        #endif
        // The old tag goes first and the new one comes last, so stopping part way never pairs old figures with a new tag.
        try? FileManager.default.removeItem(at: file(path, "tag"))
        guard put(data, file(path)) else { return }
        if let tag { _ = put(Data(tag.utf8), file(path, "tag")) }
    }
    private func put(_ data: Data, _ url: URL) -> Bool {
        #if os(iOS)
        // Encrypted while the phone is locked.
        let options: Data.WritingOptions = [.atomic, .completeFileProtection]
        #else
        let options: Data.WritingOptions = .atomic
        #endif
        return (try? data.write(to: url, options: options)) != nil
    }
    /// The server says this copy is still right, as of now.
    func confirm(_ path: String) { try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file(path).path) }
    func remove(_ path: String) {
        try? FileManager.default.removeItem(at: file(path, "tag"))
        try? FileManager.default.removeItem(at: file(path))
    }
    /// Every saved page of the accounts that match.
    func removeAccounts(where gone: (Int) -> Bool) {
        let start = file("/accounts/").deletingPathExtension().lastPathComponent
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(start) {
            if let id = Int(name.dropFirst(start.count).prefix { $0.isNumber }), gone(id) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
        }
    }
    func clear() { try? FileManager.default.removeItem(at: folder) }

    /// Said over a saved copy. `time` words the moment in the phone's time zone.
    static func note(at: Date, time: (Date) -> String = { $0.formatted(date: .abbreviated, time: .shortened) }) -> String { "Showing figures from \(time(at))." }
}
