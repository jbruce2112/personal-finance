import XCTest
@testable import FinanceCore

final class RetirementTests: XCTestCase {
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

    func testPageWords() throws {
        let d = try retirement(progress: 0.5), r = try XCTUnwrap(d.result)
        XCTAssertEqual(d.goalTitle, "At 7% a year, your goal")
        XCTAssertEqual(r.targetNote, "Your target is age 62.")
        XCTAssertEqual(r.savedNote, "50.0% of your goal saved")
        XCTAssertNil(try retirement().result?.savedNote)
        XCTAssertEqual(r.atTargetTitle, "Savings at 62")
        XCTAssertEqual(r.spoken(rate: d.rate), "Savings by age at 7% a year. Not by age 100 for the goal of $10.")
        XCTAssertEqual([rateLabel(0.07), rateLabel(0.075), rateLabel(0), rateLabel(-0.01)], ["7%", "7.5%", "0%", "−1%"])
        XCTAssertEqual([when(39, now: 40), when(40, now: 40), when(41, now: 40), when(nil, now: 40)], ["Now", "Now", "Age 41", "Not by 100"])
    }

    func testOtherRates() throws {
        let rates: [JSON] = [0.05, 0.07, 0.09].map { ["growth": $0, "cents": 1] }
        let others = try retirement(growth: 0.07, rates: rates).otherRates
        XCTAssertEqual(others.map(\.label), ["5% a year", "9% a year"])
        let none: RetirementPage = try decode(["date": "2030-03-15", "investments": 0, "input": ["growth": 0.07]])
        XCTAssertEqual(none.otherRates.count, 0)
    }

    func testHowMuchOfTheLineShows() throws {
        func result(_ cents: [Int], goal: Int = 1000, atTarget: Int = 500) throws -> RetirementPage.Result {
            try XCTUnwrap(try retirement(goal: goal, atTarget: atTarget, points: cents.enumerated().map { ageAmount(40 + $0.offset, $0.element) }).result)
        }
        // Never past the top: all of it.
        XCTAssertEqual(try result([100, 1500, 1400]).shown.map(\.age), [40, 41, 42])
        XCTAssertEqual(try result([100, 200, 1501, 3000]).shown.map(\.age), [40, 41])
        // Past it at the first or second point, there are still two to draw.
        XCTAssertEqual(try result([1600, 1700, 1800]).shown.map(\.age), [40, 41])
        XCTAssertEqual(try result([100, 1600, 1800]).shown.map(\.age), [40, 41])
        // What's expected at the target age counts as much as the goal.
        XCTAssertEqual(try result([100, 200, 2900], atTarget: 2000).shown.count, 3)
        XCTAssertEqual(try result([100, 200, 300]).ages, 40...42)
        XCTAssertEqual(try result([100]).ages, 40...41)
        XCTAssertEqual(try result([]).ages, 40...41)
    }

    func testPace() throws {
        XCTAssertEqual(try track(expected: nil, earlyUntil: "2030-02-15").pace(now: 1), .ended)
        XCTAssertEqual(try track(earlyUntil: "2030-02-15").pace(now: 1), .early)
        XCTAssertEqual(try track().pace(now: 99), .behind)
        XCTAssertEqual(try track().pace(now: 100), .onTrack)
        XCTAssertEqual(try track().pace(now: 101), .onTrack)
    }

    func testPaceChart() throws {
        func past(_ date: String, _ cents: Int, _ expected: Int?) -> JSON { json(["date": date, "cents": cents, "expected": expected]) }
        let t = try track(before: [["date": "2029-12-01", "cents": 10]], history: [past("2030-01-15", 100, 100), past("2030-02-15", 130, 120), past("2030-03-15", 150, nil)], ahead: [["date": "2030-12-31", "cents": 200]])
        XCTAssertEqual(t.lines.map(\.id), ["Expected", "Your investments"])
        XCTAssertEqual(t.lines.map(\.isExpected), [true, false])
        XCTAssertEqual(t.lines[0].points.map(\.cents), [100, 120, 200])
        XCTAssertEqual(t.lines[1].points.map(\.cents), [10, 100, 130, 150])
        XCTAssertEqual(Day.iso(t.lines[1].points[0].date), "2029-12-01")
        XCTAssertEqual(t.spoken, "Your investments since Dec 1, 2029, beside what you expected")
        XCTAssertEqual(try track().spoken, "Your investments since Jan 15, 2030, beside what you expected")
        XCTAssertEqual(try track(before: []).spoken, "Your investments since Jan 15, 2030, beside what you expected")
    }

    func testSideOfToday() throws {
        func above(_ cents: Int, expected: Int?) throws -> Bool {
            try track(history: [json(["date": "2030-03-15", "cents": cents, "expected": expected])]).todayIsAbove
        }
        XCTAssertTrue(try above(101, expected: 100))
        XCTAssertFalse(try above(100, expected: 100))
        XCTAssertFalse(try above(99, expected: 100))
        // Nothing expected that day, or nothing at all.
        XCTAssertFalse(try above(99, expected: nil))
        XCTAssertFalse(try track().todayIsAbove)
    }

    func testPaceFooter() throws {
        let base = "Compared with your projection from Jan 15, 2030, in actual dollars, so it includes inflation."
        XCTAssertEqual(try track().footer, base)
        XCTAssertEqual(try track(newAccounts: 2).footer, base + " Investment accounts added since then change the comparison.")
    }
}
