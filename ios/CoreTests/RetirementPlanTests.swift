import XCTest
@testable import FinanceCore

final class RetirementPlanTests: XCTestCase {
    private let input = #"{"age":60,"spend":[{"name":"House loan payment","cents":190000,"loan":true},{"name":"Food","cents":300000}],"costs":[{"name":"Roof","cents":2000000}],"payoff":false,"owed":null,"saving":3000000,"growth":0.07,"tax":0.15,"withdrawal":0.04,"inflation":0.03,"pay":{"goal":0.15,"salary":10000000,"bonus":0.1,"plan":0.1,"planBonus":0,"hsa":0,"ira":0,"other":0}}"#
    private func desk(input: String? = nil, years: Double = 0, have: Int = 0, plan: Int = 1_000_000, saved: Int = 1_000_000, goal: Int = 200_000_000, track: String = "null") throws -> RetirementDesk {
        try Client.decode(Data(#"{"input":\#(input ?? self.input),"started":true,"birthYear":1986,"investments":30000000,"open":10000000,"mortgage":25000000,"limits":{"year":2027,"plan":2550000,"ira":750000,"hsaSelf":450000,"hsaFamily":900000},"track":\#(track),"result":{"age":40,"target":60,"need":{"annual":5880000,"gross":6917647,"pot":172941176,"costs":2000000,"owed":0,"goal":\#(goal)},"atTarget":100,"surplus":-5,"goalAge":null,"progress":0.1,"points":[],"rates":[],"bridge":{"years":\#(years),"need":5000000,"have":\#(have)},"pay":{"income":11000000,"goal":1650000,"planPay":1,"planBonus":1,"plan":\#(plan),"saved":\#(saved),"share":0.09}}}"#.utf8))
    }

    func testFiguresSurviveTheTrip() throws {
        var i: RetirementInput = try Client.decode(Data(input.utf8))
        let sent = try JSONDecoder().decode([String: JSONValue].self, from: try JSONEncoder().encode(RetirementChange.save(i)))
        guard case .object(let o)? = sent["input"] else { return XCTFail() }
        // Said, because the server needs it.
        XCTAssertEqual(o["owed"], .null)
        XCTAssertEqual(try Client.decode(try JSONEncoder().encode(i)) as RetirementInput, i)
        XCTAssertEqual(i.monthly, 490_000)
        XCTAssertEqual(i.oneTime(mortgage: 25_000_000), 2_000_000)
        i.payoff = true
        XCTAssertEqual(i.monthly, 300_000)
        XCTAssertEqual(i.oneTime(mortgage: 25_000_000), 27_000_000)
        i.owed = 1_000_000
        XCTAssertEqual(i.oneTime(mortgage: 25_000_000), 3_000_000)
        XCTAssertTrue(i.hasLoan)
        XCTAssertEqual([i.ageNote(now: 40), i.ageNote(now: 59), i.ageNote(now: 60)], ["20 years from now", "1 year from now", "Now"])
        XCTAssertEqual(i.owedNote(mortgage: 1), "Blank uses today’s mortgage balance.")
        XCTAssertEqual(i.owedNote(mortgage: 0), "You have no mortgage account to read this from.")
    }

    func testDraft() throws {
        let saved: RetirementInput = try Client.decode(Data(input.utf8))
        var d = RetirementDraft(), changed = saved
        XCTAssertFalse(d.isChanged(from: saved))
        changed.age = 62
        d.set(changed, over: saved)
        XCTAssertTrue(d.isChanged(from: saved))
        XCTAssertEqual(d.input(over: saved).age, 62)
        // Saved elsewhere since, so what was typed would undo that.
        var other = saved
        other.growth = 0.05
        XCTAssertEqual(d.input(over: other), other)
        d.set(saved, over: saved)
        XCTAssertEqual(d, RetirementDraft())
    }

    func testWords() throws {
        let d = try desk(), l = d.look
        XCTAssertEqual(l.goalNote(d.input), "$58,800 a year is $69,176 before tax. At 4% withdrawn a year, that takes $1,729,412, and one-time costs make it $2,000,000.")
        XCTAssertEqual(l.bridgeNote, "You’d be past 59½ at your target age, so your retirement accounts are open to you without a penalty.")
        XCTAssertEqual(try desk(years: 4.5, have: 1_000_000).look.bridgeNote, "Retiring at 60 leaves 4.5 years before a 401k opens without a penalty. That takes about $50,000, with your one-time costs. If today’s split holds, your other investments would have about $10,000 by then, so you’d be $40,000 short.")
        XCTAssertTrue(try XCTUnwrap(try desk(years: 4.5, have: 9_000_000).look.bridgeNote).hasSuffix("so it’s covered."))
        XCTAssertEqual(l.split.map(\.cents), [10_000_000, 20_000_000])
        XCTAssertEqual(l.savedNote, "Total saved: $10,000, 9.0% of your gross income. That’s $6,500 short of your goal of $16,500.")
        XCTAssertEqual(l.limitsNote, "401k total: $10,000. 2027 limits: $25,500 for a 401k, $7,500 for an IRA, and $4,500 for an HSA or $9,000 for a family.")
        XCTAssertTrue(try XCTUnwrap(try desk(plan: 2_650_000).look.limitsNote).contains("$26,500, which is $1,000 over the limit."))
        XCTAssertEqual(l.savingFromPay(d.input), 1_000_000)
        XCTAssertNil(try desk(saved: 3_000_000).look.savingFromPay(d.input))
        XCTAssertEqual([rateLabel(0.0325), rateLabel(0.155), rateLabel(0.1)], ["3.25%", "15.5%", "10%"])
        let t = try desk(track: #"{"date":"2026-01-02","age":60,"growth":0.07,"saving":3000000,"inflation":0.03,"expected":1,"newAccounts":2,"history":[],"ahead":[]}"#).look
        XCTAssertEqual(t.track?.basis(try XCTUnwrap(t.terms)), "From Jan 2, 2026, with $30,000 saved a year and 7% growth. This part is in actual dollars, so what’s expected includes 3% inflation.")
        XCTAssertEqual(t.track?.newAccountsNote, "2 investment accounts were added since then, which changes the comparison. Start again to include them.")
    }

    func testReadingTheCharts() throws {
        let r = try XCTUnwrap(try retirement(points: [ageAmount(40, 100), ageAmount(41, 200)]).result)
        XCTAssertEqual(r.reading(40.6)?.cents, 200)
        let t = try track(history: [["date": "2030-01-15", "cents": 500, "expected": 400]], ahead: [["date": "2031-01-15", "cents": 900]])
        XCTAssertEqual(t.reading(try XCTUnwrap(Day.date("2030-02-01")))?.lines, ["Jan 15, 2030", "Your investments $5", "Expected $4"])
        XCTAssertEqual(t.reading(try XCTUnwrap(Day.date("2031-02-01")))?.lines, ["Jan 15, 2031", "Expected $9"])
        XCTAssertNil(try track().reading(.now))
    }

    func testWhatItSends() throws {
        let now = try XCTUnwrap(Day.date("2026-07-01"))
        XCTAssertEqual(RetirementChange.track(true), Change(method: "PUT", path: "/retirement/track", body: ["on": true]))
        XCTAssertEqual(try RetirementChange.birthYear(" 1985", now: now).body, ["birthYear": 1985])
        XCTAssertEqual(try RetirementChange.birthYear("", now: now).body, ["birthYear": .null])
        for bad in ["1899", "2027", "soon"] { XCTAssertThrowsError(try RetirementChange.birthYear(bad, now: now)) { XCTAssertEqual($0.localizedDescription, "Enter a year from 1900 to 2026.") } }
        XCTAssertEqual(try RetirementChange.file(Data(#"{"retirement":{"age":60}}"#.utf8)).body, ["input": ["age": 60]])
        for bad in ["{}", "nope", #"{"retirement":1}"#] { XCTAssertThrowsError(try RetirementChange.file(Data(bad.utf8))) { XCTAssertEqual($0.localizedDescription, "That isn’t a retirement file.") } }
    }

    func testNumberBoxes() {
        let money = NumberBox.dollars(), rate = NumberBox.percent(0, 95), age = NumberBox.count(18, 100)
        XCTAssertEqual(money.read("$1,900.5"), .value(190_050))
        XCTAssertEqual(money.read("-1"), .bad)
        XCTAssertEqual(money.read(""), .bad)
        XCTAssertEqual(NumberBox.dollars(blank: true).read(" "), .empty)
        XCTAssertEqual(rate.read("7.25%"), .value(0.0725))
        XCTAssertEqual(rate.read("96"), .bad)
        XCTAssertEqual(age.read("60"), .value(60))
        XCTAssertEqual(age.read("60.5"), .bad)
        XCTAssertEqual([money.text(190_050), rate.text(0.07), age.text(60), money.text(nil)], ["1900.5", "7", "60", ""])
        XCTAssertEqual([money.shown(190_050), money.shown(190_000), rate.shown(0.0725), money.shown(nil)], ["$1,900.50", "$1,900", "7.25", ""])
    }

    func testFilesFromTheServer() throws {
        let now = try XCTUnwrap(Day.date("2026-07-01"))
        XCTAssertEqual([ServerFile.backup, .copy("finance-2026-06-30.db"), .retirement, .cashPlan, .oldPlans].map { "\($0.path) \($0.name(today: now))" }, [
            "/backup personal-finance-2026-07-01.db", "/backups/finance-2026-06-30.db finance-2026-06-30.db", "/retirement/export retirement-2026-07-01.json", "/cash/export cash-plan-2026-07-01.json", "/plans/export plans-2026-07-01.json",
        ])
        let b: Backups = try Client.decode(Data(#"{"failed":false,"copies":[{"name":"a","date":"2026-07-01","kind":"daily","bytes":400},{"name":"b","date":"2026-06-30","kind":"upgrade","bytes":2340000}]}"#.utf8))
        XCTAssertEqual(b.title, "Saved copies (2), latest Jul 1, 2026")
        XCTAssertEqual(b.copies.map(\.note), ["Daily · 1 KB", "Before an upgrade · 2.3 MB"])
        func plans(_ n: Int) -> String? { ServerSettings(quotes: false, birthYear: nil, plans: n).plansNote }
        XCTAssertEqual([plans(0), plans(1), plans(3)], [nil, "The Plan page is gone, but your saved plan is still in the database.", "The Plan page is gone, but your 3 saved plans are still in the database."])
    }
}

final class RetirementTrialTests: XCTestCase {
    func testOnlyARefusalOfTheseFiguresStopsASave() throws {
        let a = RetirementInput(age: 65, spend: [], costs: [], payoff: false, owed: nil, saving: 0, growth: 0.07, tax: 0.15, withdrawal: 0.04, inflation: 0.03, pay: .init(goal: 0, salary: 0, bonus: 0, plan: 0, planBonus: 0, hsa: 0, ira: 0, other: 0))
        var b = a
        b.age = 66
        var trial = RetirementTrial()
        XCTAssertTrue(trial.failed(Problem(kind: .offline, message: "Away."), for: a))
        XCTAssertEqual(trial.message(for: a), "Away.")
        XCTAssertFalse(trial.refuses(a))
        XCTAssertFalse(trial.failed(Problem(message: "Broke."), for: a))
        XCTAssertFalse(trial.refuses(a))
        XCTAssertFalse(trial.failed(Problem(message: "No.", refused: true), for: a))
        XCTAssertTrue(trial.refuses(a))
        XCTAssertFalse(trial.refuses(b))
        XCTAssertNil(trial.message(for: b))
    }
}
