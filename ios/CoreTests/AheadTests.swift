import XCTest
@testable import FinanceCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private struct Figure: Decodable, Equatable { let n: Int }
private func figure(_ n: Int) -> String { "{\"n\":\(n)}" }

private func overviewText(_ accounts: [JSON]) -> String {
    let o: JSON = ["net": 0, "assets": 0, "debts": 0, "byGroup": JSON(), "accounts": accounts, "series": [JSON](), "goals": [JSON]()]
    return String(decoding: try! JSONSerialization.data(withJSONObject: o, options: .sortedKeys), as: UTF8.self)
}
private let overviews = Overview.ranges.map { "/overview?range=\($0.0)" }
private let tabs = ["/retirement", "/cash", "/holdings", "/checkin", "/changes?by=month", "/changes?by=year"]
private func ranges(_ id: Int) -> [String] { ["1m", "6m", "ytd", "1y", "5y", "all"].map { "/accounts/\(id)?range=\($0)" } }

/// The finance server's pages: a tag on each, and many at once.
private final class Pages: @unchecked Sendable {
    let server = FakeServer()
    var texts: [String: String] = [:]
    /// Pages that fail in a batch, and with what.
    var status: [String: Int] = [:]
    /// Every batch asked for.
    private(set) var batches: [[(path: String, tag: String?)]] = []
    /// A server from before tags and batches.
    var isOld = false
    /// Runs while a batch is on its way.
    var during: @Sendable () async -> Void = {}

    init(accounts: [Int] = [1, 2]) {
        let list = accounts.map { account(id: $0) } + [account(id: 9, closed: true)]
        for path in overviews { texts[path] = overviewText(list) }
        for path in tabs + accounts.map({ "/accounts/\($0)" }) + accounts.flatMap(ranges) { texts[path] = figure(1) }
        server.answer = { [self] in try await answer($0) }
        server.headers = { [self] request in
            guard !isOld, let text = texts[Self.path(request)] else { return [:] }
            return ["ETag": "\"\(Self.tag(text))\""]
        }
    }
    static func tag(_ text: String) -> String { "t\(UInt(bitPattern: text.hashValue))" }
    static func path(_ request: URLRequest) -> String { String(request.url!.absoluteString.components(separatedBy: "/api")[1]) }

    private func answer(_ request: URLRequest) async throws -> (Int, Data) {
        let path = Self.path(request)
        guard path == "/pages" else {
            guard let text = texts[path] else { return reply(404, ["error": "Not found"]) }
            if request.value(forHTTPHeaderField: "If-None-Match") == "\"\(Self.tag(text))\"" { return (304, Data()) }
            return (200, Data(text.utf8))
        }
        let asks = (sent(request)!["pages"] as! [[String: String]]).map { (path: $0["path"]!, tag: $0["tag"]) }
        batches.append(asks)
        await during()
        if isOld { return reply(404, ["error": "Not found"]) }
        let pages: [JSON] = asks.map { ask -> JSON in
            if let code = status[ask.path] { return ["path": ask.path, "status": code] }
            guard let text = texts[ask.path] else { return ["path": ask.path, "status": 404] }
            let tag = Self.tag(text)
            return json(["path": ask.path, "tag": tag, "body": tag == ask.tag ? nil : text])
        }
        return reply(200, ["pages": pages])
    }
    var asked: [[String]] { batches.map { $0.map(\.path) } }
}

