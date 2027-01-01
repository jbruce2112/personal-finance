import XCTest
@testable import FinanceCore

final class AccountTests: XCTestCase {
    func testAccountHistory() throws {
        func detail(_ extra: String) throws -> AccountDetail {
            try Client.decode(Data(#"{"id":1,"name":"Car","kind":"loan","closed":false,"group":"debt","cents":-300,"asOf":"2030-02-01","balances":[],"transactions":[],"transactionCount":0\#(extra)}"#.utf8))
        }
        let d = try detail(#","chart":{"range":"all","points":[{"date":"2030-01-01","cents":-90000},{"date":"2030-02-01","cents":-60000}],"change":{"period":null,"since":"2030-01-01","cents":-30000,"pct":-0.3333,"added":[]}}"#)
        XCTAssertEqual(d.history.map(\.cents), [90000, 60000])
        XCTAssertEqual(d.history.map { Day.iso($0.date) }, ["2030-01-01", "2030-02-01"])
        XCTAssertEqual(d.chart?.change.amount, "▼ $300 (33.3%)")
        XCTAssertEqual(d.history.nearest(Day.date("2030-01-20")!)?.cents, 60000)
        // One balance, and an older server.
        XCTAssertNil(try detail(#","chart":null"#).chart)
        XCTAssertEqual(try detail("").history.count, 0)
    }

    func testPaths() throws {
        XCTAssertEqual(AccountDetail.path(7, range: nil), "/accounts/7")
        XCTAssertEqual(AccountDetail.path(7, range: "5y"), "/accounts/7?range=5y")
        XCTAssertEqual((try decode(account(id: 7)) as Account).path, "/accounts/7")
        XCTAssertEqual((try decode(balance(id: 9)) as AccountDetail.Balance).path, "/balances/9")
    }

    func testCardWords() throws {
        let bank: Account = try decode(account(kind: "savings", asOf: "2030-02-01"))
        let loan: Account = try decode(account(kind: "loan", group: "debt", cents: -100, closed: true))
        let at = DayAmount(date: day("2030-03-05"), cents: 1)
        XCTAssertEqual([bank.heading(at: nil), bank.heading(at: at)], ["Savings", "Balance on Mar 5, 2030"])
        XCTAssertEqual([loan.heading(at: nil), loan.heading(at: at)], ["Amount you owe · closed", "Owed on Mar 5, 2030"])
        XCTAssertEqual([bank.asOfNote, loan.asOfNote], ["As of Feb 1, 2030", "No balance yet"])
        XCTAssertEqual([bank.balanceLabel, loan.balanceLabel], ["Balance", "Owed"])
        XCTAssertEqual([bank.shown, loan.shown], [0, 100])
    }

    func testWhenThereIsAChart() {
        let one = DayAmount(date: day("2030-01-01"), cents: 1)
        XCTAssertFalse([DayAmount]().makesChart)
        XCTAssertFalse([one].makesChart)
        XCTAssertTrue([one, one].makesChart)
    }

    func testMarkAsClosed() throws {
        func offers(_ paidOff: Bool?, closed: Bool = false) throws -> Bool { (try decode(account(closed: closed, paidOff: paidOff)) as Account).canMarkClosed }
        XCTAssertTrue(try offers(true))
        XCTAssertFalse(try offers(true, closed: true))
        XCTAssertFalse(try offers(false))
        XCTAssertFalse(try offers(nil))
    }

    func testOutlook() throws {
        let next: JSON = ["date": "2030-04-01", "interest": 500, "principal": 900]
        let d = try detail(account(), outlook: ["next": next, "payoff": "2041-06-01"])
        XCTAssertEqual(d.outlook?.next?.principalTitle, "Off the loan on Apr 1, 2030")
        XCTAssertEqual(d.outlook?.payoff, "2041-06-01")
        XCTAssertNil(try detail(account(), outlook: ["next": next]).outlook?.payoff)
        XCTAssertNil(try detail(account(), outlook: [:]).outlook?.next)
        XCTAssertNil(try detail(account()).outlook)
    }

    func testPositions() throws {
        let ps = try XCTUnwrap(try detail(account(), positions: [position(quantity: 1234.5, current: 2.5), position(key: "CASH", symbol: "", name: "Cash"), position(symbol: "", name: "Trust")]).positions)
        XCTAssertEqual(ps.map(\.title), ["AAA", "Cash", "Trust"])
        XCTAssertEqual(ps.map(\.note), ["1,234.5 × $2.50", nil, "1 × –"])
    }

    func testBalanceList() throws {
        func d(_ n: Int) throws -> AccountDetail { try detail(account(), balances: (1...n).map { balance(id: $0) }) }
        XCTAssertEqual(try d(12).balancesFooter, "Tap a balance to edit or delete it.")
        XCTAssertEqual(try d(12).recentBalances.count, 12)
        XCTAssertEqual(try d(13).balancesFooter, "Tap a balance to edit or delete it. These are the latest 12. The web app has the rest.")
        XCTAssertEqual(try d(13).recentBalances.map(\.id), Array(1...12))
        XCTAssertEqual(try d(1).recentBalances[0].deleteTitle, "Delete the balance from Jan 31, 2030")
        // What's owed on a debt shows as a plain number, and what a card owes you as a negative one.
        let debt: Account = try decode(account(group: "debt"))
        XCTAssertEqual([debt.asShown(-500), debt.asShown(200)], [500, -200])
    }

    func testTransactions() throws {
        let t = try detail(account(), transactions: [transaction(payee: "", category: ""), transaction(id: 2, category: "Food")], count: 1234)
        XCTAssertEqual(t.transactions.map(\.title), ["No description", "Shop"])
        XCTAssertEqual(t.transactions.map(\.note), ["Jan 31, 2030", "Jan 31, 2030 · Food"])
        XCTAssertEqual(t.transactionsFooter, "The latest 2 of \(1234.formatted()). The web app has the rest.")
        XCTAssertNil(try detail(account(), transactions: [transaction()]).transactionsFooter)
    }

    private func form(_ a: JSON, old: JSON? = nil) throws -> BalanceForm {
        BalanceForm(account: try decode(a), old: try old.map { try decode($0) }, now: day("2030-05-05"))
    }

    func testNewBalanceForm() throws {
        var bank = try form(account(id: 3))
        XCTAssertEqual(bank.text, "")
        XCTAssertEqual(Day.iso(bank.date), "2030-05-05")
        XCTAssertFalse(bank.canSave)
        XCTAssertFalse(bank.isSame)
        XCTAssertEqual(bank.fieldLabel, "Balance")
        XCTAssertEqual(bank.account.signLabel, "Overdrawn")
        XCTAssertNil(bank.footer)
        bank.text = "50"
        XCTAssertTrue(bank.canSave)
        XCTAssertEqual(try bank.request(), .init(method: "POST", path: "/accounts/3/balances", body: NewBalance(cents: 5000, date: "2030-05-05")))
        bank.flip()
        XCTAssertEqual(bank.text, "-50")
        XCTAssertEqual(bank.cents, -5000)
    }

    func testDebtAndInvestmentForms() throws {
        var card = try form(account(id: 4, kind: "credit_card", group: "debt"))
        XCTAssertEqual(card.fieldLabel, "Amount you owe")
        XCTAssertEqual(card.account.signLabel, "In credit")
        card.text = "50"
        XCTAssertEqual(try card.request().body, NewBalance(cents: -5000, date: "2030-05-05"))
        card.flip()
        XCTAssertEqual(try card.request().body.cents, 5000)
        let loan = try form(account(kind: "loan", group: "debt"))
        XCTAssertEqual(loan.fieldLabel, "Amount you owe")
        XCTAssertNil(loan.account.signLabel)
        XCTAssertNil(loan.footer)
        let broker = try form(account(kind: "brokerage", group: "investments"))
        XCTAssertNil(broker.account.signLabel)
        XCTAssertEqual(broker.footer, "If this account lists its holdings, a newer balance replaces their value until you update the holdings.")
    }

    func testEditingABalance() throws {
        var f = try form(account(kind: "loan", group: "debt"), old: balance(id: 8, date: "2030-01-31", cents: -123_405))
        XCTAssertEqual(f.text, "1234.05")
        XCTAssertEqual(Day.iso(f.date), "2030-01-31")
        XCTAssertEqual(f.footer, "Your net worth from that day on is worked out again.")
        XCTAssertTrue(f.isSame)
        XCTAssertFalse(f.canSave)
        // The same amount written another way changes nothing.
        f.text = "$1,234.05"
        XCTAssertFalse(f.canSave)
        f.date = day("2030-02-01")
        XCTAssertTrue(f.canSave)
        XCTAssertEqual(try f.request(), .init(method: "PUT", path: "/balances/8", body: NewBalance(cents: -123_405, date: "2030-02-01")))
        f.date = day("2030-01-31")
        f.text = "12x"
        XCTAssertFalse(f.isSame)
        XCTAssertTrue(f.canSave)
        XCTAssertThrowsError(try f.request()) { XCTAssertEqual($0 as? Problem, Problem(message: "Enter the balance as a number.")) }
    }
}
