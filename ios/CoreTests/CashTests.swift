import XCTest
@testable import FinanceCore

final class CashTests: XCTestCase {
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

    private func only(_ page: CashPage) -> CashPage.Year { page.years[0] }

    func testChartPoints() throws {
        let y = only(try cashPage(years: [year(rows: [row("initial", "2030-01-01", balance: 100), row("amount", "2030-02-01", balance: 70)], end: 55)]))
        XCTAssertEqual(y.balances.map { Day.iso($0.date) }, ["2030-01-01", "2030-02-01", "2030-12-31"])
        XCTAssertEqual(y.balances.map(\.cents), [100, 70, 55])
    }

    func testHeadline() throws {
        func headline(_ name: String, ahead: Bool = false) throws -> CashPage.Year.Headline {
            let low: JSON = ["date": "2030-04-01", "cents": 200_00, "name": name]
            return only(try cashPage(years: [year(low: 100_00, lowName: name, ahead: ahead ? low : nil)])).headline(picked: nil)
        }
        XCTAssertEqual(try headline("Taxes"), .init(title: "Lowest point in 2030", cents: 100_00, note: "Feb 1, 2030, after Taxes"))
        XCTAssertEqual(try headline("Taxes", ahead: true), .init(title: "Lowest point left in 2030", cents: 200_00, note: "Apr 1, 2030, after Taxes"))
        XCTAssertEqual(try headline("Starting balance").note, "Feb 1, 2030, at the start")
        XCTAssertEqual(try headline("Initial").note, "Feb 1, 2030, at the start")
        XCTAssertEqual(try headline("").note, "Feb 1, 2030")
    }

    func testHeadlineForAPickedDay() throws {
        let y = only(try cashPage(years: [year(rows: [row("initial", "2030-01-05", name: "Initial", balance: 100), row("amount", "2030-02-01", name: "Rent", balance: 70)])]))
        XCTAssertEqual(y.headline(picked: day("2030-03-10")), .init(title: "Fund on Mar 10, 2030", cents: 70, note: "After Rent"))
        XCTAssertEqual(y.headline(picked: day("2030-02-01")).cents, 70)
        XCTAssertEqual(y.headline(picked: day("2030-01-31")), .init(title: "Fund on Jan 31, 2030", cents: 100, note: "After Initial"))
        // Before the first row there's only that row, and its day.
        XCTAssertEqual(y.headline(picked: day("2030-01-01")), .init(title: "Fund on Jan 5, 2030", cents: 100, note: "After Initial"))
    }

    func testYearWords() throws {
        let y = only(try cashPage(years: [year(low: 1234_00, lowDate: "2030-07-04")]))
        XCTAssertEqual(y.spoken, "Running balance in 2030, lowest $1,234 on Jul 4, 2030")
        XCTAssertEqual(y.planTitle, "2030 plan")
        XCTAssertEqual(y.rowsFooter, "The smaller figure is what’s left in Fund after each event.")
    }

    private func notes(cushion: Int = 0, today: String = "2030-03-15", loan: String? = nil, payoff: String? = nil, ahead: Bool = false, under: Bool = false, target: Int? = nil, end: Int = 500_00) throws -> [CashPage.Note] {
        let y = year(end: end, ahead: ahead ? ["date": "2030-04-01", "cents": 1, "name": "x"] : nil, under: under ? ["count": 2, "first": "2030-04-01"] : nil,
                     target: target.map { ["name": "Deck", "cents": $0] })
        let d = try cashPage(today: today, cushion: cushion, loan: loan, payoff: payoff, years: [y])
        return d.notes(d.years[0])
    }

    func testCushionNotes() throws {
        XCTAssertEqual(try notes(), [])
        XCTAssertEqual(try notes(under: true), [])
        XCTAssertEqual(try notes(cushion: 100_00), [.init(kind: .good, text: "Stays above your $100 cushion all year.")])
        XCTAssertEqual(try notes(cushion: 100_00, ahead: true), [.init(kind: .good, text: "Stays above your $100 cushion for the rest of the year.")])
        XCTAssertEqual(try notes(cushion: 100_00, under: true), [.init(kind: .bad, text: "Below your $100 cushion after 2 events, first on Apr 1, 2030.")])
        // A year that's over has nothing to warn of, and one to come does.
        XCTAssertEqual(try notes(cushion: 100_00, today: "2031-01-01", under: true), [])
        XCTAssertEqual(try notes(cushion: 100_00, today: "2029-12-31").count, 1)
    }

