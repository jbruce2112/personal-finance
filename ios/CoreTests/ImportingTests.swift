import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import FinanceCore

@MainActor final class ImportingTests: XCTestCase {
    private func place(_ hint: String = "Card", target: String = #"{"create":{"name":"Card","kind":"credit_card"}}"#, similar: String = "", credit: Bool = false, flipped: Bool = false) -> String {
        #"{"hint":"\#(hint)","linkKey":"k","target":\#(target),"remembered":true,"sign":"auto","signReason":null,"flipped":\#(flipped),"hasTransactions":true,"credit":\#(credit),"counts":{"transactions":1200,"positions":0,"balances":1},"similar":[\#(similar)],"warnings":[]}"#
    }
    private func section(_ index: Int = 0, signature: String = "x", headers: String = #""Date","Amount""#, editable: Bool = true, skipped: Bool = false, issues: String = "") -> String {
        #"{"index":\#(index),"name":"S\#(index)","signature":"\#(signature)","kind":"transactions","editable":\#(editable),"skipped":\#(skipped),"remembered":false,"headers":[\#(headers)],"sample":[["1/2/2026","5"]],"mapping":{"date":0,"amount":1},"dateOrder":"mdy","positionsDate":null,"issues":[\#(issues)],"warnings":["Same","Same"]}"#
    }
    private func txn(_ key: String, _ state: String, selected: Bool) -> String {
        #"{"key":"\#(key)","row":1,"hint":"Card","date":"2026-01-02","cents":-1250,"payee":"Shop","memo":"","category":"Food","fitid":null,"state":"\#(state)","selected":\#(selected),"match":null}"#
    }
    private func json(accounts: String? = nil, sections: String? = nil, txns: String? = nil) -> String {
        #"{"id":9,"filename":"a.csv","format":"csv","previously":null,"sections":[\#(sections ?? section())],"accounts":[\#(accounts ?? place())],"transactions":[\#(txns ?? txn("a", "new", selected: true) + "," + txn("b", "possible", selected: false))],"positions":[],"balances":[{"key":"c","hint":"Card","date":"2026-01-03","cents":5,"state":"new","selected":true,"derived":true}],"warnings":["Same"],"totals":{"new":1,"duplicate":2,"possible":1,"positions":0,"balances":1,"errors":0,"skipped":0}}"#
    }
    private func preview(_ s: String) throws -> ImportPreview { try Client.decode(Data(s.utf8)) }