@MainActor final class AheadTests: XCTestCase {
    /// A signed-in phone, and the server it talks to.
    private func start(_ pages: Pages = Pages()) -> (pages: Pages, session: Session, saved: Saved) {
        let p = phone(pages.server)
        return (pages, p.session, p.saved)
    }
    /// A screen loads `path`, and whatever that sets off finishes.
    @discardableResult private func visit(_ path: String, _ session: Session, wait: Bool = true) async -> Loader<Done> {
        let loader = Loader<Done>()
        await loader.load(path, session)
        if wait { await session.ahead.task?.value }
        return loader
    }
    private func file(_ saved: Saved, _ name: String) -> String { saved.folder.appendingPathComponent(name).path }
    private func number(_ path: String) throws -> Int { try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: path)[.systemFileNumber] as? Int) }

    func testTheScreenGoesFirstAndAloneThenEverythingElse() async throws {
        let (pages, session, saved) = start()
        await visit("/retirement", session, wait: false)
        XCTAssertEqual(pages.server.log, ["GET /api/retirement"])
        await session.ahead.task?.value
        let first = overviews + tabs.filter { $0 != "/retirement" }
        // No overview was on the phone, so the accounts came to light with the answer.
        XCTAssertEqual(pages.asked, [first, ["/accounts/1", "/accounts/2"]])
        XCTAssertEqual(pages.server.log.count, 3)
        XCTAssertEqual(pages.server.slow, [false, true, true])
        for path in first + ["/retirement", "/accounts/1", "/accounts/2"] {
            XCTAssertEqual(saved.read(path)?.data, Data(pages.texts[path]!.utf8), path)
            XCTAssertEqual(saved.read(path)?.tag, Pages.tag(pages.texts[path]!), path)
        }
        XCTAssertNil(saved.read("/accounts/9"))
        XCTAssertNil(session.ahead.task)
    }

    func testOneRequestWhenTheAccountsAreKnown() async {
        let (pages, session, _) = start()
        await visit("/overview?range=1y", session)
        XCTAssertEqual(pages.asked, [overviews.filter { $0 != "/overview?range=1y" } + tabs + ["/accounts/1", "/accounts/2"]])
    }

    func testOncePerReasonToLoadAndAccountRangesOncePerAccount() async {
        let (pages, session, _) = start()
        await visit("/cash", session)
        XCTAssertEqual(pages.batches.count, 2)
        // Nothing more is due after other screens.
        await visit("/holdings", session)
        await visit("/cash", session)
        XCTAssertEqual(pages.batches.count, 2)
        await visit("/accounts/1", session)
        await visit("/accounts/1?range=5y", session)
        XCTAssertEqual(Array(pages.asked.dropFirst(2)), [ranges(1)])
        await visit("/accounts/2?range=5y", session)
        XCTAssertEqual(pages.asked.last, ranges(2).filter { $0 != "/accounts/2?range=5y" })
        XCTAssertEqual(pages.batches.count, 4)
        session.refresh()
        await visit("/accounts/1", session)
        XCTAssertEqual(pages.batches.count, 6)
        XCTAssertEqual(pages.asked.last, ranges(1))
    }

    func testAgainAfterSignIn() async throws {
        let pages = Pages(), answer = pages.server.answer
        pages.server.answer = { ["/api/session", "/api/login"].contains($0.url!.path) ? signInAnswer($0) : try await answer($0) }
        let p = phone(pages.server)
        await visit("/cash", p.session)
        try await p.session.signIn(address: "nas", password: "right")
        XCTAssertNil(p.saved.read("/holdings"))
        await visit("/cash", p.session)
        XCTAssertEqual(pages.batches.count, 4)
    }

    func testNothingAheadAfterAFailedLoadOrASavedCopy() async {
        let (pages, session, saved) = start()
        saved.write("/cash", Data(figure(1).utf8))
        let answer = pages.server.answer
        pages.server.answer = { _ in throw URLError(.notConnectedToInternet) }
        let shown = await visit("/cash", session)
        XCTAssertNotNil(shown.savedAt)
        await visit("/holdings", session)
        XCTAssertNil(session.ahead.task)
        pages.server.answer = { _ in reply(500) }
        await visit("/cash", session)
        XCTAssertEqual(pages.batches.count, 0)
        pages.server.answer = answer
        await visit("/cash", session)
        XCTAssertEqual(pages.batches.count, 2)
    }

    func testAnOldScreensAnswerSetsNothingOff() async {
        let (pages, session, _) = start()
        let answer = pages.server.answer
        pages.server.answer = { request in
            await MainActor.run { session.refresh() }
            return try await answer(request)
        }
        await visit("/cash", session)
        XCTAssertNil(session.ahead.task)
        XCTAssertEqual(pages.batches.count, 0)
    }

    func testTagsAreSentAndUnchangedPagesAreOnlyReDated() async throws {
        let (pages, session, saved) = start()
        await visit("/cash", session)
        let old = Date(timeIntervalSinceNow: -86400), holdings = file(saved, "_holdings.json")
        for name in ["_holdings.json", "_cash.json"] { try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: file(saved, name)) }
        let was = try number(holdings)
        pages.texts["/checkin"] = figure(2)
        session.refresh()
        let shown = await visit("/cash", session)
        // The screen's own request said what it had, got a 304, and showed that.
        XCTAssertEqual(pages.server.requests.suffix(2).first?.value(forHTTPHeaderField: "If-None-Match"), "\"\(Pages.tag(figure(1)))\"")
        XCTAssertEqual(shown.status, .fine)
        XCTAssertNotNil(shown.value)
        XCTAssertGreaterThan(try XCTUnwrap(saved.read("/cash")?.at), old.addingTimeInterval(3600))
        XCTAssertTrue(pages.batches.last!.allSatisfy { $0.tag == Pages.tag(pages.texts[$0.path] == figure(2) ? figure(1) : pages.texts[$0.path]!) })
        XCTAssertEqual(try number(holdings), was)
        XCTAssertGreaterThan(try XCTUnwrap(saved.read("/holdings")?.at), old.addingTimeInterval(3600))
        XCTAssertEqual(saved.read("/checkin")?.data, Data(figure(2).utf8))
        XCTAssertEqual(saved.read("/checkin")?.tag, Pages.tag(figure(2)))
    }

    func testRefreshCancelsTheOneRunningAndIgnoresItsAnswer() async {
        let (pages, session, saved) = start()
        pages.during = { await MainActor.run { session.refresh() } }
        await visit("/cash", session, wait: false)
        let running = session.ahead.task
        await running?.value
        XCTAssertNil(session.ahead.task)
        XCTAssertEqual(pages.batches.count, 1)
        XCTAssertNil(saved.read("/holdings"))
    }

    func testSignOutWhileLoadingAheadLeavesNothing() async {
        let (pages, session, saved) = start()
        pages.during = { await session.signOut() }
        await visit("/cash", session, wait: false)
        let running = session.ahead.task
        await running?.value
        XCTAssertEqual(pages.batches.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.folder.path))
    }

    /// The answer to a screen's own request arrives after signing out, with figures or saying nothing changed.
    func testSignOutWhileAScreenLoadsLeavesNothing() async {
        for hasCopy in [false, true] {
            let (pages, session, saved) = start()
            if hasCopy { saved.write("/cash", Data(figure(1).utf8), tag: Pages.tag(figure(1))) }
            let answer = pages.server.answer
            pages.server.answer = { request in
                if request.url!.path == "/api/cash" { await session.signOut() }
                return try await answer(request)
            }
            await visit("/cash", session)
            XCTAssertFalse(FileManager.default.fileExists(atPath: saved.folder.path))
            XCTAssertEqual(pages.batches.count, 0)
        }
    }

    /// Signed in again while the old request was out: its answer isn't kept for the new sign-in.
    func testAnOldAnswerIsNotKeptForANewSignIn() async {
        let pages = Pages(), answer = pages.server.answer
        let p = phone(pages.server)
        pages.server.answer = { request in
            if ["/api/session", "/api/login"].contains(request.url!.path) { return signInAnswer(request) }
            try await p.session.signIn(address: "nas", password: "right")
            return try await answer(request)
        }
        await visit("/cash", p.session)
        XCTAssertNil(p.saved.read("/cash"))
        XCTAssertEqual(pages.batches.count, 0)
    }

    func testANewerCopyIsNotOverwritten() async {
        let (pages, session, saved) = start()
        saved.write("/checkin", Data(figure(0).utf8), tag: "before")
        pages.status["/changes?by=year"] = 404
        pages.during = {
            // Screens load these while the batch is out.
            for path in ["/holdings", "/checkin", "/changes?by=year"] { saved.write(path, Data(figure(5).utf8), tag: "newer") }
        }
        await visit("/cash", session)
        for path in ["/holdings", "/checkin", "/changes?by=year"] {
            XCTAssertEqual(saved.read(path)?.data, Data(figure(5).utf8), path)
            XCTAssertEqual(saved.read(path)?.tag, "newer", path)
        }
    }

    func testAnOlderServer() async {
        let (pages, session, saved) = start()
        pages.isOld = true
        await visit("/cash", session)
        XCTAssertEqual(saved.read("/cash")?.data, Data(figure(1).utf8))
        XCTAssertNil(saved.read("/cash")?.tag)
        // Not tried again, whatever loads, until there's a new reason to load.
        await visit("/cash", session)
        await visit("/accounts/1", session)
        XCTAssertEqual(pages.batches.count, 1)
        XCTAssertNil(pages.server.requests.last?.value(forHTTPHeaderField: "If-None-Match"))
        session.refresh()
        await visit("/cash", session)
        XCTAssertEqual(pages.batches.count, 2)
    }

    /// An overview can arrive while an older server is saying no. Its accounts aren't asked for.
    func testAnOlderServerIsNotAskedAgainForNewAccounts() async {
        let (pages, session, saved) = start()
        pages.isOld = true
        let overview = Data(pages.texts["/overview?range=1y"]!.utf8)
        pages.during = { saved.write("/overview?range=1y", overview) }
        await visit("/cash", session)
        XCTAssertEqual(pages.batches.count, 1)
    }

    func testAFailedBatchIsDueAfterTheNextScreen() async {
        let (pages, session, saved) = start()
        let answer = pages.server.answer
        pages.server.answer = { request in
            if request.url!.path == "/api/pages" { throw URLError(.timedOut) }
            return try await answer(request)
        }
        await visit("/accounts/1", session)
        XCTAssertNil(saved.read("/holdings"))
        XCTAssertNil(session.ahead.task)
        pages.server.answer = answer
        // A different screen, and what failed for the account comes too.
        await visit("/cash", session)
        XCTAssertNotNil(saved.read("/holdings"))
        XCTAssertNotNil(saved.read("/accounts/1?range=5y"))
        XCTAssertEqual(pages.asked.last, ranges(1))
    }

    func testFailedAndMissingPages() async {
        let (pages, session, saved) = start()
        saved.write("/accounts/2", Data(figure(1).utf8), tag: "t")
        pages.status = ["/holdings": 500, "/accounts/2": 404]
        pages.texts["/checkin"] = "<html>"
        await visit("/cash", session)
        XCTAssertNil(saved.read("/accounts/2"))
        XCTAssertNil(saved.read("/holdings"))
        XCTAssertNil(saved.read("/checkin"))
        XCTAssertNotNil(saved.read("/retirement"))
        pages.status = [:]
        pages.texts["/checkin"] = figure(1)
        await visit("/cash", session)
        XCTAssertNotNil(saved.read("/holdings"))
        XCTAssertNotNil(saved.read("/checkin"))
    }

    /// The second request, for accounts that came to light, can fail on its own.
    func testAFailureInTheSecondRequest() async {
        let (pages, session, saved) = start()
        pages.status = ["/accounts/2": 500]
        await visit("/cash", session)
        XCTAssertNil(saved.read("/accounts/2"))
        pages.status = [:]
        await visit("/cash", session)
        XCTAssertNotNil(saved.read("/accounts/2"))
    }

    func testARefusalEndsTheSession() async {
        let (pages, session, saved) = start()
        let answer = pages.server.answer
        pages.server.answer = { request in
            if request.url!.path == "/api/pages" { return reply(401, ["error": "Please sign in."]) }
            return try await answer(request)
        }
        await visit("/cash", session, wait: false)
        let running = session.ahead.task
        await running?.value
        XCTAssertEqual(session.notice, "Your sign-in has ended. Please sign in again.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.folder.path))
    }

    /// An account opened while everything is loading waits its turn.
    func testOneAtATime() async {
        let (pages, session, _) = start()
        pages.during = {
            guard pages.batches.count == 1 else { return }
            await Loader<Done>().load("/accounts/1", session)
            XCTAssertEqual(pages.batches.count, 1)
        }
        await visit("/cash", session)
        XCTAssertEqual(pages.batches.count, 3)
        XCTAssertEqual(pages.asked.last, ranges(1))
    }

    func testMoreThanTheServerTakesAtOnce() async {
        let (pages, session, saved) = start(Pages(accounts: Array(1...120)))
        saved.write("/overview?range=1y", Data(pages.texts["/overview?range=1y"]!.utf8))
        await visit("/cash", session)
        XCTAssertEqual(pages.batches.map(\.count), [100, 31])
    }

    func testUnreadableSavedCopyThatIsUnchanged() async {
        for bad in ["nonsense", "{}"] {
            let (pages, session, saved) = start()
            pages.texts["/a"] = figure(3)
            saved.write("/a", Data(bad.utf8), tag: Pages.tag(figure(3)))
            let loader = Loader<Figure>()
            await loader.load("/a", session)
            XCTAssertEqual(loader.value, Figure(n: 3))
            XCTAssertEqual(pages.server.requests.prefix(2).map { $0.value(forHTTPHeaderField: "If-None-Match") }, ["\"\(Pages.tag(figure(3)))\"", nil])
            XCTAssertEqual(saved.read("/a")?.data, Data(figure(3).utf8))
        }
    }

    /// The copy is gone by the time the server says it still stands.
    func testUnchangedButRemoved() async {
        let (pages, session, saved) = start()
        saved.write("/cash", Data(figure(1).utf8), tag: Pages.tag(figure(1)))
        let answer = pages.server.answer
        pages.server.answer = { request in
            if request.value(forHTTPHeaderField: "If-None-Match") != nil { saved.remove("/cash") }
            return try await answer(request)
        }
        let shown = await visit("/cash", session)
        XCTAssertEqual(shown.status, .fine)
        XCTAssertEqual(saved.read("/cash")?.tag, Pages.tag(figure(1)))
    }

    func testTagsFromTheServer() async throws {
        let server = FakeServer()
        server.headers = { _ in ["ETag": "W/\"abc\""] }
        var answer = try await Client(server: URL(string: "http://nas")!, transport: server.transport).page("/cash", tag: nil)
        XCTAssertEqual(answer, .changed(Data("{}".utf8), tag: "abc"))
        // Without having sent a tag, a 304 makes no sense.
        server.answer = { _ in (304, Data()) }
        do { _ = try await Client(server: URL(string: "http://nas")!, transport: server.transport).page("/cash", tag: nil); XCTFail("answered") } catch let p as Problem { XCTAssertTrue(p.message.hasPrefix("That address sends you")) }
        answer = try await Client(server: URL(string: "http://nas")!, transport: server.transport).page("/cash", tag: "abc")
        XCTAssertEqual(answer, .unchanged)
        server.answer = { _ in reply(500, ["error": "Broken."]) }
        do { _ = try await Client(server: URL(string: "http://nas")!, transport: server.transport).pages([]); XCTFail("answered") } catch let p as Problem { XCTAssertEqual(p.message, "Broken.") }
    }

    func testSavedTags() throws {
        let saved = freshSaved()
        saved.write("/a", Data("1".utf8), tag: "one")
        XCTAssertEqual(saved.read("/a")?.tag, "one")
        saved.write("/a", Data("2".utf8))
        XCTAssertNil(saved.read("/a")?.tag)
        saved.remove("/a")
        XCTAssertNil(saved.read("/a"))
        // A write that fails must not leave a tag behind for whatever is there.
        saved.write("/b", Data("1".utf8), tag: "one")
        let f = saved.folder.appendingPathComponent("_b.json")
        try FileManager.default.removeItem(at: f)
        try FileManager.default.createDirectory(at: f.appendingPathComponent("in the way"), withIntermediateDirectories: true)
        saved.write("/b", Data("2".utf8), tag: "two")
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.folder.appendingPathComponent("_b.tag").path))
        // Confirming what isn't there makes nothing.
        let empty = freshSaved()
        empty.confirm("/a"); empty.remove("/a")
        XCTAssertFalse(FileManager.default.fileExists(atPath: empty.folder.path))
    }

    func testWhatIsAPage() {
        XCTAssertEqual(Ahead.everything(accounts: [3]), overviews + tabs + ["/accounts/3"])
        XCTAssertEqual(Ahead.ranges(of: 3), ranges(3))
        XCTAssertEqual(Ahead.account(in: "/accounts/12"), 12)
        XCTAssertEqual(Ahead.account(in: "/accounts/12?range=1y"), 12)
        XCTAssertNil(Ahead.account(in: "/cash"))
    }

    /// Going back after a pick that couldn't be shown, for each of the screens that has one.
    func testGoingBackOffline() async {
        let (pages, session, _) = start()
        pages.isOld = true
        var paging = ChangesPaging()
        paging.earlier(than: try! decode(["periods": [period()], "earlier": true]))
        let picks: [(shown: String, picked: String)] = [("/overview?range=1y", "/overview?range=5y"), ("/accounts/1", "/accounts/1?range=5y"), (ChangesPaging().path, paging.path)]
        let answer = pages.server.answer
        for pick in picks {
            pages.server.answer = answer
            pages.texts[pick.shown] = figure(1)
            let loader = Loader<Figure>()
            var shown = pick.shown, choice = pick.shown, told: [Bool] = []
            let settle: (Bool) -> Void = { ok in
                told.append(ok)
                if ok { shown = choice } else { choice = shown }
            }
            await loader.load(choice, session, settled: settle)
            await session.ahead.task?.value
            session.ahead.reset()
            pages.server.answer = { _ in throw URLError(.notConnectedToInternet) }
            choice = pick.picked
            await loader.load(choice, session, settled: settle)
            XCTAssertEqual(choice, pick.shown)
            told = []
            await loader.load(choice, session, settled: settle)
            XCTAssertEqual(told, [true])
            XCTAssertEqual(loader.missedNote, "What you picked isn’t saved on this \(Platform.current.name) yet.")
        }
    }
}
