import XCTest
@testable import FinanceCore

final class EditingTests: XCTestCase {
    override func setUp() { Privacy.shared.isHidden = false }

    private func message(_ work: () throws -> Any) -> String? { do { _ = try work(); return nil } catch { return error.localizedDescription } }
    private func full(_ account: JSON, _ more: JSON) throws -> AccountDetail {
        try decode(account.merging(["balances": [JSON](), "transactions": [JSON](), "transactionCount": 0]) { $1 }.merging(more) { $1 })
    }

    func testJSONKeepsNullsAndUnknownFigures() throws {
        let value: JSONValue = ["a": nil, "b": true, "c": 1, "d": 1.5, "e": "x", "f": [1, nil]]
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value)), value)
        XCTAssertEqual(String(decoding: try JSONEncoder().encode(["loan": nil] as JSONValue), as: UTF8.self), #"{"loan":null}"#)
    }

    @MainActor func testSavingLoadsThePagesAgain() async throws {
        let server = FakeServer(), session = phone(server).session, before = session.version
        try await session.save(Change(method: "PUT", path: "/accounts/1/loan", body: ["loan": nil]))
        XCTAssertEqual(server.log, ["PUT /api/accounts/1/loan"])
        XCTAssertEqual(sent(server.requests[0]), ["loan": NSNull()])
        XCTAssertEqual(session.version, before + 1)
        server.answer = { _ in reply(400, ["error": "No."]) }
        do { try await session.save(Change(method: "DELETE", path: "/accounts/1")); XCTFail("saved") } catch { XCTAssertEqual(error.localizedDescription, "No.") }
        XCTAssertEqual(session.version, before + 1)
    }

    func testNumbers() {
        XCTAssertEqual(Money.number("1,234.5"), 1234.5)
        XCTAssertEqual(Money.number("5.25 %"), 5.25)
        XCTAssertEqual(Money.number("−3"), -3)
        for bad in ["", "abc", "1.2.3", "-", "1e3"] { XCTAssertNil(Money.number(bad), bad) }
        XCTAssertEqual(Money.plain(0.1 + 0.2), "0.3")
        XCTAssertEqual(Money.plain(120), "120")
        XCTAssertEqual(Money.plain(-0.000000001), "0")
    }

    func testANewAccount() throws {
        var f = AccountForm(now: day("2030-03-15"))
        XCTAssertFalse(f.canSave)
        f.name = "  Card "
        XCTAssertTrue(f.canSave)
        XCTAssertEqual(f.balanceLabel, "Value")
        XCTAssertEqual(try f.request(), Change(method: "POST", path: "/accounts", body: ["name": "Card", "kind": "checking"]))
        f.kind = "credit_card"; f.balance = "$1,200"
        XCTAssertEqual(f.balanceLabel, "Amount you owe")
        XCTAssertNil(f.kindNote)
        XCTAssertEqual(try f.request(), Change(method: "POST", path: "/accounts", body: ["name": "Card", "kind": "credit_card", "cents": -120_000, "date": "2030-03-15"]))
        f.balance = "lots"
        XCTAssertEqual(message { try f.request() }, "Enter the balance as a number.")
        f.name = String(repeating: "x", count: 101)
        XCTAssertEqual(message { try f.request() }, "Use a name of 100 characters or fewer.")
    }

    func testEveryTypeCanBeChosen() {
        XCTAssertEqual(Set(Account.kindGroups.flatMap(\.kinds)), Set(Account.kinds.keys))
    }

    func testChangingAnAccount() throws {
        var f = AccountForm(old: try detail(account(id: 4, kind: "checking"), balances: [balance()]))
        f.closed = true
        XCTAssertNil(f.kindNote)
        f.kind = "loan"
        XCTAssertEqual(f.kindNote, "Its balances will count as money you owe.")
        XCTAssertEqual(try f.request(), Change(method: "PATCH", path: "/accounts/4", body: ["name": "Bank", "kind": "loan", "closed": true]))
        f = AccountForm(old: try detail(account(kind: "loan", group: "debt"), balances: [balance()]))
        f.kind = "savings"
        XCTAssertEqual(f.kindNote, "Its balances will count as money you have.")
        f = AccountForm(old: try detail(account(kind: "loan", group: "debt")))
        f.kind = "savings"
        XCTAssertNil(f.kindNote)
    }

    func testStoppingClosingAndDeleting() throws {
        let a = try detail(account(id: 4)).account
        XCTAssertEqual(a.stop("loan"), Change(method: "PUT", path: "/accounts/4/loan", body: ["loan": nil]))
        XCTAssertEqual(a.stop("area"), Change(method: "PUT", path: "/accounts/4/area", body: ["area": nil]))
        XCTAssertEqual(a.close, Change(method: "PATCH", path: "/accounts/4", body: ["closed": true]))
        XCTAssertEqual(a.delete, Change(method: "DELETE", path: "/accounts/4"))
    }

    func testWhatANewBalanceDoes() throws {
        XCTAssertTrue(try detail(account()).newBalanceNote.hasPrefix("Add older balances too"))
        XCTAssertTrue(try detail(account(), positions: [position()]).newBalanceNote.hasPrefix("This account is valued from its holdings."))
        let home = try full(account(kind: "property", group: "property"), ["follows": ["code": "1", "name": "Springfield", "through": "Q3 2029"]])
        XCTAssertTrue(home.newBalanceNote.contains("the index moves it from there"))
        XCTAssertEqual(home.enteredTitle, "Values you entered")
    }

    func testALoanThatPaysItselfDown() throws {
        let terms: JSON = ["rate": 0.05125, "payment": 190_000, "day": 3]
        let d = try full(account(id: 2, kind: "mortgage", group: "debt", cents: -100), ["loan": terms, "balances": [balance(date: "2030-01-31", cents: -50_000)], "outlook": ["next": ["date": "2030-02-03", "interest": 2, "principal": -1]]])
        XCTAssertEqual(d.paymentsNote, "This balance goes down by itself on day 3 of each month, from a $1,900.00 payment at 5.125% interest. It starts from the $500.00 you entered for Jan 31, 2030.")
        XCTAssertTrue(d.neverPaysOff)
        XCTAssertTrue(d.showsPayments)
        XCTAssertEqual(d.enteredTitle, "Balances you entered")
        var f = LoanForm(d)
        XCTAssertEqual([f.rate, f.payment], ["5.125", "1900"])
        XCTAssertTrue(f.note.hasPrefix("If your terms just changed"))
        f.rate = "5.25%"; f.payment = "2,000.50"; f.day = 31
        XCTAssertEqual(try f.request(), Change(method: "PUT", path: "/accounts/2/loan", body: ["loan": ["rate": 0.0525, "payment": 200_050, "day": 31]]))
        f.rate = "101"
        XCTAssertEqual(message { try f.request() }, "Enter the rate as a percentage, such as 5.25.")
        f.rate = "0"; f.payment = "0"
        XCTAssertEqual(message { try f.request() }, "Enter the payment as a number.")
        let paid = try full(account(kind: "loan", group: "debt", cents: 0, paidOff: true), ["loan": terms])
        XCTAssertTrue(paid.paymentsNote!.hasPrefix("By this estimate, the loan is paid off."))
        XCTAssertTrue(paid.showsPayments)
        XCTAssertFalse(try detail(account(kind: "loan", group: "debt", cents: 0, paidOff: true)).showsPayments)
        XCTAssertFalse(try detail(account(kind: "credit_card", group: "debt")).showsPayments)
        XCTAssertFalse(try detail(account(kind: "loan", group: "debt", closed: true)).showsPayments)
        XCTAssertTrue(LoanForm(try detail(account(kind: "loan", group: "debt"))).isNew)
    }

    func testHousePrices() throws {
        let d = try full(account(id: 3, kind: "property", group: "property"), ["follows": ["code": "1", "name": "Springfield", "through": "Q3 2029", "error": "no answer"], "balances": [balance(date: "2030-01-31", cents: 50_000_00)]])
        XCTAssertEqual(d.followsNote, "This value moves with house prices in Springfield. The index is known through Q3 2029. It starts from the $50,000 you entered for Jan 31, 2030.")
        XCTAssertEqual(d.followsProblem, "The last look for new figures didn’t work: no answer. The server keeps trying.")
        XCTAssertTrue(d.showsHousePrices)
        XCTAssertNil(try detail(account()).followsNote)
        let areas: HouseAreas = try decode(["areas": [["code": "1", "name": "Springfield-Shelbyville, IL"], ["code": "2", "name": "Ogden, UT"]]])
        XCTAssertEqual(areas.matching("").count, 2)
        XCTAssertEqual(areas.matching("il spring").map(\.code), ["1"])
        XCTAssertEqual(HouseAreas.follow("2", d.account), Change(method: "PUT", path: "/accounts/3/area", body: ["area": "2"]))
    }

    func testEditingHoldings() throws {
        let d = try detail(account(id: 5, kind: "brokerage", group: "investments"), positions: [position(quantity: 10.5, current: 20.12346)])
        var f = HoldingsForm(d)
        XCTAssertNil(f.note)
        XCTAssertEqual(f.rows.map(\.symbol), ["AAA", ""])
        XCTAssertEqual(f.rows[0].priceHint, "20.1235")
        Privacy.shared.isHidden = true
        XCTAssertEqual(f.rows[0].priceHint, "")
        Privacy.shared.isHidden = false
        let last = f.rows[1].id
        f.set(\.name, "Cash", of: last)
        XCTAssertEqual(f.rows.count, 3)
        XCTAssertEqual(message { try f.request() }, "Enter a quantity for Cash.")
        f.set(\.quantity, "1,000", of: last)
        XCTAssertEqual(f.rows.count, 3)
        f.set(\.price, "x", of: f.rows[0].id)
        XCTAssertEqual(message { try f.request() }, "Enter the price of AAA as a number.")
        f.set(\.price, "21", of: f.rows[0].id)
        XCTAssertEqual(try f.request(), Change(method: "PUT", path: "/accounts/5/positions", body: ["positions": [
            ["symbol": "AAA", "name": "A fund", "quantity": 10.5, "price": 21.0], ["symbol": "", "name": "Cash", "quantity": 1000.0, "price": nil]]]))
        f.remove(f.rows[0].id)
        XCTAssertEqual(f.rows.map(\.name), ["Cash", ""])
        f.remove(f.rows[1].id)
        XCTAssertEqual(f.rows.count, 2)
        f.set(\.quantity, "3", of: f.rows[1].id)
        // The server asks for its name.
        XCTAssertNil(message { try f.request() })
    }

    func testARowWithOnlyAPriceAsksForTheRest() throws {
        var f = HoldingsForm(try detail(account(id: 5, kind: "brokerage", group: "investments"), positions: []))
        f.set(\.price, "5", of: f.rows[0].id)
        XCTAssertEqual(message { try f.request() }, "Enter a quantity for every row.")
    }

    @MainActor func testDeletingAnAccountRemovesItsSavedPages() async throws {
        let (session, _, _, saved) = phone(FakeServer())
        for path in ["/accounts/1", "/accounts/1?range=5y", "/accounts/12"] { saved.write(path, Data("{}".utf8), tag: "t") }
        try await session.save(Change(method: "DELETE", path: "/accounts/1/area"))
        XCTAssertNotNil(saved.read("/accounts/1"))
        try await session.save(Change(method: "DELETE", path: "/accounts/1"))
        XCTAssertNil(saved.read("/accounts/1"))
        XCTAssertNil(saved.read("/accounts/1?range=5y"))
        XCTAssertNotNil(saved.read("/accounts/12"))
    }

    func testAnOverviewRemovesPagesOfAccountsItDoesNotList() throws {
        let saved = freshSaved()
        for path in ["/accounts/1", "/accounts/2?range=5y", "/cash"] { saved.write(path, Data("{}".utf8), tag: "t") }
        saved.write("/overview?range=1m", Data("not an overview".utf8))
        XCTAssertNotNil(saved.read("/accounts/2?range=5y"))
        // A closed account that had nothing in this time is still listed.
        let list = json(["net": 0, "assets": 0, "debts": 0, "byGroup": [:], "accounts": [account(id: 1, closed: true, inRange: false)], "series": [], "goals": []])
        saved.write("/overview?range=1m", try JSONSerialization.data(withJSONObject: list))
        XCTAssertNotNil(saved.read("/accounts/1"))
        XCTAssertNil(saved.read("/accounts/2?range=5y"))
        XCTAssertNotNil(saved.read("/cash"))
    }

    func testTheListANewerBalanceReplaced() throws {
        let d = try full(account(kind: "brokerage", group: "investments"), ["lastPositions": ["date": "2029-12-31", "rows": [position()]]])
        let f = HoldingsForm(d)
        XCTAssertEqual(f.rows.count, 2)
        XCTAssertEqual(f.note, "These are your holdings from Dec 31, 2029. A newer balance replaced their value; saving this list values the account from its holdings again.")
    }

    func testTheRunningTotal() throws {
        let c = try checkin([checkinItem(account(id: 1, cents: 100_00)), checkinItem(account(id: 2, kind: "loan", group: "debt", cents: -500_00)), checkinItem(account(id: 3, cents: nil)), checkinItem(account(id: 4, cents: 5), hasPositions: true)])
        var draft = CheckinDraft()
        XCTAssertEqual(draft.totalNote(c.accounts), "Leave out any you don’t have yet.")
        draft.typed = [1: "150", 2: "400", 3: "nonsense"]
        draft.same = [4]
        XCTAssertEqual(draft.netChange(c.accounts), 150_00)
        XCTAssertEqual(draft.totalNote(c.accounts), "Changes your net worth by +$150")
    }
}
