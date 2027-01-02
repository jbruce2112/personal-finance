import XCTest
@testable import FinanceCore

@MainActor final class CashDeskTests: XCTestCase {
    private func row(_ id: String, _ kind: String, _ date: String, _ cents: Int = 0, _ more: String = "") -> String {
        #"{"id":\#(id),"kind":"\#(kind)","date":"\#(date)","name":"x","cents":\#(cents),"balance":100000,"saved":0,"loan":null,"side":0\#(more)}"#
    }
    private func year(_ y: Int, target: String = "null", _ rows: [String] = []) -> String {
        #"{"year":\#(y),"main":"Fund","side":null,"target":\#(target),"start":1,"end":200000,"saved":0,"loanStart":900000,"loanEnd":0,"sideEnd":0,"low":{"date":"\#(y)-02-01","cents":3,"name":"x"},"ahead":null,"under":null,"rows":[\#(([row("null", "initial", "\(y)-01-01")] + rows).joined(separator: ","))]}"#
    }
    private func desk(loan: Bool = true, fund: String = "null", checks: String = "", projects: String = "", setup: String = "{}", price: String = "10.5") throws -> CashDesk {
        let owed = loan ? #"{"name":"Boat","cents":900000,"date":"2030-01-01","rate":0.0725,"payment":45050,"paymentName":"Boat payment","next":"2030-02-01","number":3}"# : "null"
        let events = #"{"id":1,"date":"2030-02-01","kind":"amount","name":"Pay","cents":-12550,"key":null,"shares":null,"keep":null,"project_id":null},{"id":2,"date":"2031-03-01","kind":"vest","name":"RSU","cents":null,"key":"S:AAA","shares":20,"keep":0.65,"project_id":null}"#
        return try Client.decode(Data(#"{"today":"2030-01-15","settings":{"start":{"date":"2030-01-01","cents":1200000},"cushion":400000,"loan":\#(owed),"years":\#(setup)},"follow":{"fund":\#(fund),"loan":null,"funds":[{"accountId":1,"key":null,"label":"Savings","cents":5},{"accountId":3,"key":"S:AAA","label":"AAA in Broker","cents":null}],"loans":[{"accountId":6,"label":"Home"}]},"events":[\#(events)],"years":[\#(year(2030, [row("1", "amount", "2030-02-01", -12550)])),\#(year(2031, target: #"{"name":"Deck","cents":500000}"#, [row("2", "vest", "2031-03-01", 5)]))],"checks":[\#(checks)],"payoff":"2031-05-01","stocks":[{"key":"S:AAA","symbol":"AAA","price":\#(price),"date":null}],"projects":[\#(projects)]}"#.utf8))
    }
    private let fence = #"{"id":7,"name":"Fence","cents":850000,"done":false,"items":[],"eventId":null,"date":null,"savingIn":[],"plans":[]}"#
    private let shed = #"{"id":8,"name":"Shed","cents":30050,"done":false,"items":[{"name":"Wood","cents":20050,"done":true},{"name":"Roof","cents":10000,"done":false}],"eventId":4,"date":"2030-05-01","savingIn":[2030,2031],"plans":[]}"#

    private func said(_ run: () throws -> Any) -> String { do { _ = try run(); return "" } catch { return (error as? Problem)?.message ?? "\(error)" } }

    func testAWhatIfCountsOnlyUnderItsOwnChoice() throws {
        let ten = try desk(), d = try desk(price: "9")
        var w = CashWhatIf()
        w.choose(10)
        XCTAssertNil(w.plan)
        w.answered(ten, for: 10)
        XCTAssertNotNil(w.plan)
        w.choose(20)
        XCTAssertNil(w.plan)
        // An answer for a choice that's gone changes nothing.
        w.answered(d, for: 30)
        w.failed("Late.", for: 30)
        XCTAssertNil(w.plan)
        XCTAssertNil(w.error)
        w.failed("No.", for: 20)
        XCTAssertEqual([w.drop], [10])
        XCTAssertNotNil(w.plan)
        XCTAssertEqual(w.error, "No.")
        // Loading the same choice again keeps its figures if that fails.
        w.failed("Still no.", for: 10)
        XCTAssertEqual(w.drop, 10)
        w.choose(0)
        XCTAssertNil(w.plan)
        XCTAssertNil(w.error)
        w.choose(10)
        XCTAssertNil(w.plan)
        w.failed("No.", for: 10)
        XCTAssertEqual(w.drop, 0)
    }

    /// The cases of server/test/drop.test.ts.
    func testDropDates() async {
        func drop(_ list: [String], _ i: Int, _ gap: Int, today: String = "2029-06-01") -> String? {
            let rows = list.map { x -> (date: String, kind: String) in let p = x.split(separator: " "); return ("2030-\(p[0])", p.count > 1 ? String(p[1]) : "amount") }
            return PlanDrop.date(rows, i, gap: gap, today: today).map { String($0.dropFirst(5)) }
        }
        let y = ["01-01 initial", "01-15", "03-01", "07-01", "08-01", "10-15"]
        XCTAssertEqual([drop(y, 1, 4), drop(y, 1, 6), drop(y, 5, 3), drop(y, 2, 5)], ["07-15", "10-15", "06-15", "08-01"])
        XCTAssertEqual(drop(["01-01 initial", "01-15", "11-20"], 1, 3), "12-15")
        XCTAssertEqual(drop(["01-01 initial", "01-31", "06-10", "07-01"], 1, 3), "06-30")
        XCTAssertEqual(drop(["01-01 initial", "01-15", "07-01", "07-10"], 1, 3), "07-09")
        XCTAssertEqual(drop(["01-01 initial", "01-15", "06-30", "07-01"], 1, 3), "07-01")
        XCTAssertEqual(drop(["01-01 initial", "01-15", "07-03", "07-03"], 1, 3), "07-03")
        XCTAssertEqual([0, 1, 2, 9].map { drop(["01-01 initial", "01-15", "03-01"], 1, $0) }, [nil, nil, nil, nil])
        XCTAssertEqual(drop(["01-01 initial", "01-01", "07-01 check", "08-10"], 1, 3), "08-01")
        XCTAssertEqual(drop(["01-01 initial", "07-01", "08-20", "10-05"], 3, 2, today: "2030-07-10"), "08-05")
        XCTAssertEqual(drop(["01-01 initial", "03-01", "10-05"], 2, 1, today: "2030-07-10"), "02-05")
    }

    func testArrowKeysStepOverTheRowItself() async throws {
        let y = try desk().page.years[0]
        XCTAssertEqual(y.rows.count, 2)
        XCTAssertEqual(y.step(1, from: nil, by: -1), 1)
        XCTAssertEqual(y.step(1, from: nil, by: 1), 1)
        XCTAssertEqual(y.step(0, from: nil, by: 1), 2)
    }

    func testWhatThePageSays() async throws {
        let d = try desk()
        XCTAssertTrue(d.canRemoveYear)
        XCTAssertEqual(d.removeYearTitle, "Remove 2031 and Its 1 Event")
        XCTAssertEqual(d.realYear(2031)?.year, 2030)
        XCTAssertEqual(CashDesk.drops.map(d.dropLabel), ["Today, $10.50", "Down 10%", "Down 20%", "Down 30%"])
        XCTAssertEqual(CashDesk.path(drop: 20), "/cash?drop=0.2")
        XCTAssertEqual(d.allNotes.map(\.text), ["Boat is paid off on May 1, 2031. After that, its payments stay in the fund.", "Deck costs $5,000, which is $3,000 more than 2031 ends with."])
        XCTAssertEqual(d.loanLabel(d.page.years[0])?.value, "$9,000 → paid off")
        XCTAssertNil(try desk(loan: false).loanLabel(d.page.years[0]))
        XCTAssertEqual(try desk(price: "null").missingPrices.map(\.symbol), ["AAA"])
        let rows = d.page.years[1].rows
        XCTAssertEqual([d.event(rows[0])?.id, d.event(rows[1])?.id], [nil, 2])
        XCTAssertEqual(d.note(rows[0], in: d.page.years[1]), "Carried over from 2030")
        XCTAssertNil(d.followsNote)
        XCTAssertTrue(d.typesBalances)
        let followed = try desk(loan: false, fund: #"{"accountId":1,"key":null,"label":"Savings","since":"2030-01-01","asOf":"2030-01-10"}"#)
        XCTAssertEqual(followed.followsNote, "The balance follows Savings, last updated Jan 10, 2030.")
        XCTAssertFalse(followed.typesBalances)
    }

    func testRealBalances() async throws {
        let d = try desk(checks: #"{"id":1,"date":"2030-01-05","of":"fund","cents":900000,"planned":1050000},{"id":-1,"date":"2030-01-09","of":"fund","cents":910000,"planned":900000,"from":"Savings","accountId":1},{"id":3,"date":"2030-01-09","of":"loan","cents":1,"planned":900000}"#)
        XCTAssertEqual(d.soFar(2030), "So far you have $1,400 less than the events add up to.")
        XCTAssertEqual(d.biggestGap(2030), "The biggest gap is $1,500 on Jan 5.")
        XCTAssertNil(d.soFar(2031))
        XCTAssertEqual(d.checks.map(\.isMissing), [true, false, false])
        let c = try CashChange.check(on: XCTUnwrap(Day.date("2030-01-05")), loan: true, "1,234.50")
        XCTAssertEqual(c.body, ["date": "2030-01-05", "of": "loan", "cents": 123450])
        XCTAssertEqual(said { try CashChange.check(on: .now, loan: false, "x") }, "Enter the balance in dollars.")
        XCTAssertEqual(said { try CashChange.price("AAA", "0") }, "Enter a price in dollars.")
    }

    func testEvents() async throws {
        let d = try desk(projects: "\(fence),\(shed)")
        var f = EventForm(d, year: 2031)
        XCTAssertEqual(Day.iso(f.date), "2031-01-01")
        XCTAssertEqual(Day.iso(EventForm(d, year: 2030).date), "2030-01-15")
        XCTAssertEqual(f.tabs(d), [.amount, .vest, .loan, .project])
        XCTAssertEqual(f.keep, "65")
        XCTAssertEqual(f.trial(), nil)
        f.amountText = "1,250.50"
        guard case .object(let t)? = f.trial(), case .object(let e)? = t["event"] else { return XCTFail() }
        XCTAssertEqual(e["name"], "New event")
        XCTAssertEqual(said { try f.request() }, "Say what it’s for.")
        f.name = " Taxes "; f.months = "3"
        XCTAssertEqual(try f.request(), Change(method: "POST", path: "/cash/events", body: ["date": "2031-01-01", "kind": "amount", "name": "Taxes", "cents": -125050, "months": 3]))
        f.months = "0"
        XCTAssertEqual(said { try f.request() }, "Repeat for 1 to 120 months.")
        f.months = "1"; f.tab = .loan; f.hasInterest = true
        XCTAssertEqual(try f.request().body, ["date": "2031-01-01", "kind": "payment", "name": "Taxes", "cents": 125050, "months": 1])
        f.tab = .vest; f.name = ""; f.shares = "20"; f.keep = "62.5"
        XCTAssertEqual(try f.request().body, ["date": "2031-01-01", "kind": "vest", "name": "", "symbol": "AAA", "shares": 20.0, "keep": 0.625, "months": 1])
        f.keep = "120"
        XCTAssertEqual(said { try f.request() }, "Enter what you keep after tax as a percentage, from 0 to 100.")

        let old = EventForm(d, year: 2030, event: d.events[0])
        XCTAssertEqual([old.amountText, old.title], ["125.50", "Edit Pay"])
        XCTAssertTrue(old.isOut)
        XCTAssertEqual(try old.request(), Change(method: "PUT", path: "/cash/events/1", body: ["date": "2030-02-01", "kind": "amount", "name": "Pay", "cents": -12550]))
        guard case .object(let o)? = old.trial() else { return XCTFail() }
        XCTAssertEqual(o["id"], 1)

        // A project has one date, so one that's in the plan already isn't offered.
        let p = EventForm(d, year: 2030, fill: .init(projectId: 7))
        XCTAssertEqual(p.projects(d).map(\.id), [7])
        XCTAssertEqual(try p.request().body, ["date": "2030-01-15", "kind": "project", "projectId": 7])
        let gap = EventForm(d, year: 2030, fill: .init(date: "2030-01-05", cents: 150000))
        XCTAssertFalse(gap.isOut)
        XCTAssertEqual(gap.amountText, "1500")
    }

    func testWhatAnEventWouldDo() async throws {
        var f = EventForm(try desk(), year: 2030)
        func note(_ event: String, before: Int) throws -> String? { (try Client.decode(Data(#"{"payoff":null,"event":\#(event),"years":[{"year":2030,"before":{"date":"2030-02-01","cents":\#(before)},"after":{"date":"2030-03-01","cents":500000}}]}"#.utf8)) as CashTry).note(f) }
        XCTAssertEqual(try note(#"{"cents":-5000,"balance":700000}"#, before: 600000), "−$50, leaving $7,000. The lowest point in 2030 goes from $6,000 to $5,000, on Mar 1.")
        XCTAssertEqual(try note(#"{"cents":0,"balance":0,"notNeeded":true}"#, before: 500000), "The loan is already paid off by then. The lowest point in 2030 stays at $5,000.")
        f.tab = .vest
        XCTAssertEqual(try note(#"{"cents":0,"balance":700000,"price":null}"#, before: 500000)?.prefix(41), "There is no price for this ticker yet, so")
    }

    func testLoan() async throws {
        let d = try desk()
        var f = PlanLoanForm(d.settings.loan)
        XCTAssertEqual([f.rate, f.payment, f.number], ["7.25", "450.50", "3"])
        XCTAssertEqual(try f.request().body, ["loan": ["name": "Boat", "cents": 900000, "date": "2030-01-01", "rate": 0.0725, "payment": 45050, "paymentName": "Boat payment", "next": "2030-02-01", "number": 3]])
        XCTAssertNotNil(f.trial())
        f.rate = ""
        XCTAssertNil(f.trial())
        XCTAssertEqual(said { try f.request() }, "Enter the rate as a percentage, from 0 to 100.")
        XCTAssertFalse(PlanLoanForm(nil).canSave)
    }

    func testSettings() async throws {
        let d = try desk(projects: "\(fence),\(shed)", setup: #"{"2030":{"main":"Fund","side":null,"target":null},"2031":{"main":"Fund","side":null,"target":{"name":"Deck","cents":500000}}}"#)
        var f = PlanSettingsForm(d, year: 2031)
        XCTAssertEqual(f.goal, .other)
        XCTAssertEqual([f.start, f.cushion, f.goalName, f.goalCost], ["12000", "4000", "Deck", "5000"])
        // Nothing about accounts is sent until it changes, and the other years stay as they are.
        XCTAssertEqual(try f.request().body, ["start": ["date": "2030-01-01", "cents": 1200000], "cushion": 400000, "years": ["2030": ["main": "Fund", "side": nil, "target": nil], "2031": ["main": "Fund", "side": nil, "target": ["name": "Deck", "cents": 500000]]]])
        f.goal = .project(8); f.side = "Spare"; f.cushion = ""; f.fund = PlanLink(accountId: 3, key: "S:AAA")
        XCTAssertEqual(f.goalNote, "This project is done or has a date in the plan, so its cost is already in the balance.")
        guard case .object(let b)? = try f.request().body, case .object(let years)? = b["years"] else { return XCTFail() }
        XCTAssertEqual(b["cushion"], 0)
        XCTAssertEqual(years["2031"], ["main": "Fund", "side": "Spare", "target": ["name": "Shed", "cents": 30050, "projectId": 8]])
        XCTAssertEqual(b["follow"], ["fund": ["accountId": 3, "key": "S:AAA"], "loan": nil])
        f.goal = .project(7)
        XCTAssertEqual(f.goalNote, "Its cost, $8,500, comes from Projects.")
        let linked = PlanSettingsForm(try desk(projects: fence, setup: #"{"2031":{"main":"Fund","side":null,"target":{"name":"Fence","cents":1,"projectId":7}}}"#), year: 2031)
        XCTAssertEqual(linked.goal, .project(7))
    }

    func testPlanFile() async throws {
        XCTAssertEqual(said { try CashPlanFile(Data("[]".utf8)) }, "That isn’t a cash plan file. Balances go on the Import files page.")
        let f = try CashPlanFile(Data(#"{"cashPlan":{"events":[{"cents":5}],"start":null}}"#.utf8))
        XCTAssertEqual(f.done, "Cash plan loaded, with 1 event.")
        XCTAssertEqual(f.load(replace: true).body, ["cashPlan": ["events": [["cents": 5]], "start": nil], "replace": true])
    }

    func testProjects() async throws {
        let page: ProjectsPage = try Client.decode(Data(#"{"projects":[\#(fence),\#(shed)]}"#.utf8)), p = page.sorted[0]
        XCTAssertEqual(page.sorted.map(\.id), [8, 7])
        XCTAssertEqual(p.progressNote, "1 of 2 done. $100 still to go.")
        XCTAssertEqual(p.uses, ["In the cash plan on May 1, 2030", "Savings target in the cash plan for 2030 and 2031"])
        XCTAssertNil(page.sorted[1].progress)

        var f = ProjectForm(p)
        XCTAssertEqual(f.lines.map(\.cost), ["200.50", "100"])
        f.move(f.lines[1].id, to: 0)
        f.addLine()
        XCTAssertEqual(f.total, 30050)
        XCTAssertEqual(try f.request(), Change(method: "PUT", path: "/cash/projects/8", body: ["name": "Shed", "cents": 0, "done": false, "items": [["name": "Roof", "cents": 10000, "done": false], ["name": "Wood", "cents": 20050, "done": true]]]))
        f.lines[2].cost = "5"
        XCTAssertEqual(said { try f.request() }, "Give every line a name.")
        f.lines[2].name = "Nails"; f.lines[2].cost = "five"
        XCTAssertEqual(said { try f.request() }, "Enter what “Nails” costs in dollars.")
        var new = ProjectForm()
        new.name = "Deck"
        XCTAssertEqual(said { try new.request() }, "Enter the cost in dollars, or break it down.")
        new.cost = "90"
        XCTAssertEqual(try new.request().body, ["name": "Deck", "cents": 9000, "done": false, "items": []])
    }

    func testPastedRows() async {
        var f = ProjectForm()
        f.addLine()
        XCTAssertFalse(f.paste("just words", at: f.lines[0].id))
        XCTAssertTrue(f.paste("Item\tCost\r\nTRUE\tBoards\t\t$1,200\r\nFALSE\tDiscount\t-50.5\r\nTotal\t1149.50\r\n", at: f.lines[0].id))
        XCTAssertEqual(f.lines.map(\.name), ["Boards", "Discount"])
        XCTAssertEqual(f.lines.map(\.cost), ["1200", "-50.50"])
        XCTAssertEqual(f.lines.map(\.done), [true, false])
        // A line with something in it stays, above the new ones.
        XCTAssertTrue(f.paste("Nails\t5", at: f.lines[0].id))
        XCTAssertEqual(f.lines.map(\.name), ["Boards", "Nails", "Discount"])
    }
}
