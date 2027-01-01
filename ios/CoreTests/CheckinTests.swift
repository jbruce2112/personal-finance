import XCTest
@testable import FinanceCore

final class CheckinTests: XCTestCase {
    func testCheckin() throws {
        func item(_ id: Int, _ kind: String, _ group: String, _ cents: String, _ held: Bool = false, _ due: Bool = true) -> String {
            #"{"id":\#(id),"name":"A\#(id)","kind":"\#(kind)","closed":false,"group":"\#(group)","cents":\#(cents),"asOf":null,"due":\#(due),"hasPositions":\#(held),"oldPrice":null}"#
        }
        let list = [item(1, "checking", "cash", "1000"), item(2, "credit_card", "debt", "-5000"), item(3, "brokerage", "investments", "9", true), item(4, "savings", "cash", "null"), item(5, "loan", "debt", "-1", false, false)]
        let c: Checkin = try Client.decode(Data("{\"net\":0,\"accounts\":[\(list.joined(separator: ","))]}".utf8))
        XCTAssertEqual(c.items(due: true).map(\.id), [3, 1, 4, 2])
        XCTAssertEqual(c.items(due: false).map(\.id), [5])
        let by = Dictionary(uniqueKeysWithValues: c.accounts.map { ($0.id, $0) })
        var d = CheckinDraft(typed: [1: " ", 2: "$70.00", 4: "12"], same: [3])
        XCTAssertEqual(d.change(by[2]!), 2000)
        XCTAssertNil(d.change(by[4]!))
        XCTAssertEqual(try d.request(c.accounts), CheckinRequest(balances: [.init(id: 2, cents: -7000), .init(id: 4, cents: 1200)], same: [3]))
        // Its holdings were edited since, so it no longer asks.
        d.same.insert(5)
        XCTAssertFalse(d.isFilled(try XCTUnwrap(try Client.decode(Data("{\"accounts\":[\(item(5, "brokerage", "investments", "9", true, false))]}".utf8)) as Checkin?).accounts[0]))
        d.typed[1] = "1.2.3"
        XCTAssertThrowsError(try d.request(c.accounts))
    }

    func testResultWords() {
        XCTAssertEqual(CheckinResult(saved: 1, before: 100_000, net: 150_000).savedTitle, "Saved 1 account")
        XCTAssertEqual(CheckinResult(saved: 2, before: 0, net: 0).savedTitle, "Saved 2 accounts")
        XCTAssertEqual(CheckinResult(saved: 2, before: 100_000, net: 150_000).netNote, "Net worth $1,500, up $500")
        XCTAssertEqual(CheckinResult(saved: 2, before: 150_000, net: 100_000).netNote, "Net worth $1,000, down $500")
        XCTAssertEqual(CheckinResult(saved: 2, before: 100_000, net: 100_000).netNote, "Net worth $1,000")
    }

    func testFootersAndEmptyScreen() throws {
        let plain = try checkin([checkinItem(account())]), held = try checkin([checkinItem(account(), hasPositions: true)])
        let base = "Enter what each account holds today. For debts, enter what you owe. Leave out any you don’t have yet."
        XCTAssertEqual(Checkin.footer(due: plain.items(due: true)), base)
        XCTAssertEqual(Checkin.footer(due: held.items(due: true)), base + " If you bought or sold something, edit the holdings first.")
        XCTAssertNil(plain.emptyNote(saved: false))
        XCTAssertEqual(try checkin([]).emptyNote(saved: false), "There are no accounts to update yet.")
        let done = try checkin([checkinItem(account(), due: false)])
        XCTAssertEqual(done.emptyNote(saved: false), "Everything is up to date. You can still change a balance below.")
        XCTAssertNil(done.emptyNote(saved: true))
        XCTAssertEqual(Checkin.restTitle(3), "Up to date (3)")
    }

    func testSaveButton() throws {
        let c = try checkin([checkinItem(account(id: 1)), checkinItem(account(id: 2)), checkinItem(account(id: 3), hasPositions: true)])
        var d = CheckinDraft()
        XCTAssertEqual(d.count(c.accounts), 0)
        XCTAssertEqual(CheckinDraft.saveTitle(count: 0, busy: false), "Save")
        XCTAssertEqual(CheckinDraft.saveTitle(count: 1, busy: false), "Save 1 account")
        XCTAssertEqual(CheckinDraft.saveTitle(count: 2, busy: false), "Save 2 accounts")
        XCTAssertEqual(CheckinDraft.saveTitle(count: 2, busy: true), "Saving…")
        XCTAssertTrue(CheckinDraft.canSave(count: 1, busy: false))
        XCTAssertFalse(CheckinDraft.canSave(count: 0, busy: false))
        XCTAssertFalse(CheckinDraft.canSave(count: 1, busy: true))
        d.typed = [1: "5", 2: "  "]
        d.setSame(3, true)
        XCTAssertEqual(d.count(c.accounts), 2)
        d.setSame(3, false)
        XCTAssertEqual(d.count(c.accounts), 1)
    }