    func testTargetNotes() throws {
        XCTAssertEqual(try notes(target: 800_00), [.init(kind: .target, text: "Deck costs $800, which is $300 more than 2030 ends with.")])
        XCTAssertEqual(try notes(target: 200_00), [.init(kind: .target, text: "2030 ends with enough for Deck, with $300 to spare.")])
        XCTAssertEqual(try notes(target: 500_00), [.init(kind: .target, text: "2030 ends with enough for Deck, with $0 to spare.")])
    }

    func testPayoffNoteAndOrder() throws {
        XCTAssertEqual(try notes(loan: "Boat loan", payoff: "2030-09-01"), [.init(kind: .good, text: "Boat loan is paid off on Sep 1, 2030.")])
        XCTAssertEqual(try notes(loan: "Boat loan", payoff: "2031-09-01"), [])
        XCTAssertEqual(try notes(payoff: "2030-09-01"), [])
        XCTAssertEqual(try notes(loan: "Boat loan"), [])
        XCTAssertEqual(try notes(cushion: 100_00, loan: "Boat loan", payoff: "2030-09-01", under: true, target: 1).map(\.kind), [.bad, .target, .good])
    }

    func testLoanLine() throws {
        func line(_ loan: String?, start: Int?, end: Int?) throws -> CashPage.Line? {
            let d = try cashPage(loan: loan, years: [year(loanStart: start, loanEnd: end)])
            return d.loanLine(d.years[0])
        }
        XCTAssertEqual(try line("Boat loan", start: 900_00, end: 400_00), .init(title: "Boat loan at the end", amount: "$400"))
        XCTAssertEqual(try line("Boat loan", start: 900_00, end: 0), .init(title: "Boat loan at the end", amount: "Paid off"))
        XCTAssertNil(try line("Boat loan", start: 0, end: 0))
        XCTAssertNil(try line("Boat loan", start: nil, end: nil))
        XCTAssertNil(try line(nil, start: 900_00, end: 400_00))
    }

    func testWhatIsOffered() throws {
        func offer(_ today: String, fund: JSON? = nil) throws -> CashPage.Offer? {
            let d = try cashPage(today: today, fund: fund, years: [year()])
            return d.offer(d.years[0])
        }
        XCTAssertEqual(try offer("2030-01-01"), .compare)
        XCTAssertEqual(try offer("2031-06-01"), .compare)
        XCTAssertNil(try offer("2029-12-31"))
        XCTAssertEqual(try offer("2029-12-31", fund: ["label": "Savings", "asOf": "2029-12-01"]), .update("The plan follows Savings, last updated Dec 1, 2029"))
    }

