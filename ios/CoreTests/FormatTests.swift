import XCTest
@testable import FinanceCore

final class FormatTests: XCTestCase {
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

    func testAmountsAsTyped() {
        XCTAssertEqual(Money.cents(" 1 234 "), 123_400)
        XCTAssertEqual(Money.cents("1\u{a0}234.50"), 123_450)
        // The minus the app shows can be pasted back.
        XCTAssertEqual(Money.cents("−$50"), -5000)
        XCTAssertEqual(Money.cents(Money.whole(-1_234_00)), -123_400)
        XCTAssertEqual(Money.cents("5."), 500)
        XCTAssertEqual(Money.cents("-.5"), -50)
        XCTAssertEqual(Money.cents("1000000000000"), 100_000_000_000_000)
        XCTAssertNil(Money.cents("1000000000000.01"))
        XCTAssertNil(Money.cents("+5"))
        XCTAssertNil(Money.cents("5-"))
        XCTAssertEqual([Money.typed(5000), Money.typed(0), Money.typed(5)], ["50.00", "0.00", "0.05"])
        XCTAssertEqual(["", "-", "5", "-5"].map(Money.flipped), ["-", "", "-5", "5"])
    }

    func testRounding() {
        XCTAssertEqual([-2_50, -99_999, -1_500_000_00, -999_960_00].map { Money.compact(Double($0)) }, ["−$3", "−$1K", "−$1.5M", "−$1M"])
        XCTAssertEqual(Money.compact(-40), "$0")
        XCTAssertEqual(Money.compact(1_200_000_000_00), "$1.2B")
        XCTAssertEqual([Money.whole(50), Money.whole(-50), Money.whole(150)], ["$1", "−$1", "$2"])
        XCTAssertEqual(Money.exact(nil), "–")
        XCTAssertEqual(Money.price(nil), "–")
        XCTAssertEqual(Money.price(1), "$1.00")
        XCTAssertEqual(Money.price(0.5), "$0.50")
        XCTAssertEqual([percent(0.12345), percent(0.12355, digits: 0), percent(1.5), percent(0)], ["12.3%", "12%", "150.0%", "0.0%"])
        XCTAssertEqual([quantity(5), quantity(0.123456789), quantity(-1234.5)], ["5", "0.12345679", "-1,234.5"])
    }

    func testDaysThatAreOdd() {
        XCTAssertEqual(Day.label("2028-02-29"), "Feb 29, 2028")
        XCTAssertEqual(Day.iso(day("2028-02-29")), "2028-02-29")
        XCTAssertEqual(Day.label("2030-12-30T23:59:59.000Z"), "Dec 30, 2030")
        XCTAssertEqual(Day.iso(day("2030-12-30T23:59:59.000Z")), "2030-12-30")
        XCTAssertEqual(Day.month("2030-03-05"), "March 2030")
        for bad in ["2030-13-01", "2030-00-01", "2030-01", "", "nope"] {
            XCTAssertEqual(Day.label(bad), "–", bad)
            XCTAssertEqual(Day.month(bad), "–", bad)
        }
        XCTAssertEqual(Day.label(nil), "–")
        XCTAssertEqual(Day.month(nil), "–")
        XCTAssertNil(Day.date("2030-01"))
        XCTAssertNil(Day.date(""))
    }

    func testWords() {
        XCTAssertEqual(AppColor.allCases.map(\.label), ["Blue", "Teal", "Green", "Purple", "Pink"])
        XCTAssertEqual(AppColor.allCases.map(\.id), AppColor.allCases)
        XCTAssertEqual(AccountGroup.allCases.map(\.label), ["Investments", "Property", "Cash", "Debts"])
        XCTAssertEqual(AccountGroup.allCases.map(\.id), AccountGroup.allCases)
        XCTAssertEqual([Basis.investments, .net].map(\.label), ["Investments", "Net worth"])
        XCTAssertEqual(Basis.allCases.map(\.id), Basis.allCases)
        XCTAssertEqual([Overview.Measure.net, .assets, .debts].map(\.label), ["Net worth", "Assets", "Debts"])
    }

    func testAnswerThatIsNotUnderstood() {
        XCTAssertThrowsError(try Client.decode(Data(#"{"saved":"two"}"#.utf8)) as CheckinResult) {
            XCTAssertEqual($0 as? Problem, Problem(message: "The app didn’t understand the server’s answer. Check that the server and this app are both up to date."))
        }
    }

    func testWhatIsSent() throws {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        func sent(_ body: some Encodable) throws -> String { String(decoding: try e.encode(body), as: UTF8.self) }
        XCTAssertEqual(try sent(Credentials(password: "made-up")), #"{"password":"made-up"}"#)
        XCTAssertEqual(try sent(NewBalance(cents: -500, date: "2030-01-31")), #"{"cents":-500,"date":"2030-01-31"}"#)
        XCTAssertEqual(try sent(NewCheck(date: "2030-01-31", of: "fund", cents: 7)), #"{"cents":7,"date":"2030-01-31","of":"fund"}"#)
        XCTAssertEqual(try sent(CloseAccount()), #"{"closed":true}"#)
        XCTAssertEqual(try sent(CheckinRequest(balances: [.init(id: 2, cents: -7)], same: [3])), #"{"balances":[{"cents":-7,"id":2}],"same":[3]}"#)
        XCTAssertEqual(try sent(ColorChoice(color: "teal")), #"{"color":"teal"}"#)
    }
}