    func testKeyboard() throws {
        let c = try checkin([
            checkinItem(account(id: 1, kind: "brokerage", group: "investments", cents: 900), hasPositions: true),
            checkinItem(account(id: 2, kind: "checking", group: "cash", cents: 800)),
            checkinItem(account(id: 3, kind: "property", group: "property", cents: 700), due: false),
            checkinItem(account(id: 4, kind: "credit_card", group: "debt", cents: -600)),
            checkinItem(account(id: 5, kind: "loan", group: "debt", cents: -500)),
        ])
        let items = c.items(due: true) + c.items(due: false)
        XCTAssertEqual(items.map(\.id), [1, 2, 4, 5, 3])
        func keys(_ id: Int?, _ showRest: Bool = false) -> Checkin.Keys { Checkin.keys(items, focused: id, showRest: showRest) }
        XCTAssertEqual(keys(2), .init(sign: "Overdrawn", next: 4))
        XCTAssertEqual(keys(4), .init(sign: "In credit", next: 5))
        // The up to date box is passed over while its list is closed.
        XCTAssertEqual(keys(5), .init(sign: nil, next: nil))
        XCTAssertEqual(keys(5, true), .init(sign: nil, next: 3))
        XCTAssertEqual(keys(3, true), .init(sign: nil, next: nil))
        XCTAssertEqual(keys(nil), .init())
        XCTAssertEqual(keys(1), .init())
    }

    func testWhenTheRestOpens() throws {
        let both = try checkin([checkinItem(account(id: 1)), checkinItem(account(id: 2), due: false)])
        var d = CheckinDraft()
        XCTAssertFalse(d.opensRest(both))
        XCTAssertTrue(d.opensRest(try checkin([checkinItem(account(id: 2), due: false)])))
        d.typed[1] = "5"
        XCTAssertFalse(d.opensRest(both))
        d.typed[2] = "5"
        XCTAssertTrue(d.opensRest(both))
    }

    func testRowWords() throws {
        let c = try checkin([
            checkinItem(account(id: 1, name: "Bank", cents: 100, asOf: "2030-02-01")),
            checkinItem(account(id: 2, name: "Card", kind: "credit_card", group: "debt", cents: -100, asOf: "2030-02-01"), hasPositions: false),
            checkinItem(account(id: 3, name: "Broker", kind: "brokerage", group: "investments", cents: 100, asOf: "2030-02-01"), hasPositions: true, oldPrice: "2029-12-31"),
            checkinItem(account(id: 4, name: "Jar", kind: "cash", cents: nil)),
        ])
        let i = Dictionary(uniqueKeysWithValues: c.accounts.map { ($0.id, $0) })
        XCTAssertEqual([1, 2, 3, 4].map { i[$0]!.asOfNote }, ["As of Feb 1, 2030", "Owed Feb 1, 2030", "Holdings from Feb 1, 2030", "Cash · no balance yet"])
        XCTAssertEqual(i[3]!.priceNote, "Uses a price from Dec 31, 2029")
        XCTAssertNil(i[1]!.priceNote)
        XCTAssertEqual(i[3]!.holdingsPage, "/holdings/3")
        XCTAssertEqual(i[3]!.sameLabel, "Same holdings in Broker")
        XCTAssertEqual(i[3]!.editLabel, "Edit holdings in Broker in the web app")
        XCTAssertEqual([i[1]!.placeholder, i[1]!.fieldLabel, i[1]!.noChangeLabel], ["Balance now", "Balance of Bank", "No change in Bank"])
        XCTAssertEqual([i[2]!.placeholder, i[2]!.fieldLabel], ["Owed now", "Owed on Card"])
    }

    func testNoteBesideTheBox() throws {
        let c = try checkin([
            checkinItem(account(id: 1, cents: 10_000)), checkinItem(account(id: 2, kind: "credit_card", group: "debt", cents: -10_000)),
            checkinItem(account(id: 3, cents: nil)), checkinItem(account(id: 4, cents: 10_000), due: false), checkinItem(account(id: 5, cents: 9), hasPositions: true),
        ])
        let i = Dictionary(uniqueKeysWithValues: c.accounts.map { ($0.id, $0) })
        func note(_ id: Int, _ typed: String? = nil) -> CheckinDraft.Note? { CheckinDraft(typed: typed.map { [id: $0] } ?? [:]).note(i[id]!) }
        XCTAssertEqual(note(1), .fill("100.00"))
        XCTAssertEqual(note(1)?.text, "No change")
        // A debt fills in as what's owed.
        XCTAssertEqual(note(2), .fill("100.00"))
        XCTAssertEqual(note(1, "100"), .same)
        XCTAssertEqual(note(1, "100")?.text, "No change")
        XCTAssertEqual(note(1, "150"), .good(5000))
        XCTAssertEqual(note(1, "150")?.text, "+$50")
        XCTAssertEqual(note(1, "50"), .bad(-5000))
        XCTAssertEqual(note(1, "50")?.text, "−$50")
        XCTAssertEqual(note(2, "150"), .bad(5000))
        XCTAssertEqual(note(2, "50"), .good(-5000))
        XCTAssertEqual(note(2, "x"), .notNumber)
        XCTAssertEqual(note(2, "x")?.text, "Not a number")
        XCTAssertNil(note(3))
        XCTAssertNil(note(3, "5"))
        XCTAssertEqual(note(3, "x"), .notNumber)
        XCTAssertNil(note(4))
        XCTAssertEqual(note(4, "150"), .good(5000))
        // One valued from its holdings has no box.
        XCTAssertNil(note(5))
        XCTAssertNil(CheckinDraft(same: [5]).note(i[5]!))
    }

    func testClearingAfterSaving() {
        let sent = CheckinDraft(typed: [1: "5"], same: [2])
        var d = sent
        d.clear(ifStill: sent)
        XCTAssertEqual(d, CheckinDraft())
        d = sent
        d.typed[1] = "6"
        d.clear(ifStill: sent)
        XCTAssertEqual(d.typed, [1: "6"])
        XCTAssertEqual(d.same, [2])
    }

    func testFlippingTheSign() {
        var d = CheckinDraft(typed: [1: "5"])
        d.flip(1); d.flip(2)
        XCTAssertEqual(d.typed, [1: "-5", 2: "-"])
        d.flip(1)
        XCTAssertEqual(d.typed[1], "5")
    }
}
