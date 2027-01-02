import XCTest
@testable import FinanceCore

final class InvestingTests: XCTestCase {
    private func holding(_ more: String = "", key: String = "S:VTI", accounts: String = #"[{"id":3,"name":"Brokerage","quantity":10},{"id":4,"name":"401(k)","quantity":2.5},{"id":3,"name":"Brokerage","quantity":5}]"#) throws -> Holdings.Holding {
        try JSONDecoder().decode(Holdings.Holding.self, from: Data(#"{"key":"\#(key)","symbol":"VTI","name":"Total market","quantity":17.5,"cents":500000,"costCents":400000,"costKnown":true,"price":300,"priceDate":"2026-07-01","accounts":\#(accounts)\#(more)}"#.utf8))
    }

    func testWhereItIsHeld() throws {
        let h = try holding()
        XCTAssertEqual(h.spots, [.init(id: 3, name: "Brokerage", quantity: 15), .init(id: 4, name: "401(k)", quantity: 2.5)])
        XCTAssertEqual(h.priceNote, "price entered by hand")
        XCTAssertNil(try holding(#","quoteSymbol":"VTI""#).priceNote)
        XCTAssertEqual(try holding(#","quoteSymbol":"SPY""#).priceNote, "price of SPY")
        XCTAssertEqual(try holding(#","proxy":{"symbol":"VTI","nav":20,"date":"2026-01-02"}"#).priceNote, "price follows VTI")
        XCTAssertNil(try holding(key: "CASH").priceNote)
    }

    func testEditingAmounts() throws {
        var f = AmountsForm(try holding())
        XCTAssertEqual(f.rows.map(\.text), ["15", "2.5"])
        XCTAssertEqual(f.label(f.rows[0]), "Quantity in Brokerage")
        XCTAssertEqual(AmountsForm(try holding(key: "CASH")).label(f.rows[0]), "Dollars in Brokerage")
        XCTAssertTrue(f.note.contains("clears its gain or loss"))
        XCTAssertNil(try f.request())
        f.rows[0].text = "1,200.5"; f.rows[1].text = "0"
        XCTAssertTrue(f.rows[1].isGone)
        XCTAssertFalse(f.rows[0].isGone)
        XCTAssertEqual(try f.request(), Change(method: "PUT", path: "/holdings", body: ["key": "S:VTI", "accounts": [["id": 3, "quantity": .number(1200.5)], ["id": 4, "quantity": .number(0)]]]))
        f.rows[0].text = "lots"
        XCTAssertThrowsError(try f.request()) { XCTAssertEqual($0.localizedDescription, "Enter the amount in Brokerage as a number, or 0 to remove it.") }
    }

    func testAddingAHolding() throws {
        var f = NewHoldingForm(account: 3)
        XCTAssertFalse(f.canSave)
        f.symbol = "VXUS"; f.quantity = "12"
        XCTAssertTrue(f.canSave)
        XCTAssertEqual(try f.request().body, ["account": 3, "symbol": "VXUS", "name": "", "quantity": .number(12), "price": .null])
        f.price = "$70.25"
        XCTAssertEqual(try f.request().body, ["account": 3, "symbol": "VXUS", "name": "", "quantity": .number(12), "price": .number(70.25)])
        f.price = "-1"
        XCTAssertThrowsError(try f.request()) { XCTAssertEqual($0.localizedDescription, "Enter the price as a number.") }
        f.quantity = "some"
        XCTAssertThrowsError(try f.request()) { XCTAssertEqual($0.localizedDescription, "Enter the quantity as a number.") }
    }

    func testPriceSource() throws {
        var f = PriceForm(try holding(#","quoteSymbol":"VTI""#))
        XCTAssertEqual(f.mode, .ticker)
        XCTAssertEqual(f.tickerLabel, "Ticker")
        XCTAssertEqual(try f.request().body, ["key": "S:VTI", "quoteSymbol": "VTI"])
        f.symbol = " "
        XCTAssertFalse(f.canSave)

        f = PriceForm(try holding(#","proxy":{"symbol":"VTI","nav":20.5,"date":"2026-01-02"}"#))
        XCTAssertEqual(f.mode, .index)
        XCTAssertEqual(f.tickerLabel, "Ticker to follow")
        XCTAssertEqual(f.price, "20.5")
        XCTAssertTrue(f.canSave)
        XCTAssertEqual(try f.request(), Change(method: "PUT", path: "/securities", body: ["key": "S:VTI", "proxy": ["symbol": "VTI", "nav": .number(20.5), "date": "2026-01-02"]]))
        f.price = "0"
        XCTAssertThrowsError(try f.request()) { XCTAssertEqual($0.localizedDescription, "Enter the price as a number above 0.") }

        f = PriceForm(try holding())
        XCTAssertEqual(f.mode, .hand)
        XCTAssertNil(f.note)
        XCTAssertTrue(f.canSave)
        XCTAssertEqual(try f.request().body, ["key": "S:VTI", "quoteSymbol": ""])
        f.price = "31"
        XCTAssertEqual(try f.request().body, ["key": "S:VTI", "quoteSymbol": "", "price": .number(31)])
        XCTAssertEqual(PriceForm.Mode.allCases.map(\.label), ["Look up a ticker", "Follow an index from a known price", "I’ll enter it"])
    }

    func testFailedPrices() throws {
        let q: Holdings.Quotes = try JSONDecoder().decode(Holdings.Quotes.self, from: Data(#"{"enabled":true,"last":{"at":"2026-07-01T10:00:00.000Z","failed":[{"key":"S:ACME","reason":"went from 20.50 to 410.00"}]}}"#.utf8))
        XCTAssertEqual(q.failures(isHidden: false), ["ACME: went from 20.50 to 410.00"])
        XCTAssertEqual(q.failures(isHidden: true), ["ACME: went from ••• to •••"])
        XCTAssertEqual(Holdings.Quotes(enabled: false, last: q.last).failures(isHidden: false), [])
    }
}
