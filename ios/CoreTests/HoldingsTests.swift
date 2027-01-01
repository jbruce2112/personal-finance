import XCTest
@testable import FinanceCore

final class HoldingsTests: XCTestCase {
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

    func testUnlistedNote() throws {
        XCTAssertEqual(try holdings(unlisted: 300_00).unlistedNote, "Includes $300 in accounts that only have a total balance.")
        XCTAssertNil(try holdings().unlistedNote)
    }

    func testPriceFooter() throws {
        let time: (Date) -> String = { "<\(Int($0.timeIntervalSince1970))>" }
        XCTAssertEqual(try holdings(at: "1970-01-02T00:00:00.000Z").quotes.note(time: time), "Updated <86400>.")
        XCTAssertEqual(try holdings(at: "1970-01-02T00:00:00.000Z", failed: ["T:ACME", "C:BTC"]).quotes.note(time: time), "Updated <86400>. No new price for ACME, BTC.")
        // A time that can't be read shows as its day.
        XCTAssertEqual(try holdings(at: "2030-03-05").quotes.note(time: time), "Updated Mar 5, 2030.")
        XCTAssertEqual(try holdings(at: "soon").quotes.note(time: time), "Updated –.")
        XCTAssertNil(try holdings(enabled: false, at: "2030-03-05").quotes.note(time: time))
        XCTAssertNil(try holdings().quotes.note(time: time))
        // The phone's own wording, whatever its zone.
        let own = try XCTUnwrap(try holdings(at: "2030-03-05T12:00:00.000Z").quotes.note())
        XCTAssertEqual(own, "Updated \(Date(timeIntervalSince1970: 1_898_942_400).formatted(date: .abbreviated, time: .shortened)).")
    }

    func testHoldingRow() throws {
        let h = try holdings([
            holding(quantity: 10, cents: 750, costCents: 500_00, costKnown: true, price: 2.5, accounts: ["Broker", "Plan"]),
            holding(key: "CASH", symbol: "", name: "Cash", cents: 250),
            holding(key: "N:Trust", symbol: "", name: "Trust", cents: 0, costCents: 100, costKnown: false),
            holding(symbol: "BBB", name: "", cents: 900_00, costCents: 500_00, costKnown: true),
        ])
        XCTAssertEqual(h.holdings.map(\.title), ["AAA", "Cash", "Trust", "BBB"])
        XCTAssertEqual(h.holdings.map(\.subtitle), ["A fund", nil, nil, nil])
        XCTAssertEqual(h.holdings[0].line(share: 0.75), "75.0% · 10 × $2.50 · loss $493")
        XCTAssertEqual(h.holdings[1].line(share: 0.25), "25.0%")
        XCTAssertEqual(h.holdings[2].line(share: 0), "0.0% · 1 × –")
        XCTAssertEqual(h.holdings[3].line(share: 1), "100.0% · 1 × – · gain $400")
        XCTAssertEqual(h.holdings[0].owners, "Broker, Plan")
        XCTAssertNil(h.holdings[2].gain)
    }

    func testShareOfAll() throws {
        let h = try holdings([holding(cents: 300)], unlisted: 100)
        XCTAssertEqual(h.share(h.holdings[0]), 0.75)
        let none = try holdings([holding(cents: 0)])
        XCTAssertEqual(none.share(none.holdings[0]), 0)
    }

    private func ring(_ cents: [Int]) -> Ring { Ring(cents.enumerated().map { .init(key: "\($0.offset)", label: "H\($0.offset)", cents: $0.element) }) }

    func testRingWords() {
        XCTAssertEqual(ring([5, -100_00, -2_00]).belowNote, "Leaves out H1 (−$100), H2 (−$2), because a share can’t be below zero.")
        XCTAssertNil(ring([5, 0]).belowNote)
        let r = ring([300_00, 100_00])
        XCTAssertEqual(r.middle(nil).label, "Total")
        XCTAssertEqual(r.middle(nil).cents, 400_00)
        XCTAssertNil(r.middle(nil).share)
        let picked = r.middle(r.slices[1])
        XCTAssertEqual([picked.label, Money.whole(picked.cents), picked.share], ["H1", "$100", "25.0%"])
    }

    func testRingPickingAndGaps() {
        XCTAssertEqual(Ring.pick("a", from: nil), "a")
        XCTAssertEqual(Ring.pick("b", from: "a"), "b")
        XCTAssertNil(Ring.pick("a", from: "a"))
        XCTAssertNil(Ring.pick(nil, from: "a"))
        XCTAssertNil(Ring.pick(nil, from: nil))
        let r = ring([999, 1])
        XCTAssertEqual(r.gap(r.slices[0]), 1)
        XCTAssertEqual(r.gap(r.slices[1]), 0.12, accuracy: 1e-9)
        let one = ring([5])
        XCTAssertEqual(one.gap(one.slices[0]), 0)
        XCTAssertFalse(one.isWorthDrawing)
        XCTAssertFalse(ring([]).isWorthDrawing)
        XCTAssertTrue(r.isWorthDrawing)
        // Nothing to share out.
        XCTAssertEqual(ring([]).share(.init(key: "x", label: "x", cents: 0, color: nil)), 0)
    }

    func testMoreSlicesThanTen() {
        let r = ring(Array((1...15).reversed()))
        XCTAssertEqual(r.slices.count, 11)
        XCTAssertEqual(r.slices.map(\.color), [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, nil])
        XCTAssertEqual(r.slices.last?.label, "Other (5)")
        XCTAssertEqual(r.slices.reduce(0) { $0 + $1.cents }, r.total)
    }
}
