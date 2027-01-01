import XCTest
@testable import FinanceCore

final class CoreTests: XCTestCase {
    func testCheckin() throws {
        func item(_ id: Int, _ kind: String, _ group: String, _ cents: String, _ held: Bool = false, _ due: Bool = true) -> String {
            #"{"id":\#(id),"name":"A\#(id)","kind":"\#(kind)","closed":false,"group":"\#(group)","cents":\#(cents),"asOf":null,"due":\#(due),"hasPositions":\#(held),"oldPrice":null}"#
        }
        let list = [item(1, "checking", "cash", "1000"), item(2, "credit_card", "debt", "-5000"), item(3, "brokerage", "investments", "9", true), item(4, "savings", "cash", "null"), item(5, "loan", "debt", "-1", false, false)]
        let c: Checkin = try Client.decode(Data("{\"net\":0,\"accounts\":[\(list.joined(separator: ","))]}".utf8))
        XCTAssertEqual(c.items(due: true).map(\.id), [3, 1, 4, 2])
        XCTAssertEqual(c.items(due: false).map(\.id), [5])
        let by = Dictionary(uniqueKeysWithValues: c.accounts.map { ($0.id, $0) })
        var d = CheckinDraft(typed: [1: " ", 2: "$70.00", 4: "12"], same: [3])
        XCTAssertEqual(d.change(by[2]!), 2000)
        XCTAssertNil(d.change(by[4]!))
        XCTAssertEqual(try d.request(c.accounts), CheckinRequest(balances: [.init(id: 2, cents: -7000), .init(id: 4, cents: 1200)], same: [3]))
        // Its holdings were edited since, so it no longer asks.
        d.same.insert(5)
        XCTAssertFalse(d.isFilled(try XCTUnwrap(try Client.decode(Data("{\"accounts\":[\(item(5, "brokerage", "investments", "9", true, false))]}".utf8)) as Checkin?).accounts[0]))
        d.typed[1] = "1.2.3"
        XCTAssertThrowsError(try d.request(c.accounts))
    }

    func testRing() throws {
        func ring(_ cents: [Int]) -> Ring { Ring(cents.enumerated().map { .init(key: "\($0.offset)", label: "H\($0.offset)", cents: $0.element) }) }
        let r = ring([25, 50, 0, -5, 25])
        XCTAssertEqual(r.slices.map(\.key), ["1", "0", "4"])
        XCTAssertEqual(r.slices.map(\.color), [1, 2, 3])
        XCTAssertEqual(r.total, 100)
        XCTAssertEqual(r.below.map(\.label), ["H3"])
        // Clockwise from the top: the right half, then the lower left, then the upper left.
        XCTAssertEqual([(9, 0), (-6, 6), (-6, -6)].map { r.slice(x: $0.0, y: $0.1, inner: 7, outer: 10)?.key }, ["1", "0", "4"])
        XCTAssertNil(r.slice(x: 1, y: 1, inner: 7, outer: 10))
        XCTAssertNil(r.slice(x: 11, y: 0, inner: 7, outer: 10))
        XCTAssertEqual(ring([6, 5, 4, 3, 2, 1]).slices.map(\.color), [1, 2, 3, 4, 5, 7])
        let many = ring(Array(1...13))
        XCTAssertEqual(many.slices.count, 11)
        XCTAssertEqual(many.slices.last, .init(key: " other", label: "Other (3)", cents: 6, color: nil))
        XCTAssertEqual(ring(Array(1...11)).slices.last?.label, "H0")
        XCTAssertEqual(ring([]).slices.count, 0)
    }

