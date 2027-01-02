import XCTest
@testable import FinanceCore

final class PrivacyTests: XCTestCase {
    override func setUp() { Privacy.shared.isHidden = false }
    override func tearDown() { Privacy.shared.isHidden = false }

    private func hide() { Privacy.shared.isHidden = true }
    /// No figure follows a dollar sign.
    private func assertHidden(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(text.range(of: #"\$ ?[0-9]"#, options: .regularExpression), text, file: file, line: line)
        XCTAssertTrue(text.contains("$•••"), text, file: file, line: line)
    }

    func testShown() {
        XCTAssertEqual([Money.whole(1_234_00), Money.exact(-5), Money.signed(100_00), Money.price(2), Money.compact(2_500_00), quantity(12.5)],
                       ["$1,234", "−$0.05", "+$100", "$2.00", "$2.5K", "12.5"])
    }

    func testRemembered() {
        hide()
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "hidden"))
        Privacy.shared.isHidden = false
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "hidden"))
    }

    func testEachFormatter() {
        hide()
        XCTAssertEqual([Money.whole(1_234_00), Money.whole(-50_00), Money.whole(-20), Money.whole(0), Money.whole(nil)], ["$•••", "−$•••", "$•••", "$•••", "–"])
        XCTAssertEqual([Money.exact(1_234_05), Money.exact(-1_234_05), Money.exact(nil)], ["$•••", "−$•••", "–"])
        XCTAssertEqual([Money.signed(100_00), Money.signed(-100_00), Money.signed(50), Money.signed(49), Money.signed(0)], ["+$•••", "−$•••", "+$•••", "$•••", "$•••"])
        XCTAssertEqual([Money.price(251.2), Money.price(0.000123), Money.price(nil)], ["$•••", "$•••", "–"])
        XCTAssertEqual([Money.compact(0), Money.compact(-500_000_00)], ["", ""])
        XCTAssertEqual([quantity(6120.114), quantity(0)], ["•••", "•••"])
        XCTAssertEqual(percent(-0.1234), "−12.3%")
    }

    func testAlwaysShownAndTyped() {
        hide()
        XCTAssertEqual([PlanMoney.whole(-50_00), PlanMoney.exact(1_05), PlanMoney.signed(100_00), PlanMoney.price(2), PlanMoney.compact(2_500_00), PlanMoney.quantity(12.5)],
                       ["−$50", "$1.05", "+$100", "$2.00", "$2.5K", "12.5"])
        // These fill and read text boxes.
        XCTAssertEqual(Money.typed(-123405), "-1234.05")
        XCTAssertEqual(Money.flipped("5"), "-5")
        XCTAssertEqual(Money.cents("$1,234.56"), 123456)
    }

    func testSentences() throws {
        hide()
        for atTarget in [500_00, 2_000_00] {
            let r = try XCTUnwrap(retirement(goal: 1_000_00, atTarget: atTarget).result)
            assertHidden(r.verdict)
            assertHidden(r.spoken(rate: "7%"))
        }
        for now in [50_00, 150_00] { assertHidden(try track(expected: 100_00).verdict(now: now)) }
        assertHidden(try overview(goals: [goal(cents: 1_000_00, current: 250_00)]).goals[0].note)
        assertHidden(try holdings(unlisted: 300_00).unlistedNote ?? "")
        let line = try holdings([holding(quantity: 12.5, cents: 900_00, costCents: 1_000_00, costKnown: true, price: 72)]).holdings[0].line(share: 0.5)
        assertHidden(line)
        XCTAssertEqual(line, "50.0% · ••• × $••• · loss $•••")
        assertHidden(try XCTUnwrap(Ring([.init(key: "a", label: "Card", cents: -40_00)]).belowNote))
        for cents in [1_234_00, -1_234_00] {
            let c: Overview.Change = try decode(change(period: "1m", cents: cents, pct: 0.1))
            assertHidden(try XCTUnwrap(c.amount))
            let words = c.words(name: "Assets", owed: false)
            assertHidden(try XCTUnwrap(words.amount))
            assertHidden(words.spoken)
        }
        assertHidden(CheckinResult(saved: 2, before: 100_00, net: 900_00).netNote)
        assertHidden(CheckinResult(saved: 1, before: 900_00, net: -100_00).netNote)
        assertHidden([DayAmount(date: day("2030-01-01"), cents: 100_00), DayAmount(date: day("2030-02-01"), cents: 200_00)].spoken("Balance"))
        XCTAssertEqual(CheckinDraft.Note.bad(-5_00).text, "−$•••")
    }

    func testCashPlanStaysShown() throws {
        let rows = [row("initial", "2030-01-01", cents: 0, balance: 500_00),
                    row("vest", "2030-02-01", cents: 100_00, balance: 600_00, ["shares": 12.5, "keep": 0.6, "price": 20]),
                    row("vest", "2030-03-01", cents: 0, balance: 600_00, ["shares": 3, "keep": 0.6]),
                    row("loan", "2030-04-01", cents: 0, balance: 600_00, ["planned": 900_00, "loan": 800_00]),
                    row("check", "2030-05-01", cents: 0, balance: 600_00, ["planned": 700_00]),
                    row("payment", "2030-06-01", cents: -50_00, balance: 550_00, ["interest": 10_00, "paysOff": true])]
        let page = try cashPage(cushion: 1_000_00, loan: "Loan", years: [
            year(rows: rows, end: 550_00, low: 500_00, under: ["count": 2, "first": "2030-04-01", "today": true], target: ["name": "Roof", "cents": 900_00], loanStart: 900_00, loanEnd: 800_00),
        ])
        let y = page.years[0]
        func words() -> [String] {
            y.rows.compactMap(\.note) + page.notes(y).map(\.text) + [page.loanLine(y)?.amount ?? "", y.spoken, CheckForm(year: y, now: day("2030-06-15")).footer]
        }
        let shown = words()
        XCTAssertTrue(shown.contains("12.5 shares × $20.00 × 60%"), "\(shown)")
        hide()
        XCTAssertEqual(words(), shown)
        XCTAssertFalse(shown.joined().contains("•"))
    }
}
