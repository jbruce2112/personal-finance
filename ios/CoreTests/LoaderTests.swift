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
    private let unreachable = "Can’t reach your server. Check that \(Platform.current.onHomeNetwork) and that the server is on."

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
        server.answer = { request in
            // Loading ahead asks for other things afterwards.
            guard request.url!.path == "/api/a" else { return (200, figure(8)) }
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

    private let missedNote = "What you picked isn’t saved on this \(Platform.current.name) yet."

    /// What the screen would be told, in order.
    private func load(_ path: String, _ session: Session) async -> [Bool] {
        var told: [Bool] = []
        await loader.load(path, session) { told.append($0) }
        return told
    }

    func testAnotherPathOfflineWithoutACopy() async throws {
        let (server, session, saved) = signedIn()
        var told = await load("/a", session)
        XCTAssertEqual(told, [true])
        offline(server)
        told = await load("/b", session)
        XCTAssertEqual(told, [false])
        XCTAssertEqual(loader.value, Figure(n: 1))
        let at = try XCTUnwrap(saved.read("/a")?.at)
        XCTAssertEqual(loader.status, .behind(unreachable, savedAt: at))
        XCTAssertEqual(loader.missedNote, missedNote)
        // The choice goes back, which asks for the page that's shown. That settles, and what was missed is still said.
        told = await load("/a", session)
        XCTAssertEqual(told, [true])
        XCTAssertEqual(loader.missedNote, missedNote)
        XCTAssertEqual(loader.status, .behind(unreachable, savedAt: at))
        // Until a load succeeds.
        server.answer = { _ in (200, figure(1)) }
        told = await load("/a", session)
        XCTAssertNil(loader.missedNote)
        XCTAssertEqual(loader.status, .fine)
    }

    func testWhatWasMissedIsForgottenWhenAnotherPageIsAskedFor() async {
        let (server, session, saved) = signedIn()
        await loader.load("/a", session)
        saved.write("/c", figure(3))
        offline(server)
        await loader.load("/b", session)
        let told = await load("/c", session)
        XCTAssertEqual(told, [true])
        XCTAssertEqual(loader.value, Figure(n: 3))
        XCTAssertNil(loader.missedNote)
    }

    /// A server that answers with an error has its say, and nothing goes back.
    func testOtherFailuresDoNotGoBack() async {
        let (server, session, _) = signedIn()
        await loader.load("/a", session)
        server.answer = { _ in reply(500, ["error": "Broken."]) }
        let told = await load("/b", session)
        XCTAssertEqual(told, [])
        XCTAssertNil(loader.missedNote)
        XCTAssertEqual(loader.error, "Broken.")
    }

    func testNothingToGoBackTo() async {
        let (server, session, _) = signedIn()
        offline(server)
        let told = await load("/a", session)
        XCTAssertEqual(told, [])
        XCTAssertNil(loader.missedNote)
    }

    func testSavedPageOpensAtOnceAndOffline() async {
        let (server, session, saved) = signedIn()
        saved.write("/a", figure(7))
        offline(server)
        let told = await load("/a", session)
        XCTAssertEqual(told, [true])
        XCTAssertEqual(loader.value, Figure(n: 7))
        XCTAssertNil(loader.missedNote)
    }

    /// The same page loads again, and a newer copy has arrived on the phone since. It and its time are what's shown.
    func testNewerCopyOfTheShownPage() async throws {
        let (server, session, saved) = signedIn()
        await loader.load("/a", session)
        saved.write("/a", figure(5))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: saved.folder.appendingPathComponent("_a.json").path)
        offline(server)
        await loader.load("/a", session)
        XCTAssertEqual(loader.value, Figure(n: 5))
        XCTAssertEqual(loader.savedAt, try XCTUnwrap(saved.read("/a")?.at))
    }

    /// A slow answer for a page that's no longer the one asked for changes nothing on screen.
    func testAnOlderRequestDoesNotReplaceANewerOne() async {
        let (server, session, _) = signedIn()
        let loader = loader
        server.answer = { request in
            if request.url!.path == "/api/a" { await loader.load("/b", session) }
            return (200, figure(request.url!.path == "/api/a" ? 1 : 2))
        }
        let told = await load("/a", session)
        XCTAssertEqual(told, [])
        XCTAssertEqual(loader.value, Figure(n: 2))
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
