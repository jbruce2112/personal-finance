import XCTest
@testable import FinanceCore

final class ChangesTests: XCTestCase {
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

    private func changes(_ ids: [String], earlier: Bool = true, parts: [JSON] = []) throws -> Changes {
        try decode(["earlier": earlier, "periods": ids.map { period($0, parts: parts) }])
    }
    private func part(_ id: String, _ cents: Int) -> JSON { ["id": id, "cents": cents, "items": []] }

    func testPaging() throws {
        var paging = ChangesPaging()
        XCTAssertEqual(paging.path, "/changes?by=month")
        XCTAssertEqual(paging.pickerTitle, "Month")
        XCTAssertFalse(paging.canGoLater)
        let newest = try changes(["2030-01", "2030-02"]), older = try changes(["2029-11", "2029-12"])
        paging.picked = "2030-01"
        paging.earlier(than: newest)
        XCTAssertEqual(paging.path, "/changes?by=month&before=2030-01")
        XCTAssertNil(paging.picked)
        paging.earlier(than: older)
        XCTAssertEqual(paging.path, "/changes?by=month&before=2029-11")
        XCTAssertTrue(paging.canGoLater)
        paging.picked = "2029-10"
        paging.later()
        XCTAssertEqual(paging.path, "/changes?by=month&before=2030-01")
        XCTAssertNil(paging.picked)
        paging.later()
        XCTAssertEqual(paging.path, "/changes?by=month")
        paging.later()
        XCTAssertEqual(paging.path, "/changes?by=month")
        paging.earlier(than: try changes([]))
        XCTAssertEqual(paging.before, [])
    }

    func testChangingTheGroupingStartsAgain() throws {
        var paging = ChangesPaging()
        paging.earlier(than: try changes(["2030-01"]))
        paging.picked = "2029-12"
        paging.by = "year"
        XCTAssertEqual(paging.path, "/changes?by=year")
        XCTAssertNil(paging.picked)
        XCTAssertEqual(paging.pickerTitle, "Year")
    }

    func testWhichButtonsShow() throws {
        var paging = ChangesPaging()
        let only = try changes(["2030"], earlier: false), more = try changes(["2030"])
        XCTAssertFalse(paging.showsButtons(only))
        XCTAssertTrue(paging.showsButtons(more))
        // At the oldest page there's still the way back.
        paging.earlier(than: more)
        XCTAssertTrue(paging.showsButtons(only))
    }

    func testTitlesAndAxis() throws {
        let p: Period = try decode(period("2030-03", to: "2030-03-15"))
        XCTAssertEqual(p.title(today: "2030-03-15"), "March 2030 so far")
        XCTAssertEqual(p.title(today: "2030-03-16"), "March 2030")
        XCTAssertEqual((try decode(period("2030", to: "2030-03-15")) as Period).title(today: "2030-03-15"), "2030 so far")
        XCTAssertEqual([Period.short("2030-03"), Period.short("2030")], ["Mar", "2030"])
        func named(_ n: Int) throws -> [Int] {
            let periods = try changes((1...n).map { "\($0)" }).periods
            return periods.indices.filter { periods.namesAxis(at: $0) }
        }
        XCTAssertEqual(try named(6), [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(try named(12), [2, 5, 8, 11])
        XCTAssertEqual(try named(7), [0, 3, 6])
    }

    func testLegend() throws {
        let c = try changes(["2030-01", "2030-02"], parts: [part("later", 1), part("tracked", 5), part("market", 2), part("added", -3), part("debt", 0)])
        XCTAssertEqual(c.periods.legend.map(\.series), ["Money added", "Market moves", "Other"])
        XCTAssertEqual(try changes(["2030-01"], parts: [part("unknown", 1), part("debt", 1)]).periods.legend.map(\.series), ["Debt paid off", "Gain or deposit"])
        XCTAssertTrue(c.hasChart)
        XCTAssertFalse(try changes(["2030-01"], parts: [part("tracked", 5), part("market", 0)]).hasChart)
        XCTAssertEqual(try changes([]).periods.legend.count, 0)
    }

    func testEveryPartsWords() throws {
        func words(_ id: String, _ cents: Int) throws -> [String] {
            let p: Period.Part = try decode(part(id, cents))
            return [p.label, p.series, p.meaning(on: .phone)]
        }
        let added = "Cash that came in, less what went out, and investments you bought, less what you sold."
        XCTAssertEqual(try words("added", 1), ["Money added", "Money added", added])
        XCTAssertEqual(try words("added", -1), ["Money spent or taken out", "Money added", added])
        let debt = "How much less you owe. The payments came out of your cash, so they lower the money added."
        XCTAssertEqual(try words("debt", 1), ["Debt paid off", "Debt paid off", debt])
        XCTAssertEqual(try words("debt", -1), ["New debt", "Debt paid off", debt])
        let market = "Price changes of what you hold, and house prices for a home that follows them."
        XCTAssertEqual(try words("market", 1), ["Market moves", "Market moves", market])
        XCTAssertEqual(try words("market", -1), ["Market moves", "Market moves", market])
        let unknown = "Only a new total was entered here, so a gain and money you put in look the same, and so do a loss and money you took out. For an investment account, list its holdings in the web app and later changes are split."
        XCTAssertEqual(try words("unknown", 1), ["Gain or deposit", "Gain or deposit", unknown])
        XCTAssertEqual(try words("unknown", -1), ["Loss or withdrawal", "Gain or deposit", unknown])
        let tracked = "The first balance of an account. You had it before; the app just didn’t know about it."
        XCTAssertEqual(try words("tracked", 1), ["Newly tracked accounts", "Newly tracked accounts", tracked])
        XCTAssertEqual(try words("tracked", -1), ["Newly tracked accounts", "Newly tracked accounts", tracked])
        XCTAssertEqual(try words("later", 1), ["Other", "Other", "Update this app to see what this is."])
        XCTAssertEqual(try words("later", -1), ["Other", "Other", "Update this app to see what this is."])
    }
}
