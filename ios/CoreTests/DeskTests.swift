import XCTest
@testable import FinanceCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class DeskTests: XCTestCase {
    override func setUp() { Privacy.shared.isHidden = false }

    private func detail(cents: Int = 1_000_00, positions: [JSON]? = nil, balances: Int = 0, transactions: Int = 0) throws -> AccountDetail {
        var json: JSON = ["id": 1, "name": "Brokerage", "kind": "brokerage", "closed": false, "group": "investments", "cents": cents, "asOf": "2030-01-01",
                          "balances": (0..<balances).map { ["id": $0, "date": "2030-01-01", "cents": 100] }, "transactions": [JSON](), "transactionCount": transactions]
        if let positions { json["positions"] = positions }
        return try JSONDecoder().decode(AccountDetail.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func testAccountPathsWithOlderTransactions() {
        XCTAssertEqual(AccountDetail.path(3, range: nil, offset: 0), "/accounts/3")
        XCTAssertEqual(AccountDetail.path(3, range: "1y", offset: 0), "/accounts/3?range=1y")
        XCTAssertEqual(AccountDetail.path(3, range: nil, offset: 100), "/accounts/3?offset=100")
        XCTAssertEqual(AccountDetail.path(3, range: "all", offset: 200), "/accounts/3?offset=200&range=all")
    }

    func testOlderTransactions() throws {
        XCTAssertFalse(try detail(transactions: 100).hasOlder(than: 0))
        XCTAssertTrue(try detail(transactions: 101).hasOlder(than: 0))
        XCTAssertFalse(try detail(transactions: 101).hasOlder(than: 100))
        XCTAssertEqual(try detail(transactions: 2).transactionsTitle, "Transactions (2)")
    }

    func testLotsOfOneHoldingShareASlice() throws {
        let lot = { (id: Int, key: String, symbol: String, cents: Int) -> JSON in ["id": id, "key": key, "symbol": symbol, "name": "Name", "quantity": 1, "cents": cents] }
        let d = try detail(cents: 400, positions: [lot(1, "T:AA", "AA", 100), lot(2, "T:BB", "", 150), lot(3, "T:AA", "AA", 150)])
        XCTAssertEqual(d.ring.slices.map(\.label), ["AA", "Name"])
        XCTAssertEqual(d.ring.slices.map(\.cents), [250, 150])
        XCTAssertTrue(d.ring.isWorthDrawing)
        XCTAssertEqual(d.share(d.positions![0]), "25.0%")
        XCTAssertFalse(try detail().ring.isWorthDrawing)
    }

    func testBalancesShown() throws {
        let d = try detail(balances: 15)
        XCTAssertEqual(d.balances(all: false).count, 12)
        XCTAssertEqual(d.balances(all: true).count, 15)
        XCTAssertTrue(d.hasMoreBalances)
        XCTAssertEqual(d.balancesButton(all: false), "Show all 15")
        XCTAssertEqual(d.balancesButton(all: true), "Show the latest 12")
        XCTAssertFalse(try detail(balances: 12).hasMoreBalances)
    }

    func testWhatYouOwnAndHowFarTheGoalIs() throws {
        let json: JSON = ["net": 0, "assets": 0, "debts": 0, "byGroup": ["investments": 300, "cash": 100, "property": 0, "debt": -50],
                          "accounts": [JSON](), "series": [JSON](), "goals": [["id": 0, "name": "Retirement", "cents": 1000_00, "basis": "investments", "current": 400_00],
                                                                              ["id": 1, "name": "Done", "cents": 100_00, "basis": "net", "current": 100_00]]]
        let o = try JSONDecoder().decode(Overview.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(o.owned, [.init(group: .investments, cents: 300, share: 0.75), .init(group: .cash, cents: 100, share: 0.25)])
        XCTAssertEqual(o.goals[0].fullNote, "$400 of $1,000 in investments. $600 to go.")
        XCTAssertEqual(o.goals[1].fullNote, "$100 of $100 in net worth. You’ve reached it.")
    }

    func testSortingByAColumn() {
        let rows = [("b", 2.0), ("A", 2.0), ("c", 1.0)]
        let keys: [String: ((String, Double)) -> SortKey] = ["name": { .text($0.0) }, "amount": { .number($0.1) }]
        var sort = ColumnSort()
        XCTAssertEqual(sort.sorted(rows, by: keys).map(\.0), ["b", "A", "c"])
        sort.pick("name", startsAscending: true)
        XCTAssertEqual(sort.sorted(rows, by: keys).map(\.0), ["A", "b", "c"])
        sort.pick("name", startsAscending: true)
        XCTAssertEqual(sort.sorted(rows, by: keys).map(\.0), ["c", "b", "A"])
        sort.pick("amount", startsAscending: false)
        XCTAssertEqual(sort.sorted(rows, by: keys).map(\.0), ["b", "A", "c"])
        sort.pick("amount", startsAscending: false)
        XCTAssertEqual(sort.sorted(rows, by: keys).map(\.0), ["c", "b", "A"])
    }

    func testSidebarPagesAreRemembered() {
        for page in DeskPage.main + DeskPage.jobs + [.account(7)] { XCTAssertEqual(DeskPage(id: page.id), page) }
        XCTAssertEqual(DeskPage(id: "nonsense"), .overview)
        XCTAssertEqual(DeskPage(id: "account:x"), .overview)
        XCTAssertEqual(DeskPage.main.map(\.title), ["Overview", "Investments", "Retirement", "Cash plan", "Projects"])
        XCTAssertEqual(DeskPage.importFiles.webPath, "/import")
        XCTAssertEqual(DeskPage.account(7).webPath, "/account/7")
        XCTAssertEqual(DeskPage.overview.webPath, "/")
    }

    func testWordsBesideTheTables() throws {
        XCTAssertEqual(try detail().balancesTitle, "Balance history")
        XCTAssertEqual(try detail().transactionsNote, "For reference. This account’s value comes from its holdings.")
        let t = AccountDetail.Transaction(id: 1, date: "2030-01-01", cents: 1, payee: "Shop", memo: "Gift", category: "Fun")
        XCTAssertEqual(t.details, "Fun · Gift")
    }

    func testTheNudgeToUpdate() throws {
        let overview = { (due: [Bool]) -> Overview in
            let accounts = due.enumerated().map { i, d -> JSON in ["id": i, "name": "A", "kind": "checking", "closed": false, "group": "cash", "due": d] }
            let json: JSON = ["net": 0, "assets": 0, "debts": 0, "byGroup": [String: Int](), "accounts": accounts, "series": [JSON](), "goals": [JSON]()]
            return try JSONDecoder().decode(Overview.self, from: JSONSerialization.data(withJSONObject: json))
        }
        XCTAssertNil(try overview([false]).dueNudge)
        XCTAssertEqual(try overview([true, false]).dueNudge, "1 account needs an update.")
        XCTAssertEqual(try overview([true, true]).dueNudge, "2 accounts need an update.")
    }

    func testMacWording() throws {
        XCTAssertEqual(reachHint(try serverURL("nas"), on: .mac), "Check that your Mac is on your home network and that the server is on.")
        XCTAssertEqual(reachHint(try serverURL("box.tail1234.ts.net"), on: .mac), "Check that Tailscale is connected on this Mac and that the server is on.")
        XCTAssertEqual(Problem(kind: .offline, message: "").signInMessage(on: .mac),
                       "Can’t reach a server at that address. Check that your Mac is on your home network, and that System Settings > Privacy & Security > Local Network allows Finances.")
    }

    @MainActor func testChoosingTheFirstPassword() async throws {
        let server = FakeServer { r in r.url!.path == "/api/setup" ? reply(200, ["token": "first"]) : reply() }
        let tokens = FakeTokens(), defaults = freshDefaults()
        let session = Session(tokens: tokens, defaults: defaults, saved: freshSaved(), transport: server.transport)
        do { try await session.setUp(address: "nas", password: "short"); XCTFail("too short") } catch let p as Problem { XCTAssertEqual(p.message, "Use at least 8 characters.") }
        XCTAssertEqual(server.log, [])
        try await session.setUp(address: "nas", password: "long enough")
        XCTAssertEqual(server.log, ["POST /api/setup"])
        XCTAssertEqual(sent(server.requests[0]), ["password": "long enough"])
        XCTAssertEqual(tokens.token, "first")
        XCTAssertEqual(session.client?.token, "first")
        XCTAssertEqual(defaults.url(forKey: "server")?.absoluteString, "http://nas:8080")
    }
}