    func testRows() throws {
        func one(_ kind: String, cents: Int = -5, _ more: JSON = [:]) throws -> CashPage.Row { try decode(row(kind, cents: cents, more)) }
        XCTAssertEqual(try ["initial", "check", "loan"].map { try one($0).symbol }, [nil, nil, nil])
        XCTAssertEqual(try ["scheduled", "payment", "extra", "project"].map { try one($0).symbol }, ["creditcard", "creditcard", "creditcard", "house"])
        XCTAssertEqual(try ["amount", "move", "vest"].map { try one($0).symbol }, ["minus", "minus", "minus"])
        XCTAssertEqual(try one("amount", cents: 5).symbol, "plus")
        let rows = try [one("amount", cents: 5), one("amount"), one("amount", cents: 0), one("check", cents: 5), one("check")]
        XCTAssertEqual(rows.map(\.isIn), [true, false, false, false, false])
        XCTAssertEqual(rows.map(\.isOut), [false, true, false, false, false])
        XCTAssertEqual(try ["initial", "loan", "check", "amount"].map { try one($0).hasAmount }, [false, false, true, true])

        XCTAssertEqual(try one("vest", ["shares": 20, "keep": 0.65, "price": 251.2]).note, "20 shares × $251.20 × 65%")
        XCTAssertEqual(try one("vest", ["shares": 20, "keep": 0.65]).note, "20 shares, no price yet")
        XCTAssertEqual(try one("scheduled", ["interest": 500_00]).note, "$500 interest")
        XCTAssertEqual(try one("scheduled", ["paysOff": true]).note, "pays off the loan")
        XCTAssertEqual(try one("scheduled", ["interest": 500_00, "paysOff": false]).note, "$500 interest")
        XCTAssertEqual(try one("extra", ["notNeeded": true]).note, "The loan is already paid off")
        XCTAssertEqual(try one("check", ["planned": 700_00]).note, "Plan said $700")
        XCTAssertEqual(try one("loan", ["planned": 900_00, "loan": 700_00]).note, "Plan said $900, really $700")
        XCTAssertEqual(try one("loan").note, "Plan said –")
        XCTAssertNil(try one("amount").note)
        XCTAssertEqual(try one("amount").subtitle, "Feb 1, 2030")
        XCTAssertEqual(try one("check", ["planned": 700_00]).subtitle, "Feb 1, 2030 · Plan said $700")
    }

    func testLowAndPlanned() throws {
        let d = try cashPage(cushion: 100, years: [year(rows: [row("initial", "2030-01-05", balance: 100, ["loan": 900]), row("scheduled", "2030-02-01", balance: 99, ["loan": 800])])])
        XCTAssertEqual(d.years[0].rows.map { d.isLow($0) }, [false, true])
        XCTAssertEqual(d.years[0].planned(on: "2030-03-01", loan: false), 99)
        XCTAssertEqual(d.years[0].planned(on: "2030-01-31", loan: true), 900)
        XCTAssertNil(d.years[0].planned(on: "2030-01-04", loan: false))
        XCTAssertNil(d.years[0].planned(on: "2030-01-04", loan: true))
    }

    private func form(now: String, first: String = "2030-01-01") throws -> CheckForm {
        CheckForm(year: only(try cashPage(years: [year(rows: [row("initial", first, balance: 1000_00)])])), now: day(now))
    }

    func testDaysABalanceCanBeFor() throws {
        func days(_ f: CheckForm) -> [String] { [f.days.lowerBound, f.days.upperBound, f.date].map(Day.iso) }
        XCTAssertEqual(days(try form(now: "2030-03-15")), ["2030-01-01", "2030-03-15", "2030-03-15"])
        XCTAssertEqual(days(try form(now: "2031-02-01")), ["2030-01-01", "2030-12-31", "2030-12-31"])
        XCTAssertEqual(days(try form(now: "2030-01-01")), ["2030-01-01", "2030-01-01", "2030-01-01"])
        // A plan that starts after today offers its first day.
        XCTAssertEqual(days(try form(now: "2030-01-01", first: "2030-02-01")), ["2030-02-01", "2030-02-01", "2030-02-01"])
    }

    func testEnteringABalance() throws {
        var f = try form(now: "2030-03-15")
        XCTAssertEqual(f.footer, "The plan says $1,000. After you save, it continues from your figure.")
        XCTAssertFalse(f.canSave)
        f.text = "1,234.50"
        XCTAssertTrue(f.canSave)
        XCTAssertEqual(try f.request(), NewCheck(date: "2030-03-15", of: "fund", cents: 123_450))
        f.flip()
        XCTAssertEqual(try f.request().cents, -123_450)
        f.flip()
        XCTAssertEqual(f.text, "1,234.50")
        f.text = "-"
        XCTAssertThrowsError(try f.request()) { XCTAssertEqual($0 as? Problem, Problem(message: "Enter the balance as a number.")) }
        var early = try form(now: "2030-03-15", first: "2030-02-01")
        early.date = day("2030-01-01")
        XCTAssertEqual(early.footer, "The plan says –. After you save, it continues from your figure.")
    }
}
