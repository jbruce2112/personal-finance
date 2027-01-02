import XCTest
@testable import FinanceCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class ClientTests: XCTestCase {
    private func client(_ server: FakeServer, _ address: String = "http://nas:8080", token: String? = nil) -> Client {
        Client(server: URL(string: address)!, token: token, transport: server.transport)
    }
    private func problem(_ work: () async throws -> Any, file: StaticString = #filePath, line: UInt = #line) async -> Problem? {
        do { _ = try await work(); XCTFail("no problem", file: file, line: line) } catch let p as Problem { return p } catch { XCTFail("\(error)", file: file, line: line) }
        return nil
    }

    func testRequest() async throws {
        let server = FakeServer { _ in (200, Data("ok".utf8)) }
        let data = try await client(server).data("GET", "/overview?range=1y")
        XCTAssertEqual(data, Data("ok".utf8))
        let r = try XCTUnwrap(server.requests.first)
        XCTAssertEqual(r.url?.absoluteString, "http://nas:8080/api/overview?range=1y")
        XCTAssertEqual(r.httpMethod, "GET")
        XCTAssertNil(bearer(r))
        XCTAssertNil(r.httpBody)
        XCTAssertNil(r.value(forHTTPHeaderField: "Content-Type"))
        XCTAssertEqual(r.timeoutInterval, 15)
        XCTAssertEqual(server.slow, [false])
    }

    func testRequestWithTokenAndBody() async throws {
        let server = FakeServer()
        _ = try await client(server, token: "abc").data("POST", "/prices/refresh", body: ColorChoice(color: "teal"), slow: true)
        let r = try XCTUnwrap(server.requests.first)
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertEqual(bearer(r), "Bearer abc")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(sent(r), ["color": "teal"])
        XCTAssertEqual(r.timeoutInterval, 120)
        XCTAssertEqual(server.slow, [true])
    }

    func testSendDecodes() async throws {
        let c: ColorChoice = try await client(FakeServer { _ in reply(201, ["color": "pink"]) }).send("GET", "/settings")
        XCTAssertEqual(c.known, .pink)
    }

    func testStatusCodes() async {
        func failure(_ code: Int, _ body: JSON = [:]) async -> Problem? {
            await problem { try await client(FakeServer { _ in reply(code, body) }).data("GET", "/x") }
        }
        let moved = Problem(message: "That address sends you to another one. Enter the final address, as your browser shows it.")
        for code in [301, 302, 308] { let p = await failure(code); XCTAssertEqual(p, moved) }
        var p = await failure(401, ["error": "Sign in again."])
        XCTAssertEqual(p, Problem(kind: .signedOut, message: "Sign in again.", refused: true))
        p = await failure(404, ["error": "No such account."])
        XCTAssertEqual(p, Problem(message: "No such account.", refused: true))
        p = await failure(404)
        XCTAssertEqual(p, Problem(message: "The server answered 404.", refused: true))
        for code in [502, 503, 504] {
            p = await failure(code)
            XCTAssertEqual(p, Problem(kind: .offline, message: "Your server isn’t answering. Check that it’s on."))
            p = await failure(code, ["error": "Updating."])
            XCTAssertEqual(p, Problem(kind: .offline, message: "Updating."))
        }
        p = await failure(505)
        XCTAssertEqual(p, Problem(message: "The server answered 505."))
    }

    func testNotAWebAnswer() async {
        let c = Client(server: URL(string: "http://nas")!, transport: { r, _ in (Data(), URLResponse(url: r.url!, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)) })
        let p = await problem { try await c.data("GET", "/x") }
        XCTAssertEqual(p, Problem(message: "The server answered 0."))
    }

    func testCancelled() async {
        let errors: [any Error & Sendable] = [CancellationError(), URLError(.cancelled)]
        for error in errors {
            for slow in [false, true] {
                do {
                    _ = try await client(FakeServer { _ in throw error }).data("GET", "/x", slow: slow)
                    XCTFail("answered")
                } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
            }
        }
    }

    func testNoConnection() async {
        let hints = [
            "http://192.168.1.20:8080": "Check that \(Platform.current.onHomeNetwork) and that the server is on.",
            "http://100.101.2.3:8080": "Check that Tailscale is connected on this \(Platform.current.name) and that the server is on.",
            "https://money.example.com": "Check your internet connection and that the server is on.",
        ]
        for (address, hint) in hints {
            let p = await problem { try await client(FakeServer { _ in throw URLError(.cannotConnectToHost) }, address).data("GET", "/x") }
            XCTAssertEqual(p, Problem(kind: .offline, message: "Can’t reach your server. \(hint)"))
        }
    }

    func testTimeouts() async {
        let server = FakeServer { _ in throw URLError(.timedOut) }
        var p = await problem { try await client(server).data("POST", "/prices/refresh", slow: true) }
        XCTAssertEqual(p, Problem(kind: .offline, message: "Your server is taking a long time to answer. It may still finish, so look again in a few minutes."))
        p = await problem { try await client(server).data("GET", "/x") }
        XCTAssertEqual(p, Problem(kind: .offline, message: "Can’t reach your server. Check that \(Platform.current.onHomeNetwork) and that the server is on."))
    }

    func testRedirectsAreNotFollowed() {
        let url = URL(string: "http://nas/api/login")!, elsewhere = URLRequest(url: URL(string: "http://example.com")!)
        let task = URLSession.shared.dataTask(with: url)
        let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: nil)!
        var answered = false
        NoRedirects().urlSession(.shared, task: task, willPerformHTTPRedirection: response, newRequest: elsewhere) { next in
            answered = true
            XCTAssertNil(next)
        }
        XCTAssertTrue(answered)
    }

    func testSignIn() async throws {
        let server = FakeServer { signInAnswer($0) }
        let token = try await client(server).signIn(password: "right")
        XCTAssertEqual(token, "new")
        XCTAssertEqual(server.log, ["GET /api/session", "POST /api/login"])
        XCTAssertNil(server.requests[0].httpBody)
        XCTAssertNil(server.requests[0].url?.query)
        XCTAssertEqual(server.requests[1].url?.absoluteString, "http://nas:8080/api/login")
        XCTAssertEqual(sent(server.requests[1]), ["password": "right"])
        XCTAssertNil(bearer(server.requests[1]))
    }

    func testSignInRefused() async {
        let server = FakeServer { signInAnswer($0) }
        let p = await problem { try await client(server).signIn(password: "wrong") }
        XCTAssertEqual(p, Problem(kind: .signedOut, message: "That password isn’t right.", refused: true))
    }

    func testSignInNeedsSetup() async {
        let server = FakeServer { _ in reply(200, ["setup": true, "authed": false]) }
        let p = await problem { try await client(server).signIn(password: "right") }
        XCTAssertEqual(p, Problem(kind: .noPassword, message: "Choose a password in the web app first, then sign in here."))
        XCTAssertEqual(server.log, ["GET /api/session"])
    }

    func testSignInSomewhereElse() async {
        for body in ["<!doctype html><title>Router</title>", "{\"ok\":true}"] {
            let server = FakeServer { _ in (200, Data(body.utf8)) }
            let p = await problem { try await client(server).signIn(password: "right") }
            XCTAssertEqual(p, Problem(message: "Something answered at that address, but it isn’t the finance app."))
            XCTAssertEqual(server.log, ["GET /api/session"], "the password stays here")
        }
    }

    func testWebPage() {
        let c = Client(server: URL(string: "https://money.example.com:8443")!)
        XCTAssertEqual(c.web("/settings")?.absoluteString, "https://money.example.com:8443/#/settings")
        XCTAssertEqual(c.web("/accounts/3")?.absoluteString, "https://money.example.com:8443/#/accounts/3")
    }
}