    func testWhatTheReviewSays() async throws {
        let p = try preview(json(sections: section(issues: #"{"row":3,"reason":"No date","level":"error","text":"x"},{"row":4,"reason":"Total","level":"skipped","text":"y"}"#)))
        XCTAssertEqual(p.tabs.map(\.title), ["Possible duplicates (1)", "New transactions (1)", "Balances (1)", "Skipped rows (1)"])
        XCTAssertEqual(p.allWarnings, ["Same"])
        XCTAssertEqual(p.unreadableTitle, "1 row couldn’t be read and won’t be imported")
        XCTAssertEqual(p.importTitle, "Import 1 transaction, 1 balance")
        XCTAssertTrue(p.canImport)
        XCTAssertEqual(p.footnote, "2 duplicates left out. You can undo this import later.")
        XCTAssertEqual(p.accounts[0].note, "1,200 transactions, 1 balance · same account as last time")
        XCTAssertEqual(p.accounts[0].owesNote, "Balances are treated as money you owe.")
        XCTAssertEqual([p.tabs[1].lines[0].amount, p.tabs[1].lines[0].detail], ["−$12.50", "Food"])
        XCTAssertNil(p.tabs[3].lines[0].isNormal)
        XCTAssertEqual(ImportSummary().text, "nothing")
    }

    func testAsksAboutAnAccountFirst() async throws {
        let p = try preview(json(accounts: place(similar: #"{"id":4,"name":"Everyday card"}"#)))
        XCTAssertFalse(p.canImport)
        XCTAssertEqual(p.footnote, "Say where Card goes first. You can undo this import later.")
        XCTAssertEqual(p.accounts[0].question, "Is this your Everyday card account?")
    }

    func testChoices() async throws {
        let p = try preview(json()), s = p.sections[0]
        var c = ImportChoices()
        XCTAssertEqual(c.body, ["sections": [:], "accounts": [:], "signs": [:], "include": [], "exclude": []])
        let new = p.tabs[1].lines[0], maybe = p.tabs[0].lines[0]
        c.tick(new, false); c.tick(maybe, true)
        XCTAssertEqual([c.exclude, c.include], [["a"], ["b"]])
        c.tick(new, true); c.tick(maybe, false)
        XCTAssertEqual([c.exclude, c.include], [[], []])
        c.setColumn("memo", 1, s); c.setColumn("amount", nil, s)
        XCTAssertEqual(c.sections["0"], ["kind": "transactions", "mapping": ["date": 0]])
        c.setKind("balances", s); c.setDateOrder("dmy", s); c.setSkip(true, s)
        XCTAssertEqual(c.sections["0"], ["kind": "balances", "dateOrder": "dmy", "skip": true])
        c.create("  ", kind: "checking", for: "Card")
        XCTAssertEqual(c.accounts["Card"], ["create": ["name": "Card", "kind": "checking"]])
        c.use(3, for: "Card"); c.skip("Other")
        XCTAssertEqual(c.accounts, ["Card": ["accountId": 3], "Other": ["skip": true]])
    }

    func testSwappedSigns() async throws {
        var c = ImportChoices()
        let a = try preview(json()).accounts[0], flipped = try preview(json(accounts: place(flipped: true))).accounts[0], credit = try preview(json(accounts: place(credit: true))).accounts[0]
        XCTAssertEqual([a.swap(c).sign, flipped.swap(c).sign], ["flipped", "normal"])
        c.sign("normal", for: "Card")
        XCTAssertNil(a.swap(c).sign)
        // Being in credit isn't a swap.
        XCTAssertEqual(credit.swap(c).sign, "flipped")
        XCTAssertEqual(try preview(json()).swaps([]).count, 1)
        XCTAssertEqual(try preview(json(accounts: place(target: #"{"skip":true}"#))).swaps([]).count, 0)
        XCTAssertEqual(try preview(json(accounts: place(target: #"{"create":{"name":"x","kind":"brokerage"}}"#))).swaps([]).count, 0)
    }

    func testSections() async throws {
        func contents(_ heads: String) throws -> String { try preview(json(sections: section(signature: "across", headers: heads, editable: false))).sections[0].contents }
        XCTAssertEqual(try contents(#""Account","2024","2025""#), "Balances, with a column for each year")
        XCTAssertEqual(try contents(#""Account","Jan 2025","Feb 2025""#), "Balances, with a column for each month")
        XCTAssertEqual(try contents(#""Account","1/5/2025","2/5/2025""#), "Balances, with a column for each date")
        let plain = try preview(json(sections: section(editable: false)))
        XCTAssertEqual(plain.plain?.contents, "Transactions, as the bank’s file lists them")
        XCTAssertNil(try preview(json()).plain)
        XCTAssertTrue(try preview(json()).sections[0].asksDateOrder)
    }

    func testPastImports() async throws {
        let p: [PastImport] = try Client.decode(Data(#"[{"id":3,"filename":"a.csv","format":"csv","status":"undone","summary":{"transactions":2,"positions":0,"balances":0},"committed_at":"2026-03-05 12:00:00"}]"#.utf8))
        XCTAssertTrue(p[0].isUndone)
        XCTAssertEqual([p[0].summary.text, p[0].date], ["2 transactions", "Mar 5, 2026"])
    }

    func testAChangeThatFailsIsTakenBack() async throws {
        let server = FakeServer(), preview = json()
        server.answer = { r in
            if r.url!.path == "/api/imports" { return (200, Data(preview.utf8)) }
            if sent(r)?["signs"] as? [String: String] == [:] { return (200, Data(preview.utf8)) }
            throw URLError(.cannotConnectToHost)
        }
        let session = phone(server).session, im = session.importer
        await im.start([ImportFile(name: "a.csv") { Data("x".utf8) }], session)?.value
        XCTAssertEqual(im.tabs.map(\.title), ["Possible duplicates (1)", "New transactions (1)", "Balances (1)"])
        await im.change(session) { $0.skip("Card") }
        XCTAssertNil(im.error)
        let kept = im.choices
        await im.change(session) { $0.sign("flipped", for: "Card") }
        XCTAssertNotNil(im.error)
        XCTAssertEqual(im.choices, kept)
        // Reading a long file again takes as long as reading it did the first time.
        XCTAssertEqual(server.slow, [true, true, true])
    }

    /// Three files: one that can't be read, one that's looked over and saved, and one that's left out.
    func testTakesFilesOneAtATime() async throws {
        let sent = Sent(), preview = json()
        let session = Session(tokens: Tokens(), defaults: UserDefaults(suiteName: "importing-\(UUID())")!, saved: Saved(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))) { r, _ in
            sent.add(r)
            let path = r.url!.path, bad = r.httpBody.map { String(decoding: $0, as: UTF8.self).contains("bad \u{22}") } ?? false
            let body = path.hasSuffix("/commit") ? #"{"transactions":1,"positions":0,"balances":0}"# : path.hasSuffix("/session") ? #"{"authed":false,"setup":false}"# : path.hasSuffix("/login") ? #"{"token":"t"}"# : preview
            return (Data((bad ? #"{"error":"Nothing in it."}"# : body).utf8), HTTPURLResponse(url: r.url!, statusCode: bad ? 400 : 200, httpVersion: nil, headerFields: nil)!)
        }
        try await session.signIn(address: "http://nas", password: "x")
        let im = session.importer
        func file(_ name: String, _ text: String) -> ImportFile { ImportFile(name: name) { Data(text.utf8) } }
        await im.start([file("bad.csv", "bad \u{22}"), file("a \"1\".csv", "x,y"), file("c.csv", "z")], session)?.value
        XCTAssertEqual(im.failed, ["bad.csv: Nothing in it."])
        XCTAssertEqual(im.preview?.id, 9)
        XCTAssertEqual(im.leftNote, "1 more file after this")
        let form = try XCTUnwrap(sent.last)
        XCTAssertTrue(form.value(forHTTPHeaderField: "Content-Type")!.hasPrefix("multipart/form-data; boundary="))
        XCTAssertTrue(String(decoding: form.httpBody!, as: UTF8.self).contains("filename=\"a %221%22.csv\"\r\nContent-Type: application/octet-stream\r\n\r\nx,y\r\n--"))
        await im.change(session) { $0.skip("Card") }
        XCTAssertEqual(sent.last?.url?.path, "/api/imports/9/preview")
        await im.commit(session)
        XCTAssertEqual(im.done, ["a.csv: 1 transaction"])
        XCTAssertNil(im.leftNote)
        XCTAssertEqual(im.choices, ImportChoices())
        await im.cancel(session)
        XCTAssertNil(im.preview)
        XCTAssertFalse(im.isBusy)
        XCTAssertEqual(sent.last?.httpMethod, "DELETE")
        await im.start([ImportFile(name: "big.csv") { Data(count: ImportFile.largest + 1) }], session)?.value
        XCTAssertEqual(im.failed, ["big.csv: It’s over 25 MB, which is the most the server takes."])
        XCTAssertEqual(sent.last?.httpMethod, "DELETE")
    }
}

private final class Sent: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [URLRequest] = []
    func add(_ r: URLRequest) { lock.withLock { all.append(r) } }
    var last: URLRequest? { lock.withLock { all.last } }
}
private final class Tokens: TokenStore {
    private var t: String?
    func read() -> String? { t }
    func write(_ token: String) throws { t = token }
    func delete() { t = nil }
}
