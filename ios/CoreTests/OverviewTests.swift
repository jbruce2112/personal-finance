import XCTest
@testable import FinanceCore

final class OverviewTests: XCTestCase {
    func testOverviewMeasures() throws {
        func overview(_ extra: String, _ inRange: String) throws -> Overview {
            try Client.decode(Data(#"{"net":700,"assets":1000,"debts":-300,"byGroup":{},"goals":[],"series":[{"date":"2030-01-01","net":900,"assets":900,"debts":0},{"date":"2030-02-01","net":700,"assets":1000,"debts":-300}],"accounts":[{"id":1,"name":"Car","kind":"loan","closed":true,"group":"debt","cents":0,"asOf":null\#(inRange)},{"id":2,"name":"Card","kind":"credit_card","closed":false,"group":"debt","cents":-300,"asOf":null}]\#(extra)}"#.utf8))
        }
        let o = try overview(#","since":{"assets":"2030-01-01","debts":"2030-02-01"},"change":{"net":{"period":"1y","since":"2029-02-01","cents":-20000,"pct":-0.2222,"added":[{"name":"Card","cents":-300}]},"assets":{"period":null,"since":"2030-01-01","cents":100000,"pct":0.0001,"added":[]},"debts":null}"#, #","inRange":false"#)
        XCTAssertEqual(o.change(.net)?.amount, "▼ $200 (22.2%)")
        XCTAssertEqual(o.change(.net)?.when, "in the past year")
        XCTAssertEqual(o.change(.assets)?.amount, "▲ $1,000 (<0.1%)")
        XCTAssertEqual(o.change(.assets)?.when, "since Jan 1, 2030")
        XCTAssertEqual(o.change(.assets)?.unbrokenWhen, "since\u{00A0}Jan\u{00A0}1,\u{00A0}2030")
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

    func testDueNote() throws {
        func note(_ due: [Bool]) throws -> String? { try overview(accounts: due.enumerated().map { account(id: $0.offset, due: $0.element) }).dueNote }
        XCTAssertEqual(try note([false]), "Everything is up to date")
        XCTAssertEqual(try note([true, false]), "1 account needs an update")
        XCTAssertEqual(try note([true, true, true]), "3 accounts need an update")
        // An older server has no check-in.
        XCTAssertNil(try overview(accounts: [account()]).dueNote)
        XCTAssertNil(try overview(accounts: [account()]).dueCount)
        XCTAssertEqual(try overview(accounts: [account(due: true), account(id: 2, due: false)]).dueCount, 1)
        // Only a balance that's due puts the row at the top.
        XCTAssertTrue(try overview(accounts: [account(due: true), account(id: 2, due: false)]).updateIsDue)
        XCTAssertFalse(try overview(accounts: [account(due: false)]).updateIsDue)
        XCTAssertFalse(try overview(accounts: [account()]).updateIsDue)
    }

    func testTotalsAndAccounts() throws {
        let o = try overview(net: 700, assets: 1000, debts: -300, byGroup: ["cash": 400, "debt": -300], accounts: [
            account(id: 1, group: "cash", cents: 100), account(id: 2, group: "cash", cents: -500), account(id: 3, group: "cash", cents: 300),
            account(id: 4, group: "cash", cents: 900, closed: true), account(id: 5, group: "debt", cents: -300), account(id: 6, group: "cash", cents: nil),
        ])
        XCTAssertEqual(o.total(.cash), 400)
        XCTAssertEqual(o.total(.debt), 300)
        XCTAssertEqual(o.total(.property), 0)
        XCTAssertEqual(o.accounts(in: .cash).map(\.id), [2, 3, 1, 6])
        XCTAssertEqual(o.accounts(in: .debt).map(\.id), [5])
        XCTAssertEqual(o.accounts(in: .property), [])
        XCTAssertEqual([.net, .assets, .debts].map { o.amount($0) }, [700, 1000, 300])
    }

    func testPickedDay() throws {
        let o = try overview(net: 7, assets: 10, debts: -3, series: [point("2030-03-05", net: 5, assets: 6, debts: -1)])
        let at = o.series[0]
        XCTAssertEqual(Overview.netTitle(at: at), "Net worth on Mar 5, 2030")
        XCTAssertEqual(Overview.netTitle(at: nil), "Net worth")
        XCTAssertEqual([.net, .assets, .debts].map { o.amount($0, at: at) }, [5, 6, 1])
        XCTAssertEqual([.net, .assets, .debts].map { o.amount($0, at: nil) }, [7, 10, 3])
    }

    func testNearestDay() {
        let days = ["2030-01-01", "2030-01-11", "2030-01-21"].enumerated().map { DayAmount(date: day($0.element), cents: $0.offset) }
        XCTAssertEqual(days.nearest(day("2029-06-01"))?.cents, 0)
        XCTAssertEqual(days.nearest(day("2030-01-08"))?.cents, 1)
        XCTAssertEqual(days.nearest(day("2030-01-14"))?.cents, 1)
        XCTAssertEqual(days.nearest(day("2031-01-01"))?.cents, 2)
        // Halfway between two, it's the earlier.
        XCTAssertEqual(days.nearest(day("2030-01-06"))?.cents, 0)
        XCTAssertNil([DayAmount]().nearest(day("2030-01-01")))
    }

    func testChartWords() {
        XCTAssertEqual(Overview.Measure.net.emptyChart(days: 0), "Nothing to show for net worth yet.")
        XCTAssertEqual(Overview.Measure.debts.emptyChart(days: 0), "Nothing to show for debts yet.")
        XCTAssertEqual(Overview.Measure.assets.emptyChart(days: 1), "One day of data in this range so far.")
        XCTAssertNil(Overview.Measure.assets.emptyChart(days: 2))
        let days = [DayAmount(date: day("2030-01-01"), cents: 500), DayAmount(date: day("2030-02-01"), cents: 123_400)]
        XCTAssertEqual(days.spoken("Assets"), "Assets from Jan 1, 2030 to Feb 1, 2030, now $1,234")
        XCTAssertEqual([DayAmount]().spoken("Assets"), "Assets")
        XCTAssertEqual([Overview.Measure.net, .assets, .debts].map(\.hint), ["Shows net worth in the chart", "Shows assets in the chart", "Shows debts in the chart"])
        XCTAssertEqual([Overview.Measure.net, .assets, .debts].map(\.changeName), [nil, "Assets", "Debts"])
        XCTAssertEqual([Overview.Measure.net, .assets, .debts].map(\.isOwed), [false, false, true])
    }

    func testRanges() throws {
        XCTAssertEqual(Overview.ranges.map { $0.1 }, ["1M", "6M", "YTD", "1Y", "5Y", "All"])
        XCTAssertEqual(Overview.path(range: "ytd"), "/overview?range=ytd")
        // Every range has words of its own, except all of it, which says since when.
        let words = try Overview.ranges.map { r -> String in
            let c: Overview.Change = try decode(change(period: r.0, since: "2030-01-01", cents: 0))
            return c.when
        }
        XCTAssertEqual(words, ["in the past month", "in the past 6 months", "this year", "in the past year", "in the past 5 years", "since Jan 1, 2030"])
    }

    func testChangeLine() throws {
        func words(_ cents: Int, name: String? = nil, owed: Bool = false) throws -> Overview.Change.Words {
            let c: Overview.Change = try decode(change(period: "1y", cents: cents, pct: 0.5))
            return c.words(name: name, owed: owed)
        }
        XCTAssertEqual(try words(20_000), .init(lead: "", amount: "▲ $200 (50.0%)", isGood: true, spoken: "up $200 (50.0%) in the past year"))
        XCTAssertEqual(try words(-20_000), .init(lead: "", amount: "▼ $200 (50.0%)", isGood: false, spoken: "down $200 (50.0%) in the past year"))
        // Owing more is bad, and owing less is good.
        XCTAssertEqual(try words(20_000, name: "Debts", owed: true), .init(lead: "Debts ", amount: "▲ $200 (50.0%)", isGood: false, spoken: "Debts up $200 (50.0%) in the past year"))
        XCTAssertEqual(try words(-20_000, name: "Debts", owed: true), .init(lead: "Debts ", amount: "▼ $200 (50.0%)", isGood: true, spoken: "Debts down $200 (50.0%) in the past year"))
        let none = try words(49), named = try words(-49, name: "Assets")
        XCTAssertEqual([none.lead, none.spoken], ["No change ", "no change in the past year"])
        XCTAssertEqual([named.lead, named.spoken], ["Assets no change ", "Assets no change in the past year"])
        XCTAssertNil(none.amount)
        XCTAssertNil(named.amount)
    }

    func testNewAccountsInChange() throws {
        func note(_ n: Int) throws -> String {
            let c: Overview.Change = try decode(change(cents: 100, added: Array(repeating: ["name": "Card", "cents": 100], count: n)))
            return c.addedNote
        }
        XCTAssertEqual(try note(1), "Includes an account with no balance before then:")
        XCTAssertEqual(try note(2), "Includes 2 accounts with no balance before then:")
        XCTAssertEqual([true, false].map { Overview.Change.listState(isOpen: $0) }, ["Shown", "Hidden"])
    }

    func testGoals() throws {
        let o = try overview(goals: [goal(cents: 200_000_00, current: 50_000_00), goal(cents: 100_00, current: 150_00, basis: "net"), goal(cents: 0, current: 150_00), goal(cents: 0, current: 0)])
        XCTAssertEqual(o.goals.map(\.share), [0.25, 1.5, 0, 0])
        XCTAssertEqual(o.goals.map { percent($0.share) }, ["25.0%", "150.0%", "0.0%", "0.0%"])
        XCTAssertEqual(o.goals[0].note, "$50,000 of $200,000 in investments")
        XCTAssertEqual(o.goals[1].note, "$150 of $100 in net worth")
    }

    func testAccountRowNote() throws {
        func note(_ a: JSON, now: String = "2030-03-01") throws -> String { (try decode(a) as Account).rowNote(now: day(now)) }
        XCTAssertEqual(try note(account(kind: "savings")), "Savings · no balance yet")
        XCTAssertEqual(try note(account(asOf: "2030-02-01", due: true)), "Needs an update · Feb 1, 2030")
        XCTAssertEqual(try note(account(asOf: "2020-02-01", due: false)), "Checking · Feb 1, 2020")
        // Due without a balance is a missing balance first.
        XCTAssertEqual(try note(account(due: true)), "Checking · no balance yet")
        // An older server doesn't say, so 45 days is the limit.
        XCTAssertEqual(try note(account(asOf: "2030-01-01"), now: "2030-02-15"), "Checking · Jan 1, 2030")
        XCTAssertEqual(try note(account(asOf: "2030-01-01"), now: "2030-02-16"), "Needs an update · Jan 1, 2030")
        XCTAssertFalse((try decode(account()) as Account).isStale(now: day("2030-01-01")))
        XCTAssertFalse((try decode(account(asOf: "unknown")) as Account).isStale(now: day("2030-01-01")))
        XCTAssertEqual((try decode(account(kind: "boat")) as Account).kindLabel, "boat")
    }

    func testWhyHeading() throws {
        let p: Period = try decode(period("2030-03"))
        XCTAssertEqual(p.heading(.net), "Why it changed in March 2030")
        XCTAssertEqual(p.heading(.assets), "Why net worth changed in March 2030")
        XCTAssertEqual(p.heading(.debts), "Why net worth changed in March 2030")
        XCTAssertEqual((try decode(period("2030")) as Period).heading(.net), "Why it changed in 2030")
    }
}
