import XCTest
@testable import FinanceCore

final class CoreTests: XCTestCase {
    func testMoney() {
        XCTAssertEqual(Money.whole(123_456_789), "$1,234,568")
        XCTAssertEqual(Money.whole(-50_00), "−$50")
        XCTAssertEqual(Money.whole(-20), "$0")
        XCTAssertEqual(Money.whole(nil), "–")
        XCTAssertEqual(Money.exact(-1_234_05), "−$1,234.05")
        XCTAssertEqual(Money.signed(100_00), "+$100")
        XCTAssertEqual(Money.price(0.000123), "$0.000123")
        XCTAssertEqual(Money.price(251.2), "$251.20")
        XCTAssertEqual([0, 950_00, 1_250_000_00, 2_500_00, 999_960_00, 25_000_000_00, -500_000_00].map { Money.compact($0) }, ["$0", "$950", "$1.25M", "$2.5K", "$1M", "$25M", "−$500K"])
        XCTAssertEqual(percent(-0.1234), "−12.3%")
        XCTAssertEqual(quantity(6120.114), "6,120.114")
    }
    func testTypedAmounts() {
        XCTAssertEqual(Money.cents("$1,234.56"), 123456)
        XCTAssertEqual(Money.cents("-5"), -500)
        XCTAssertEqual(Money.cents("0.29"), 29)
        XCTAssertEqual(Money.cents(".5"), 50)
        XCTAssertEqual(Money.cents("1.005"), 101)
        for bad in ["", "-", "abc", "1.2.3", "12abc", "1e5", "99999999999999999"] { XCTAssertNil(Money.cents(bad), bad) }
    }
    func testDays() {
        XCTAssertEqual(Day.iso(Day.date("2026-03-08")!), "2026-03-08")
        XCTAssertEqual(Day.label("2026-12-30"), "Dec 30, 2026")
        XCTAssertNil(Day.date("nope"))
    }
    func testServerAddress() throws {
        let ok = [
            "192.168.1.20": "http://192.168.1.20:8080", "nas:9000": "http://nas:9000", "http://nas.localdomain:8080/": "http://nas.localdomain:8080",
            "box.tail1234.ts.net": "http://box.tail1234.ts.net:8080", "100.101.2.3:8080": "http://100.101.2.3:8080", "http://10.0.0.2": "http://10.0.0.2",
            "money.example.com": "https://money.example.com", " https://money.example.com/#/plan ": "https://money.example.com", "http://[fd00::1]:8080": "http://[fd00::1]:8080",
        ]
        for (typed, url) in ok { XCTAssertEqual(try serverURL(typed).absoluteString, url, typed) }
        // Nothing public over plain HTTP, however it's written.
        for bad in ["", "http://money.example.com", "http://8.8.8.8", "http://134744072", "http://0x08080808", "http://192.168.1.20.example.com", "http://100.128.0.1", "http://user:pw@nas", "ftp://nas", "http://[2001:db8::1]"] {
            XCTAssertThrowsError(try serverURL(bad), bad)
        }
    }
    func testGoalWords() {
        let g = PlanPage.Goal(id: 1, name: "Retire", cents: 100_000_00, basis: .investments, year: 2040, inflate: 0)
        XCTAssertEqual(GoalStatus(g, .init(id: 1, reached: "2038-12-31", done: false, margin: 500), endYear: 2046).label, "On track")
        let late = GoalStatus(g, .init(id: 1, reached: "2042-12-31", done: false, margin: -5_000_00), endYear: 2046)
        XCTAssertEqual(late.label, "Behind")
        XCTAssertEqual(late.detail, "This plan gets there in 2042. It’s $5,000 short at the end of 2040.")
        XCTAssertEqual(GoalStatus(.init(id: 1, name: "", cents: 1, basis: .net, year: nil, inflate: 0), .init(id: 1, reached: nil, done: false, margin: nil), endYear: 2046).detail, "This plan doesn’t get there by 2046.")
    }
    func testCashPlan() throws {
        func row(_ kind: String, _ date: String, _ balance: Int, _ more: String = "") -> String { #"{"id":null,"kind":"\#(kind)","date":"\#(date)","name":"x","cents":-5,"balance":\#(balance),"saved":0,"loan":null,"side":0\#(more)}"# }
        func year(_ y: Int, _ rows: [String]) -> String { #"{"year":\#(y),"main":"Fund","side":null,"target":null,"start":1,"end":1,"saved":0,"loanStart":null,"loanEnd":null,"sideEnd":0,"low":{"date":"\#(y)-02-01","cents":3,"name":"x"},"ahead":null,"under":null,"rows":[\#(rows.joined(separator: ","))]}"# }
        let years = [year(2030, [row("initial", "2030-01-01", 9), row("scheduled", "2030-02-01", 3, #","interest":500,"paysOff":true"#)]), year(2031, [row("initial", "2031-01-01", 3), row("check", "2031-02-01", 3, #","planned":700"#)])]
        func page(_ today: String) throws -> CashPage { try Client.decode(Data(#"{"today":"\#(today)","settings":{"start":{"date":"2030-01-01","cents":9},"cushion":0,"loan":null,"years":{}},"payoff":null,"years":[\#(years.joined(separator: ","))]}"#.utf8)) }
        XCTAssertEqual(try page("2030-01-15").year(nil)?.year, 2030)
        XCTAssertEqual(CashPage.Under(count: 2, first: "2030-03-01", today: nil).note(cushion: 500_000), "Below your $5,000 cushion after 2 events, first on Mar 1, 2030.")
        XCTAssertEqual(CashPage.Under(count: 1, first: "2030-01-15", today: true).note(cushion: 500_000), "Below your $5,000 cushion today.")
        XCTAssertEqual(CashPage.Under(count: 2, first: "2030-01-15", today: true).note(cushion: 500_000), "Below your $5,000 cushion today, and after 1 event still to come.")
        // Nothing is left in 2030 by then.
        XCTAssertEqual(try page("2030-12-30").year(nil)?.year, 2031)
        XCTAssertEqual(try page("2030-12-30").year(2030)?.year, 2030)
        let y = try page("2030-01-15").years
        XCTAssertEqual(y[0].rows[1].note, "$5 interest, pays off the loan")
        XCTAssertEqual(y[1].rows[1].note, "Plan said $7")
        XCTAssertFalse(y[1].rows[1].isOut)
        XCTAssertEqual(y[0].lowestRow, 1)
        // A real loan balance has its own line, which is never the fund's lowest point.
        let paid: CashPage.Row = try Client.decode(Data(row("loan", "2030-02-01", 3, #","planned":900"#).replacingOccurrences(of: #""loan":null"#, with: #""loan":700"#).utf8))
        XCTAssertEqual(paid.note, "Plan said $9, really $7")
        let withLoan: CashPage.Year = try Client.decode(Data(year(2030, [row("initial", "2030-01-01", 9), row("scheduled", "2030-02-01", 3), row("loan", "2030-02-01", 3, #","planned":900"#)]).utf8))
        XCTAssertEqual(withLoan.lowestRow, 1)
        XCTAssertEqual(y[0].planned(on: "2030-01-20", loan: false), 9)
    }
    func testRetirementWords() throws {
        func page(basicAge: String, fullAge: String, surplusBasic: Int, surplusFull: Int, spend: Int = 100) throws -> RetirementPage {
            try Client.decode(Data(#"{"birthYear":1985,"investments":500000000,"input":{"growth":0.075,"partialAge":50},"result":{"age":40,"target":55,"need":{"annual":\#(spend),"basic":600000000,"full":700000000},"atFull":650000000,"surplusBasic":\#(surplusBasic),"surplusFull":\#(surplusFull),"basicAge":\#(basicAge),"fullAge":\#(fullAge),"progress":0.71,"points":[{"date":"2025-12-31","age":40,"cents":500000000},{"date":"2026-12-31","age":41,"cents":1100000000}],"rates":[],"plan":null}}"#.utf8))
        }
        let short = try page(basicAge: "52", fullAge: "58", surplusBasic: 100_00, surplusFull: -500_000_00), r = try XCTUnwrap(short.result)
        XCTAssertEqual(short.rate, "7.5%")
        XCTAssertEqual(r.headline, "At age 58")
        XCTAssertEqual(r.verdict(partialAge: 50), "At 55 you’d have $6,500,000. That covers the basic goal, but is $500,000 short of the full one.")
        XCTAssertFalse(r.good)
        XCTAssertEqual(r.shown.count, 2)
        XCTAssertEqual(try page(basicAge: "40", fullAge: "null", surplusBasic: 1, surplusFull: 1).result?.headline, "Not by age 100")
        XCTAssertEqual(try page(basicAge: "40", fullAge: "40", surplusBasic: 1, surplusFull: 2_00).result?.verdict(partialAge: 50), "At 55 you’d have $6,500,000. That covers both goals, with $2 to spare.")
        XCTAssertEqual(try page(basicAge: "70", fullAge: "80", surplusBasic: -9_00, surplusFull: -9_00).result?.verdict(partialAge: 50), "At 50, when partial retirement starts, you’d be $9 short of the basic goal.")
        XCTAssertTrue(try page(basicAge: "40", fullAge: "40", surplusBasic: 0, surplusFull: 0, spend: 0).result?.isEmpty == true)
        XCTAssertEqual(when(40, now: 40), "Now")
        XCTAssertEqual(when(nil, now: 40, last: 61), "Not by 61")
    }
    func testSavedCopies() {
        let s = Saved(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        XCTAssertNil(s.read("/plan"))
        s.write("/overview?range=1y", Data("a".utf8)); s.write("/overview?range=5y", Data("b".utf8))
        XCTAssertEqual(s.read("/overview?range=1y")?.data, Data("a".utf8))
        s.clear()
        XCTAssertNil(s.read("/overview?range=5y"))
    }

    /// Runs against a server filled by seed.mjs: FINANCE_SERVER=http://localhost:8080 swift test
    func testRealServer() async throws {
        guard let address = ProcessInfo.processInfo.environment["FINANCE_SERVER"] else { throw XCTSkip("FINANCE_SERVER isn't set") }
        var c = Client(server: try serverURL(address))
        do { _ = try await c.signIn(password: "wrong"); XCTFail("signed in") } catch let p as Problem { XCTAssertEqual(p.message, "That password isn’t right.") }
        do { _ = try await c.data("GET", "/plan"); XCTFail("not signed in") } catch let p as Problem { XCTAssertEqual(p.kind, .signedOut) }
        c.token = try await c.signIn(password: "made-up-password")

        let o: Overview = try await c.send("GET", "/overview?range=all")
        XCTAssertEqual(o.accounts.count, 7)
        XCTAssertEqual(o.backupFailed, false)
        XCTAssertEqual(o.net, o.assets + o.debts)
        XCTAssertGreaterThan(o.series.count, 30)
        XCTAssertEqual(AccountGroup.allCases.map { o.total($0) }.enumerated().reduce(0) { $0 + ($1.offset == 3 ? -$1.element : $1.element) }, o.net)

        let card = try XCTUnwrap(o.accounts.first { $0.name == "Travel card" })
        let _: Done = try await c.send("POST", "/accounts/\(card.id)/balances", body: NewBalance(cents: -50_000, date: Day.iso(.now)))
        var d: AccountDetail = try await c.send("GET", "/accounts/\(card.id)")
        XCTAssertEqual(d.account.shown, 50_000)
        XCTAssertNil(d.positions)
        let _: Done = try await c.send("DELETE", "/balances/\(try XCTUnwrap(d.balances.first).id)")
        d = try await c.send("GET", "/accounts/\(card.id)")
        XCTAssertEqual(d.balances.count, 36)

        let b = try XCTUnwrap(o.accounts.first { $0.name == "Index brokerage" })
        d = try await c.send("GET", "/accounts/\(b.id)")
        XCTAssertEqual(d.positions?.count, 3)
        let h: Holdings = try await c.send("GET", "/holdings")
        XCTAssertEqual(h.total, o.total(.investments))
        do { _ = try await c.data("POST", "/prices/refresh"); XCTFail("prices are off") } catch let p as Problem { XCTAssertEqual(p.message, "Turn on automatic prices first.") }

        let p: PlanPage = try await c.send("GET", "/plan")
        XCTAssertEqual(p.scenario(nil)?.name, "Steady saving")
        XCTAssertEqual(p.scenarios.count, 2)
        XCTAssertEqual(p.track?.planned?.net, p.now.net)
        let last = try XCTUnwrap(p.scenarios[0].result.rows.last)
        XCTAssertLessThan(last.value(.net, real: true), last.value(.net, real: false))

        let page: RetirementPage = try await c.send("GET", "/retirement")
        let r = try XCTUnwrap(page.result)
        XCTAssertEqual(r.plan?.name, "Steady saving")
        XCTAssertEqual(r.rates.count, 3)
        XCTAssertFalse(r.isEmpty)

        var cash: CashPage = try await c.send("GET", "/cash")
        XCTAssertEqual(cash.years.count, 2)
        XCTAssertEqual(cash.years[1].start, cash.years[0].end)
        XCTAssertEqual(cash.years[1].target?.name, "New kitchen")
        XCTAssertTrue(cash.years.allSatisfy { $0.lowestRow != nil || $0.ahead?.name == "" })
        XCTAssertEqual(cash.years[1].rows.first { $0.kind == "vest" }?.note, "20 shares × $251.20 × 65%")
        let _: Done = try await c.send("POST", "/cash/checks", body: NewCheck(date: cash.today, of: "fund", cents: 987_600))
        cash = try await c.send("GET", "/cash")
        XCTAssertEqual(cash.years[0].planned(on: cash.today, loan: false), 987_600)

        _ = try await c.data("POST", "/logout")
        do { _ = try await c.data("GET", "/overview"); XCTFail("signed out") } catch let p as Problem { XCTAssertEqual(p.kind, .signedOut) }
        do { _ = try await Client(server: URL(string: "http://127.0.0.1:9")!).data("GET", "/session"); XCTFail("no server") } catch let p as Problem { XCTAssertEqual(p.kind, .offline) }
    }
}