    func testHoldingsByAccount() throws {
        func holdings(_ extra: String) throws -> Holdings { try Client.decode(Data(#"{"holdings":[{"key":"T:AAA","symbol":"AAA","name":"A fund","quantity":1,"cents":700,"costCents":0,"costKnown":false,"price":7,"priceDate":null,"accounts":[{"id":1,"name":"Broker"}]}],"unlistedCents":300,"quotes":{"enabled":false,"last":null}\#(extra)}"#.utf8)) }
        let h = try holdings(#","accounts":[{"id":1,"name":"Broker","kind":"brokerage","closed":false,"cents":700,"asOf":"2030-01-02","count":1},{"id":2,"name":"Plan","kind":"retirement","closed":false,"cents":300,"asOf":null,"count":null},{"id":3,"name":"Gone","kind":"hsa","closed":true,"cents":0,"asOf":null,"count":0}]"#)
        XCTAssertEqual(h.byHolding.slices.map(\.label), ["AAA", "Not itemized"])
        XCTAssertEqual(h.byAccount.slices.map(\.label), ["Broker", "Plan"])
        XCTAssertEqual(h.shownAccounts.map(\.note), ["Brokerage · 1 holding · Jan 2, 2030", "Retirement · total balance only"])
        XCTAssertFalse(h.shownAccounts[0].account.isDebt)
        let old = try holdings("")
        XCTAssertEqual(old.byAccount.slices.count, 0)
        XCTAssertEqual(old.shownAccounts.count, 0)
    }

    func testReachHint() throws {
        for (address, word) in ["192.168.1.20": "home Wi-Fi", "nas": "home Wi-Fi", "100.101.2.3": "Tailscale", "box.tail1234.ts.net": "Tailscale", "money.example.com": "internet"] {
            XCTAssertTrue(reachHint(try serverURL(address)).contains(word), address)
        }
    }

    func testOverviewMeasures() throws {
        func overview(_ extra: String, _ inRange: String) throws -> Overview {
            try Client.decode(Data(#"{"net":700,"assets":1000,"debts":-300,"byGroup":{},"goals":[],"series":[{"date":"2030-01-01","net":900,"assets":900,"debts":0},{"date":"2030-02-01","net":700,"assets":1000,"debts":-300}],"accounts":[{"id":1,"name":"Car","kind":"loan","closed":true,"group":"debt","cents":0,"asOf":null\#(inRange)},{"id":2,"name":"Card","kind":"credit_card","closed":false,"group":"debt","cents":-300,"asOf":null}]\#(extra)}"#.utf8))
        }
        let o = try overview(#","since":{"assets":"2030-01-01","debts":"2030-02-01"},"change":{"net":{"period":"1y","since":"2029-02-01","cents":-20000,"pct":-0.2222,"added":[{"name":"Card","cents":-300}]},"assets":{"period":null,"since":"2030-01-01","cents":100000,"pct":0.0001,"added":[]},"debts":null}"#, #","inRange":false"#)
        XCTAssertEqual(o.change(.net)?.amount, "▼ $200 (22.2%)")
        XCTAssertEqual(o.change(.net)?.when, "in the past year")
        XCTAssertEqual(o.change(.assets)?.amount, "▲ $1,000 (<0.1%)")
        XCTAssertEqual(o.change(.assets)?.when, "since Jan 1, 2030")
        XCTAssertNil(o.change(.debts))
        XCTAssertEqual(o.points(.net).map { $0.amount(.net) }, [900, 700])
        XCTAssertEqual(o.points(.assets).map { $0.amount(.assets) }, [900, 1000])
        XCTAssertEqual(o.points(.debts).map { $0.amount(.debts) }, [300])
        XCTAssertEqual(o.closedAccounts.count, 0)
        XCTAssertEqual(try overview(#","since":{"assets":null,"debts":null}"#, #","inRange":true"#).points(.debts).count, 0)
        // An older server says neither, so everything shows.
        let old = try overview("", "")
        XCTAssertEqual(old.points(.debts).count, 2)
        XCTAssertNil(old.change(.net))
        XCTAssertEqual(old.closedAccounts.map(\.id), [1])
    }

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

    func testChanges() throws {
        let c: Changes = try Client.decode(Data(#"{"by":"month","earlier":true,"periods":[{"id":"2030-01","from":"2029-12-31","to":"2030-01-31","cents":0,"parts":[]},{"id":"2030-02","from":"2030-01-31","to":"2030-02-28","cents":900,"parts":[{"id":"added","cents":-300,"items":[{"label":"Bank","cents":-300,"account":1}]},{"id":"unknown","cents":200,"items":[{"label":"Fund","cents":200,"account":2,"since":"2029-11-02"}]},{"id":"tracked","cents":1000,"items":[]},{"id":"later","cents":0,"items":[]}]},{"id":"2030-03","from":"2030-02-28","to":"2030-03-15","cents":0,"parts":[]}]}"#.utf8))
        XCTAssertEqual(c.shown(nil)?.id, "2030-02")
        XCTAssertEqual(c.shown("2030-03")?.id, "2030-03")
        let p = c.periods[1]
        XCTAssertEqual(p.name, "February 2030")
        XCTAssertEqual(p.moved, -100)
        XCTAssertEqual(p.charted.map(\.id), ["added", "unknown"])
        XCTAssertEqual(p.parts.map(\.label), ["Money spent or taken out", "Gain or deposit", "Newly tracked accounts", "Other"])
        XCTAssertEqual(p.parts[1].items[0].note(from: p.from), "Since Nov 2, 2029")
        XCTAssertNil(p.parts[1].items[0].note(from: "2029-10-31"))
    }

    func testColorChoice() throws {
        func known(_ s: String) throws -> AppColor? { let c: ColorChoice = try Client.decode(Data(s.utf8)); return c.known }
        XCTAssertEqual(try known(#"{"quotes":false,"color":"teal"}"#), .teal)
        XCTAssertNil(try known(#"{"color":"mauve"}"#))
        XCTAssertNil(try known(#"{"quotes":false}"#))
        XCTAssertEqual(AppColor.teal.label, "Teal")
    }

    func testMoney() {
        XCTAssertEqual(Money.whole(123_456_789), "$1,234,568")
        XCTAssertEqual(Money.whole(-50_00), "−$50")
        XCTAssertEqual(Money.whole(-20), "$0")
        XCTAssertEqual(Money.whole(nil), "–")
        XCTAssertEqual(Money.exact(-1_234_05), "−$1,234.05")
        XCTAssertEqual(Money.signed(100_00), "+$100")
        XCTAssertEqual([Money.signed(50), Money.signed(49), Money.signed(0)], ["+$1", "$0", "$0"])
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
        XCTAssertEqual(Money.typed(-123405), "-1234.05")
        XCTAssertEqual(Money.flipped("-5"), "5")
        XCTAssertEqual(Money.flipped("5"), "-5")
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
    func testCashPlan() throws {
        func row(_ kind: String, _ date: String, _ balance: Int, _ more: String = "") -> String { #"{"id":null,"kind":"\#(kind)","date":"\#(date)","name":"x","cents":-5,"balance":\#(balance),"saved":0,"loan":null,"side":0\#(more)}"# }
        func year(_ y: Int, _ rows: [String]) -> String { #"{"year":\#(y),"main":"Fund","side":null,"target":null,"start":1,"end":1,"saved":0,"loanStart":null,"loanEnd":null,"sideEnd":0,"low":{"date":"\#(y)-02-01","cents":3,"name":"x"},"ahead":null,"under":null,"rows":[\#(rows.joined(separator: ","))]}"# }
        let years = [year(2030, [row("initial", "2030-01-01", 9), row("scheduled", "2030-02-01", 3, #","interest":500,"paysOff":true"#)]), year(2031, [row("initial", "2031-01-01", 3), row("check", "2031-02-01", 3, #","planned":700"#)])]
        func page(_ today: String) throws -> CashPage { try Client.decode(Data(#"{"today":"\#(today)","settings":{"start":{"date":"2030-01-01","cents":9},"cushion":0,"loan":null,"years":{}},"payoff":null,"years":[\#(years.joined(separator: ","))]}"#.utf8)) }
        XCTAssertEqual(try page("2030-01-15").year(nil)?.year, 2030)
        XCTAssertNil(try page("2030-02-01").follow)
        let follow: CashPage.Follow = try Client.decode(Data(#"{"fund":{"accountId":1,"key":null,"label":"Savings","since":"2030-01-01","asOf":"2030-02-01"},"loan":null,"funds":[],"loans":[]}"#.utf8))
        XCTAssertEqual([follow.fund?.label, follow.fund?.asOf], ["Savings", "2030-02-01"])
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
        // Of the first row, a loan payment and a real balance, only the payment has an icon and moves money.
        XCTAssertEqual(withLoan.rows.map(\.symbol), [nil, "creditcard", nil])
        XCTAssertEqual(withLoan.rows.map(\.hasAmount), [false, true, false])
        XCTAssertEqual(withLoan.rows.indices.map(withLoan.endsMonth), [true, false, false])
        let amounts = try ["-5", "5"].map { c -> CashPage.Row in try Client.decode(Data(row("amount", "2030-02-01", 3).replacingOccurrences(of: #""cents":-5"#, with: #""cents":\#(c)"#).utf8)) }
        XCTAssertEqual(amounts.map(\.symbol), ["minus", "plus"])
        // A vest is money in, with the same icon.
        let vest: CashPage.Row = try Client.decode(Data(row("vest", "2030-02-01", 3).replacingOccurrences(of: #""cents":-5"#, with: #""cents":5"#).utf8))
        XCTAssertEqual(vest.symbol, "plus")
        XCTAssertEqual(amounts.map(\.isIn), [false, true])
    }
    func testRetirementWords() throws {
        func page(goalAge: String, surplus: Int, spend: Int = 100) throws -> RetirementPage {
            try Client.decode(Data(#"{"date":"2025-12-31","birthYear":1985,"investments":500000000,"input":{"growth":0.075},"result":{"age":40,"target":55,"need":{"annual":\#(spend),"goal":700000000},"atTarget":650000000,"surplus":\#(surplus),"goalAge":\#(goalAge),"progress":0.71,"points":[{"date":"2025-12-31","age":40,"cents":500000000},{"date":"2026-12-31","age":41,"cents":1100000000}],"rates":[]}}"#.utf8))
        }
        let short = try page(goalAge: "58", surplus: -500_000_00), r = try XCTUnwrap(short.result)
        XCTAssertEqual(short.rate, "7.5%")
        XCTAssertEqual(r.headline, "At age 58")
        XCTAssertEqual(r.verdict, "At 55 you’d have $6,500,000. That’s $500,000 short of your goal.")
        XCTAssertFalse(r.good)
        XCTAssertEqual(r.shown.count, 2)
        XCTAssertEqual(try page(goalAge: "null", surplus: 1).result?.headline, "Not by age 100")
        XCTAssertEqual(try page(goalAge: "40", surplus: 2_00).result?.verdict, "At 55 you’d have $6,500,000. That covers your goal, with $2 to spare.")
        XCTAssertTrue(try page(goalAge: "40", surplus: 0, spend: 0).result?.isEmpty == true)
        XCTAssertEqual(when(40, now: 40), "Now")
        XCTAssertEqual(when(nil, now: 40), "Not by 100")
        XCTAssertNil(short.track)
    }
    func testPaceWords() throws {
        func track(_ expected: String, more: String = "") throws -> RetirementPage.Track { try Client.decode(Data(#"{"date":"2025-12-31","age":62,"expected":\#(expected),"newAccounts":0,\#(more)"history":[{"date":"2025-12-31","cents":500,"expected":500}],"ahead":[{"date":"2027-12-31","cents":900}]}"#.utf8)) }
        XCTAssertEqual(try track("59000000").verdict(now: 57_000_000), "You’re $20,000 behind where you expected to be.")
        XCTAssertEqual(try track("59000000").verdict(now: 59_500_000), "You’re $5,000 ahead of where you expected to be.")
        XCTAssertEqual(try track("59000000").verdict(now: 59_000_000), "You’re right where you expected to be.")
        XCTAssertEqual(try track("null").verdict(now: 1), "You’ve passed 62, the age this projection ran to.")
        XCTAssertNil(try track("1").before)
        let new = try track("59000000", more: #""earlyUntil":"2026-01-31","before":[{"date":"2024-12-31","cents":400}],"#)
        XCTAssertEqual(new.verdict(now: 1), "Too early to tell. From Jan 31, 2026, this says whether you’re ahead or behind.")
        XCTAssertEqual(new.before?.first?.cents, 400)
    }
    func testSavedCopies() {
        let s = Saved(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        XCTAssertNil(s.read("/cash"))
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
        do { _ = try await c.data("GET", "/overview"); XCTFail("not signed in") } catch let p as Problem { XCTAssertEqual(p.kind, .signedOut) }
        c.token = try await c.signIn(password: "made-up-password")

        let o: Overview = try await c.send("GET", "/overview?range=all")
        XCTAssertEqual(o.accounts.count, 8)
        XCTAssertEqual(o.closedAccounts.map(\.name), ["Car loan"])
        let year: Overview = try await c.send("GET", "/overview?range=1y")
        XCTAssertEqual(year.closedAccounts.count, 0)
        XCTAssertEqual(o.points(.debts).last?.amount(.debts), o.amount(.debts))
        XCTAssertEqual(o.backupFailed, false)
        XCTAssertEqual(o.net, o.assets + o.debts)
        XCTAssertGreaterThan(o.series.count, 30)
        XCTAssertEqual(AccountGroup.allCases.map { o.total($0) }.enumerated().reduce(0) { $0 + ($1.offset == 3 ? -$1.element : $1.element) }, o.net)

        let c12: Changes = try await c.send("GET", "/changes?by=month"), all: Changes = try await c.send("GET", "/changes?by=year")
        XCTAssertEqual(c12.periods.count, 12)
        XCTAssertTrue(c12.earlier)
        XCTAssertEqual(o.why?.id, c12.shown(nil)?.id)
        XCTAssertEqual(all.periods.reduce(0) { $0 + $1.cents }, o.net)
        XCTAssertTrue(c12.periods.flatMap(\.parts).allSatisfy { $0.kind != nil })

        let card = try XCTUnwrap(o.accounts.first { $0.name == "Travel card" })
        let _: Done = try await c.send("POST", "/accounts/\(card.id)/balances", body: NewBalance(cents: -50_000, date: Day.iso(.now)))
        var d: AccountDetail = try await c.send("GET", "/accounts/\(card.id)")
        XCTAssertEqual(d.account.shown, 50_000)
        XCTAssertNil(d.positions)
        let _: Done = try await c.send("PUT", "/balances/\(try XCTUnwrap(d.balances.first).id)", body: NewBalance(cents: -60_000, date: Day.iso(.now)))
        d = try await c.send("GET", "/accounts/\(card.id)")
        XCTAssertEqual(d.account.shown, 60_000)
        let _: Done = try await c.send("DELETE", "/balances/\(try XCTUnwrap(d.balances.first).id)")
        d = try await c.send("GET", "/accounts/\(card.id)")
        XCTAssertEqual(d.balances.count, 6)
        XCTAssertEqual(d.chart?.range, "1y")
        d = try await c.send("GET", "/accounts/\(card.id)?range=all")
        XCTAssertGreaterThanOrEqual(d.history.count, 6)

        XCTAssertNil(d.outlook)

        let home = try XCTUnwrap(o.accounts.first { $0.name == "Home loan" })
        XCTAssertFalse(home.isStale())
        d = try await c.send("GET", "/accounts/\(home.id)")
        XCTAssertEqual(d.outlook?.next.map { $0.interest + $0.principal }, 190_000)
        XCTAssertNotNil(d.outlook?.payoff)

        let b = try XCTUnwrap(o.accounts.first { $0.name == "Index brokerage" })
        d = try await c.send("GET", "/accounts/\(b.id)")
        XCTAssertEqual(d.positions?.count, 3)
        let h: Holdings = try await c.send("GET", "/holdings")
        XCTAssertEqual(h.total, o.total(.investments))
        XCTAssertEqual(h.byHolding.total, h.total)
        XCTAssertEqual(h.byAccount.total, h.total)
        XCTAssertEqual(h.shownAccounts.map(\.name).sorted(), ["401(k)", "Index brokerage"])
        do { _ = try await c.data("POST", "/prices/refresh"); XCTFail("prices are off") } catch let p as Problem { XCTAssertEqual(p.message, "Turn on automatic prices first.") }

        let page: RetirementPage = try await c.send("GET", "/retirement")
        let r = try XCTUnwrap(page.result)
        XCTAssertEqual(page.track?.expected, page.investments)
        XCTAssertNotNil(page.track?.earlyUntil)
        XCTAssertGreaterThan(page.track?.before?.count ?? 0, 20)
        XCTAssertEqual(o.goals.first?.cents, r.need.goal)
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

        let checkin: Checkin = try await c.send("GET", "/checkin")
        XCTAssertEqual(checkin.accounts.filter { $0.hasPositions }.count, 2)
        let bank = try XCTUnwrap(checkin.accounts.first { $0.account.name == "Everyday checking" }), was = try XCTUnwrap(bank.account.cents)
        let saved: CheckinResult = try await c.send("POST", "/checkin", body: CheckinRequest(balances: [.init(id: bank.id, cents: was + 100)], same: [b.id]))
        XCTAssertEqual(saved.saved, 2)
        XCTAssertEqual(saved.net - saved.before, 100)

        XCTAssertEqual(home.paidOff, false)
        let _: Done = try await c.send("POST", "/accounts/\(home.id)/balances", body: NewBalance(cents: 0, date: Day.iso(.now)))
        d = try await c.send("GET", "/accounts/\(home.id)")
        XCTAssertEqual(d.account.paidOff, true)
        XCTAssertFalse(d.account.closed)
        let _: Done = try await c.send("PATCH", "/accounts/\(home.id)", body: CloseAccount())
        d = try await c.send("GET", "/accounts/\(home.id)")
        XCTAssertTrue(d.account.closed)

        _ = try await c.data("POST", "/logout")
        do { _ = try await c.data("GET", "/overview"); XCTFail("signed out") } catch let p as Problem { XCTAssertEqual(p.kind, .signedOut) }
        do { _ = try await Client(server: URL(string: "http://127.0.0.1:9")!).data("GET", "/session"); XCTFail("no server") } catch let p as Problem { XCTAssertEqual(p.kind, .offline) }
    }
}
