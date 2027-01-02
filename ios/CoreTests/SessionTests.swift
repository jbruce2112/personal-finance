import XCTest
@testable import FinanceCore

@MainActor final class SessionTests: XCTestCase {
    private let ended = "Your sign-in has ended. Please sign in again."
    private let home = URL(string: "http://nas:8080")!

    /// Puts something everywhere that signing out should clear.
    private func fill(_ session: Session, _ saved: Saved) {
        saved.write("/overview", Data("x".utf8))
        session.checkin.typed = [1: "5"]
    }
    /// Has the server end the session.
    private func endSession(_ session: Session) async {
        do { try await session.run { _ in throw Problem(kind: .signedOut, message: "Sign in.") }; XCTFail("ran") } catch { XCTAssertTrue(error is CancellationError) }
    }

    func testStartsSignedOut() async throws {
        let p = phone(FakeServer(), token: nil, address: nil)
        XCTAssertNil(p.session.client)
        XCTAssertNil(p.session.notice)
        XCTAssertEqual(p.session.version, 0)
        XCTAssertNil(p.session.web("/settings"))
    }

    func testStartsSignedIn() async throws {
        let server = FakeServer()
        let p = phone(server)
        XCTAssertEqual(p.session.client?.server, home)
        XCTAssertEqual(p.session.client?.token, "old")
        _ = try await p.session.run { try await $0.data("GET", "/x") }
        XCTAssertEqual(server.requests.first.flatMap(bearer), "Bearer old")
    }

    func testStartsWithAServerButNoToken() async throws {
        let p = phone(FakeServer(), token: nil)
        XCTAssertEqual(p.session.client?.server, home)
        XCTAssertNil(p.session.client?.token)
    }

    func testSignIn() async throws {
        let server = FakeServer { signInAnswer($0) }
        let p = phone(server)
        await endSession(p.session)
        XCTAssertEqual(p.session.notice, ended)
        p.saved.write("/overview", Data("x".utf8))
        // The token is written before anything else changes.
        var checked = false
        p.tokens.onWrite = {
            MainActor.assumeIsolated {
                checked = true
                XCTAssertNotNil(p.saved.read("/overview"))
                XCTAssertEqual(p.defaults.url(forKey: "server"), self.home)
                XCTAssertEqual(p.session.notice, self.ended)
                XCTAssertNil(p.session.client?.token)
            }
        }
        try await p.session.signIn(address: "192.168.1.20", password: "right")
        XCTAssertTrue(checked)
        let url = URL(string: "http://192.168.1.20:8080")!
        XCTAssertEqual(p.tokens.token, "new")
        XCTAssertEqual(p.defaults.url(forKey: "server"), url)
        XCTAssertEqual(p.session.client?.server, url)
        XCTAssertEqual(p.session.client?.token, "new")
        XCTAssertNil(p.session.notice)
        XCTAssertNil(p.saved.read("/overview"))
        // It's still signed in the next time the app starts.
        let next = Session(tokens: p.tokens, defaults: p.defaults, saved: p.saved, transport: server.transport)
        XCTAssertEqual(next.client?.server, url)
        XCTAssertEqual(next.client?.token, "new")
        _ = try await next.run { try await $0.data("GET", "/x") }
        XCTAssertEqual(server.requests.last.flatMap(bearer), "Bearer new")
    }

    private func assertUnchanged(_ p: (session: Session, tokens: FakeTokens, defaults: UserDefaults, saved: Saved), file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(p.session.client, file: file, line: line)
        XCTAssertNil(p.tokens.token, file: file, line: line)
        XCTAssertNil(p.defaults.url(forKey: "server"), file: file, line: line)
        XCTAssertNotNil(p.saved.read("/overview"), file: file, line: line)
    }

    func testSignInWithABadAddressOrPassword() async throws {
        let server = FakeServer { signInAnswer($0) }
        let p = phone(server, token: nil, address: nil)
        p.saved.write("/overview", Data("x".utf8))
        do { try await p.session.signIn(address: "http://money.example.com", password: "right"); XCTFail("signed in") } catch {}
        XCTAssertEqual(server.log, [])
        assertUnchanged(p)
        do { try await p.session.signIn(address: "nas", password: "wrong"); XCTFail("signed in") } catch let e as Problem { XCTAssertEqual(e.message, "That password isn’t right.") }
        assertUnchanged(p)
    }

