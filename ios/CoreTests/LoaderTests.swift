import XCTest
@testable import FinanceCore

private struct Figure: Decodable, Equatable { let n: Int }
private func figure(_ n: Int) -> Data { Data("{\"n\":\(n)}".utf8) }

@MainActor final class LoaderTests: XCTestCase {
    private let loader = Loader<Figure>()

    /// A signed-in phone whose server answers every request with `n`.
    private func signedIn(_ n: Int = 1) -> (server: FakeServer, session: Session, saved: Saved) {
        let server = FakeServer { _ in (200, figure(n)) }
        let p = phone(server)
        return (server, p.session, p.saved)
    }
    private func offline(_ server: FakeServer) { server.answer = { _ in throw URLError(.notConnectedToInternet) } }
    private let unreachable = "Can’t reach your server. Check that your phone is on your home Wi-Fi and that the server is on."

    func testFirstLoad() async {
        let (server, session, saved) = signedIn()
        XCTAssertEqual(loader.status, .loading)
        await loader.load("/a", session)
        XCTAssertEqual(loader.value, Figure(n: 1))
        XCTAssertNil(loader.error)
        XCTAssertNil(loader.savedAt)
        XCTAssertEqual(loader.status, .fine)
        XCTAssertEqual(saved.read("/a")?.data, figure(1))
        XCTAssertEqual(server.log, ["GET /api/a"])
    }

    func testSavedCopyShowsFirst() async {
        let (server, session, saved) = signedIn()
        saved.write("/a", figure(7))
        let loader = loader
        server.answer = { _ in
            let shown = await MainActor.run { loader.value }
            XCTAssertEqual(shown, Figure(n: 7))
            return (200, figure(8))
        }
        await loader.load("/a", session)
        XCTAssertEqual(loader.value, Figure(n: 8))
        XCTAssertEqual(saved.read("/a")?.data, figure(8))
    }

    func testOfflineWithASavedCopy() async throws {
        let (server, session, saved) = signedIn()
        saved.write("/a", figure(7))
        offline(server)
        await loader.load("/a", session)
        XCTAssertEqual(loader.value, Figure(n: 7))
        XCTAssertEqual(loader.error, unreachable)
        let at = try XCTUnwrap(saved.read("/a")?.at)
        XCTAssertEqual(loader.savedAt, at)
        XCTAssertEqual(loader.status, .behind(unreachable, savedAt: at))
    }

    func testOfflineWithoutASavedCopy() async {
        let (server, session, _) = signedIn()
        offline(server)
        await loader.load("/a", session)
        XCTAssertNil(loader.value)
        XCTAssertNil(loader.savedAt)
        XCTAssertEqual(loader.status, .failed(unreachable))
    }

    func testRetryClearsTheError() async {
        let (server, session, _) = signedIn()
        offline(server)
        await loader.load("/a", session)
        server.answer = { _ in (200, figure(2)) }
        await loader.load("/a", session)
        XCTAssertEqual(loader.value, Figure(n: 2))
        XCTAssertNil(loader.error)
        XCTAssertEqual(loader.status, .fine)
    }

    func testAnotherPathOfflineWithItsOwnCopy() async throws {
        let (server, session, saved) = signedIn()
        await loader.load("/a", session)
        saved.write("/b", figure(9))
        offline(server)
        await loader.load("/b", session)
        XCTAssertEqual(loader.value, Figure(n: 9))
        XCTAssertEqual(loader.savedAt, try XCTUnwrap(saved.read("/b")?.at))
    }

    // What happens today: with nothing saved for the new path, the old path's figures stay on screen
    // under the error, with no "Showing figures from" note.
    func testAnotherPathOfflineWithoutACopy() async {
        let (server, session, _) = signedIn()
        await loader.load("/a", session)
        offline(server)
        await loader.load("/b", session)
        XCTAssertEqual(loader.value, Figure(n: 1))
        XCTAssertNil(loader.savedAt)
        XCTAssertEqual(loader.status, .behind(unreachable, savedAt: nil))
    }

    func testUnreadableSavedCopyIsIgnored() async {
        let (server, session, saved) = signedIn()
        saved.write("/a", Data("nonsense".utf8))
        offline(server)
        await loader.load("/a", session)
        XCTAssertNil(loader.value)
        XCTAssertNil(loader.savedAt)
        XCTAssertEqual(loader.status, .failed(unreachable))
    }

    func testUnreadableAnswerIsNotSaved() async {
        let (server, session, saved) = signedIn()
        saved.write("/a", figure(7))
        server.answer = { _ in (200, Data("{}".utf8)) }
        await loader.load("/a", session)
        XCTAssertEqual(loader.value, Figure(n: 7))
        XCTAssertEqual(loader.error, "The app didn’t understand the server’s answer. Check that the server and this app are both up to date.")
        XCTAssertEqual(saved.read("/a")?.data, figure(7))
    }

    func testCancelledRequestChangesNothing() async {
        let (server, session, _) = signedIn()
        await loader.load("/a", session)
        server.answer = { _ in throw URLError(.cancelled) }
        await loader.load("/a", session)
        XCTAssertEqual(loader.value, Figure(n: 1))
        XCTAssertEqual(loader.status, .fine)
    }

    /// The load's task is cancelled while the server is answering, with figures or with a failure.
    func testAnswerToACancelledLoadIsDropped() async {
        let answers: [FakeServer.Answer] = [
            { _ in withUnsafeCurrentTask { $0?.cancel() }; return (200, figure(2)) },
            { _ in withUnsafeCurrentTask { $0?.cancel() }; throw URLError(.timedOut) },
        ]
        for answer in answers {
            let (server, session, saved) = signedIn()
            let loader = Loader<Figure>()
            await loader.load("/a", session)
            server.answer = answer
            await Task { await loader.load("/a", session) }.value
            XCTAssertEqual(loader.value, Figure(n: 1))
            XCTAssertNil(loader.error)
            XCTAssertEqual(saved.read("/a")?.data, figure(1))
        }
    }

    func testSignedOutShowsNoError() async {
        let (server, session, _) = signedIn()
        server.answer = { _ in reply(401) }
        await loader.load("/a", session)
        XCTAssertNil(loader.error)
        XCTAssertNotNil(session.notice)
    }
}
