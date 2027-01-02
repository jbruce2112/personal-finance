import XCTest
@testable import FinanceCore

@MainActor final class LookTests: XCTestCase {
    private func setUpLook(stored: String? = nil, _ answer: @escaping FakeServer.Answer = { _ in reply() }) -> (Look, Session, FakeServer, UserDefaults) {
        let server = FakeServer(answer), defaults = freshDefaults()
        if let stored { defaults.set(stored, forKey: "color") }
        return (Look(defaults: defaults), phone(server).session, server, defaults)
    }

    func testStartsFromTheStoredColor() async {
        for (stored, color) in [(nil, AppColor.blue), ("pink", .pink), ("mauve", .blue)] {
            XCTAssertEqual(setUpLook(stored: stored).0.color, color)
        }
    }

    func testLoadShowsAndStoresTheServersColor() async {
        let (look, session, server, defaults) = setUpLook { _ in reply(200, ["color": "teal"]) }
        await look.load(session)
        XCTAssertEqual(look.color, .teal)
        XCTAssertEqual(defaults.string(forKey: "color"), "teal")
        XCTAssertEqual(server.log, ["GET /api/settings"])
    }

    func testLoadKeepsTheColorWhenItCannot() async {
        let answers: [FakeServer.Answer] = [
            { _ in reply(200, ["color": "mauve"]) }, { _ in reply() }, { _ in reply(500) }, { _ in throw URLError(.cannotConnectToHost) },
        ]
        for answer in answers {
            let (look, session, _, defaults) = setUpLook(stored: "green", answer)
            await look.load(session)
            XCTAssertEqual(look.color, .green)
            XCTAssertEqual(defaults.string(forKey: "color"), "green")
        }
    }

    func testChooseShowsAtOnceAndTellsTheServer() async throws {
        let (look, session, server, defaults) = setUpLook()
        server.answer = { _ in
            let shown = await MainActor.run { look.color }
            XCTAssertEqual(shown, .purple)
            return reply()
        }
        try await look.choose(.purple, session)
        XCTAssertEqual(look.color, .purple)
        XCTAssertEqual(defaults.string(forKey: "color"), "purple")
        XCTAssertEqual(server.log, ["PUT /api/settings"])
        XCTAssertEqual(server.requests.first.flatMap(sent), ["color": "purple"])
    }

    func testChooseGoesBackOnFailure() async {
        let (look, session, _, defaults) = setUpLook(stored: "green") { _ in reply(500, ["error": "Broken."]) }
        do { try await look.choose(.pink, session); XCTFail("chosen") } catch { XCTAssertEqual(error.localizedDescription, "Broken.") }
        XCTAssertEqual(look.color, .green)
        XCTAssertEqual(defaults.string(forKey: "color"), "green")
    }

    func testAFailedChoiceDoesNotUndoANewerOne() async {
        let (look, session, server, defaults) = setUpLook()
        server.answer = { request in
            guard sent(request)?["color"] as? String == "teal" else { return reply() }
            // The second choice is made while the first is still on its way.
            try await look.choose(.pink, session)
            return reply(500)
        }
        do { try await look.choose(.teal, session); XCTFail("chosen") } catch {}
        XCTAssertEqual(look.color, .pink)
        XCTAssertEqual(defaults.string(forKey: "color"), "pink")
    }

    func testTwoFailuresGoBackToTheColorTheServerHas() async {
        let (look, session, server, defaults) = setUpLook(stored: "green")
        server.answer = { request in
            if sent(request)?["color"] as? String == "teal" { try? await look.choose(.pink, session) }
            return reply(500)
        }
        do { try await look.choose(.teal, session); XCTFail("chosen") } catch {}
        XCTAssertEqual(look.color, .green)
        XCTAssertEqual(defaults.string(forKey: "color"), "green")
    }

    func testAnEarlierChoiceThatWorkedIsShownWhenALaterOneFailed() async throws {
        let (look, session, server, _) = setUpLook(stored: "green")
        server.answer = { request in
            guard sent(request)?["color"] as? String == "teal" else { return reply(500) }
            try? await look.choose(.pink, session)
            return reply()
        }
        try await look.choose(.teal, session)
        XCTAssertEqual(look.color, .teal)
    }

    func testAnAnswerAskedForBeforeAChoiceIsIgnored() async {
        let (look, session, server, _) = setUpLook()
        server.answer = { request in
            guard request.httpMethod == "GET" else { return reply() }
            try await look.choose(.pink, session)
            return reply(200, ["color": "teal"])
        }
        await look.load(session)
        XCTAssertEqual(look.color, .pink)
        XCTAssertEqual(server.log, ["GET /api/settings", "PUT /api/settings"])
    }

    func testSpendingColor() {
        XCTAssertEqual(AppColor.allCases.map(\.spend), [.blue, .blue, .blue, .purple, .pink])
    }
}