    func testSignInThatCannotKeepTheToken() async throws {
        let p = phone(FakeServer { signInAnswer($0) }, token: nil, address: nil)
        p.saved.write("/overview", Data("x".utf8))
        p.tokens.failure = Problem(message: "Couldn’t save.")
        do { try await p.session.signIn(address: "nas", password: "right"); XCTFail("signed in") } catch let e as Problem { XCTAssertEqual(e.message, "Couldn’t save.") }
        assertUnchanged(p)
    }

    func testSignOut() async throws {
        let server = FakeServer()
        let p = phone(server)
        fill(p.session, p.saved)
        await p.session.signOut()
        XCTAssertNil(p.tokens.token)
        XCTAssertNil(p.saved.read("/overview"))
        XCTAssertEqual(p.session.checkin, CheckinDraft())
        XCTAssertNil(p.session.client?.token)
        XCTAssertEqual(p.session.client?.server, home)
        XCTAssertNil(p.session.notice)
        XCTAssertEqual(server.log, ["POST /api/logout"])
        XCTAssertEqual(server.requests.first.flatMap(bearer), "Bearer old")
    }

    func testSignOutAwayFromTheServer() async throws {
        let server = FakeServer { _ in throw URLError(.cannotConnectToHost) }
        let p = phone(server)
        fill(p.session, p.saved)
        await p.session.signOut()
        XCTAssertNil(p.tokens.token)
        XCTAssertNil(p.saved.read("/overview"))
        XCTAssertEqual(p.session.checkin, CheckinDraft())
        XCTAssertNil(p.session.client?.token)
        XCTAssertEqual(server.log, ["POST /api/logout"])
    }

    func testRunWithoutAToken() async {
        for address in [nil, "http://nas:8080"] {
            let p = phone(FakeServer(), token: nil, address: address)
            do { try await p.session.run { _ in XCTFail("ran") }; XCTFail("no error") } catch { XCTAssertTrue(error is CancellationError) }
        }
    }

    func testServerEndsTheSession() async throws {
        let server = FakeServer { _ in reply(401, ["error": "Sign in."]) }
        let p = phone(server)
        fill(p.session, p.saved)
        do { _ = try await p.session.run { try await $0.data("GET", "/overview") }; XCTFail("answered") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(p.session.notice, ended)
        XCTAssertNil(p.tokens.token)
        XCTAssertNil(p.saved.read("/overview"))
        XCTAssertEqual(p.session.checkin, CheckinDraft())
        XCTAssertNil(p.session.client?.token)
        XCTAssertEqual(server.log, ["GET /api/overview"])
    }

    func testALateRefusalDoesNotEndANewerSession() async throws {
        let server = FakeServer { $0.url!.path == "/api/overview" ? reply(401) : signInAnswer($0) }
        let p = phone(server)
        do {
            _ = try await p.session.run { old in
                // Signed in again while this request was on its way.
                try await p.session.signIn(address: "nas", password: "right")
                p.saved.write("/cash", Data("x".utf8))
                p.session.checkin.typed = [1: "5"]
                return try await old.data("GET", "/overview")
            }
            XCTFail("answered")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(server.requests.last.flatMap(bearer), "Bearer old")
        XCTAssertEqual(p.session.client?.token, "new")
        XCTAssertEqual(p.tokens.token, "new")
        XCTAssertNil(p.session.notice)
        XCTAssertNotNil(p.saved.read("/cash"))
        XCTAssertEqual(p.session.checkin.typed, [1: "5"])
    }

    func testARefusalAfterSignOutSaysNothing() async throws {
        let p = phone(FakeServer())
        do {
            try await p.session.run { _ in
                await p.session.signOut()
                throw Problem(kind: .signedOut, message: "Sign in.")
            }
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertNil(p.session.notice)
    }

    func testOtherProblemsPassThrough() async {
        let p = phone(FakeServer { _ in reply(500, ["error": "Broken."]) })
        do { _ = try await p.session.run { try await $0.data("GET", "/x") }; XCTFail("answered") } catch { XCTAssertEqual(error as? Problem, Problem(message: "Broken.")) }
        XCTAssertEqual(p.tokens.token, "old")
        XCTAssertNil(p.session.notice)
    }

    func testRefresh() async {
        let p = phone(FakeServer())
        p.session.refresh(); p.session.refresh()
        XCTAssertEqual(p.session.version, 2)
    }

    func testWebLinks() async {
        let p = phone(FakeServer(), token: nil)
        XCTAssertEqual(p.session.web("/retirement")?.absoluteString, "http://nas:8080/#/retirement")
    }
}
