import XCTest
@testable import FinanceCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Every batch's answer from the server, as it came.
private final class Answers: @unchecked Sendable {
    private(set) var batches: [Data] = []
    var transport: Client.Transport {
        { request, slow in
            let (data, response) = try await Client.overTheNetwork(request, slow)
            if request.url!.path == "/api/pages" { self.batches.append(data) }
            return (data, response)
        }
    }
    /// Every page in the answers since this was last asked.
    func take() throws -> [PagesResult.Page] {
        defer { batches = [] }
        return try batches.flatMap { try (Client.decode($0) as PagesResult).pages }
    }
}
final class RealServerTests: XCTestCase {
    /// Runs against a server filled by seed.mjs: FINANCE_SERVER=http://localhost:8080 swift test
    /// One test, because each step builds on what the one before it saved. CI always has a server, so there it can't be skipped.
    func testRealServer() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["FINANCE_SERVER"], !address.isEmpty else {
            if environment["CI"]?.isEmpty == false { return XCTFail("CI is set, so FINANCE_SERVER has to be too") }
            throw XCTSkip("FINANCE_SERVER isn't set")
        }
        var c = Client(server: try serverURL(address))
        do { _ = try await c.signIn(password: "wrong"); XCTFail("signed in") } catch let p as Problem { XCTAssertEqual(p.message, "That password isn’t right.") }
        do { _ = try await c.data("GET", "/overview"); XCTFail("not signed in") } catch let p as Problem { XCTAssertEqual(p.kind, .signedOut) }
        c.token = try await c.signIn(password: "made-up-password")
        // The server's day, not this machine's, which can be in another time zone.
        let today = (try await c.send("GET", "/cash") as CashPage).today, now = try XCTUnwrap(Day.date(today))

        for (range, _) in Overview.ranges {
            let o: Overview = try await c.send("GET", Overview.path(range: range))
            XCTAssertNotNil(o.change(.net)?.when, range)
        }
        let o: Overview = try await c.send("GET", Overview.path(range: "all"))
        XCTAssertEqual(o.accounts.count, 8)
        XCTAssertEqual(o.closedAccounts.map(\.name), ["Car loan"])
        let year: Overview = try await c.send("GET", Overview.path(range: "1y"))
        XCTAssertEqual(year.closedAccounts.count, 0)
        XCTAssertEqual(o.points(.debts).last?.amount(.debts), o.amount(.debts))
        XCTAssertEqual(o.backupFailed, false)
        XCTAssertEqual(o.net, o.assets + o.debts)
        XCTAssertGreaterThan(o.series.count, 30)
        XCTAssertEqual(AccountGroup.allCases.map { o.total($0) }.enumerated().reduce(0) { $0 + ($1.offset == 3 ? -$1.element : $1.element) }, o.net)

        var paging = ChangesPaging()
        let c12: Changes = try await c.send("GET", paging.path)
        paging.earlier(than: c12)
        let older: Changes = try await c.send("GET", paging.path)
        XCTAssertLessThan(try XCTUnwrap(older.periods.last).id, try XCTUnwrap(c12.periods.first).id)
        paging.by = "year"
        let all: Changes = try await c.send("GET", paging.path)
        XCTAssertEqual(c12.periods.count, 12)
        XCTAssertTrue(c12.earlier)
        XCTAssertEqual(o.why?.id, c12.shown(nil)?.id)
        XCTAssertEqual(all.periods.reduce(0) { $0 + $1.cents }, o.net)
        XCTAssertTrue(c12.periods.flatMap(\.parts).allSatisfy { $0.kind != nil })

        let card = try XCTUnwrap(o.accounts.first { $0.name == "Travel card" })
        var form = BalanceForm(account: card, old: nil, now: now)
        form.text = "500"
        var request = try form.request()
        let _: Done = try await c.send(request.method, request.path, body: request.body)
        var d: AccountDetail = try await c.send("GET", AccountDetail.path(card.id, range: nil))
        XCTAssertEqual(d.account.shown, 50_000)
        XCTAssertNil(d.positions)
        form = BalanceForm(account: d.account, old: try XCTUnwrap(d.balances.first))
        XCTAssertFalse(form.canSave)
        form.text = "600"
        request = try form.request()
        let _: Done = try await c.send(request.method, request.path, body: request.body)
        d = try await c.send("GET", card.path)
        XCTAssertEqual(d.account.shown, 60_000)
        let _: Done = try await c.send("DELETE", try XCTUnwrap(d.balances.first).path)
        d = try await c.send("GET", card.path)
        XCTAssertEqual(d.balances.count, 6)
        XCTAssertEqual(d.chart?.range, "1y")
        d = try await c.send("GET", AccountDetail.path(card.id, range: "all"))
        XCTAssertGreaterThanOrEqual(d.history.count, 6)

        XCTAssertNil(d.outlook)

        let home = try XCTUnwrap(o.accounts.first { $0.name == "Home loan" })
        XCTAssertFalse(home.isStale())
        d = try await c.send("GET", "/accounts/\(home.id)")
        XCTAssertEqual(d.outlook?.next.map { $0.interest + $0.principal }, 190_000)
        XCTAssertNotNil(d.outlook?.payoff)

        // The Mac app reads back through transactions a hundred at a time.
        d = try await c.send("GET", AccountDetail.path(card.id, range: "all", offset: AccountDetail.transactionsAtOnce))
        XCTAssertEqual(d.transactions.count, 0)
        XCTAssertFalse(d.hasOlder(than: AccountDetail.transactionsAtOnce))

        let b = try XCTUnwrap(o.accounts.first { $0.name == "Index brokerage" })
        d = try await c.send("GET", "/accounts/\(b.id)")
        XCTAssertEqual(d.positions?.count, 3)
        XCTAssertEqual(d.ring.total, d.account.cents)
        let h: Holdings = try await c.send("GET", "/holdings")
        XCTAssertEqual(h.total, o.total(.investments))
        XCTAssertEqual(h.byHolding.total, h.total)
        XCTAssertEqual(h.byAccount.total, h.total)
        XCTAssertEqual(h.shownAccounts.map(\.name).sorted(), ["401(k)", "Index brokerage"])
        do { _ = try await c.data("POST", "/prices/refresh"); XCTFail("prices are off") } catch let p as Problem { XCTAssertEqual(p.message, "Turn on automatic prices first.") }

        let page: RetirementPage = try await c.send("GET", "/retirement")
        let r = try XCTUnwrap(page.result)
        XCTAssertEqual(page.track?.expected, page.investments)
        XCTAssertNotNil(page.track?.earlyUntil)
        XCTAssertGreaterThan(page.track?.before?.count ?? 0, 20)
        XCTAssertEqual(o.goals.first?.cents, r.need.goal)
        XCTAssertEqual(r.rates.count, 3)
        XCTAssertFalse(r.isEmpty)

        var cash: CashPage = try await c.send("GET", "/cash")
        XCTAssertEqual(cash.years.count, 2)
        XCTAssertEqual(cash.years[1].start, cash.years[0].end)
        XCTAssertEqual(cash.years[1].target?.name, "New kitchen")
        XCTAssertTrue(cash.years.allSatisfy { $0.lowestRow != nil || $0.ahead?.name == "" })
        XCTAssertEqual(cash.years[1].rows.first { $0.kind == "vest" }?.note, "20 shares × $251.20 × 65%")
        var check = CheckForm(year: cash.years[0], now: now)
        check.text = "9,876"
        let _: Done = try await c.send("POST", "/cash/checks", body: try check.request())
        cash = try await c.send("GET", "/cash")
        XCTAssertEqual(cash.years[0].planned(on: cash.today, loan: false), 987_600)

        let checkin: Checkin = try await c.send("GET", "/checkin")
        XCTAssertEqual(checkin.accounts.filter { $0.hasPositions }.count, 2)
        let bank = try XCTUnwrap(checkin.accounts.first { $0.account.name == "Everyday checking" }), was = try XCTUnwrap(bank.account.cents)
        let saved: CheckinResult = try await c.send("POST", "/checkin", body: CheckinRequest(balances: [.init(id: bank.id, cents: was + 100)], same: [b.id]))
        XCTAssertEqual(saved.saved, 2)
        XCTAssertEqual(saved.net - saved.before, 100)

        XCTAssertEqual(home.paidOff, false)
        let _: Done = try await c.send("POST", "/accounts/\(home.id)/balances", body: NewBalance(cents: 0, date: today))
        d = try await c.send("GET", "/accounts/\(home.id)")
        XCTAssertEqual(d.account.paidOff, true)
        XCTAssertTrue(d.account.canMarkClosed)
        let _: Done = try await c.send("PATCH", home.path, body: CloseAccount())
        d = try await c.send("GET", home.path)
        XCTAssertTrue(d.account.closed)

        try await loadAhead(c, today: today)
        try await editAccounts(c, home: home.id, today: now)
        try await editHoldings(c)
        try await editRetirement(c)
        try await editCash(c)
        try await importFile(c)

        _ = try await c.data("POST", "/logout")
        do { _ = try await c.data("GET", "/overview"); XCTFail("signed out") } catch let p as Problem { XCTAssertEqual(p.kind, .signedOut) }
        do { _ = try await Client(server: URL(string: "http://127.0.0.1:9")!).data("GET", "/session"); XCTFail("no server") } catch let p as Problem { XCTAssertEqual(p.kind, .offline) }
    }

    private func change(_ c: Client, _ x: Change) async throws { _ = try await c.data(x.method, x.path, body: x.body) }

    /// What the Mac app's sheets for accounts send.
    private func editAccounts(_ c: Client, home: Int, today: Date) async throws {
        var form = AccountForm(now: today)
        form.name = "Spare brokerage"; form.kind = "brokerage"; form.balance = "1,000"; form.date = today.addingTimeInterval(-3 * 86_400)
        let made = try form.request(), id = (try await c.send(made.method, made.path, body: made.body) as NewAccount).id
        var d: AccountDetail = try await c.send("GET", "/accounts/\(id)")
        XCTAssertEqual(d.account.cents, 100_000)

        var list = HoldingsForm(d)
        list.set(\.symbol, "SPARE", of: list.rows[0].id)
        list.set(\.quantity, "2", of: list.rows[0].id)
        list.set(\.price, "300", of: list.rows[0].id)
        // As if it was saved yesterday, because only a balance dated after the list replaces it.
        var first = try list.request()
        guard case .object(var o)? = first.body else { return XCTFail("no list") }
        o["date"] = .text(Day.iso(today.addingTimeInterval(-86_400)))
        first = Change(method: first.method, path: first.path, body: .object(o))
        try await change(c, first)
        d = try await c.send("GET", "/accounts/\(id)")
        XCTAssertEqual(d.positions?.map(\.symbol), ["SPARE"])
        // The list can then be brought back.
        let _: Done = try await c.send("POST", "/accounts/\(id)/balances", body: NewBalance(cents: 70_000, date: Day.iso(today)))
        d = try await c.send("GET", "/accounts/\(id)")
        XCTAssertNil(d.positions)
        list = HoldingsForm(d)
        XCTAssertNotNil(list.note)
        try await change(c, try list.request())
        d = try await c.send("GET", "/accounts/\(id)")
        XCTAssertEqual(d.account.cents, 60_000)

        form = AccountForm(old: d, now: today)
        form.name = "Closed brokerage"; form.closed = true
        try await change(c, try form.request())
        d = try await c.send("GET", "/accounts/\(id)")
        XCTAssertEqual(d.account.name, "Closed brokerage")
        XCTAssertTrue(d.account.closed)
        try await change(c, d.account.delete)
        do { _ = try await c.data("GET", "/accounts/\(id)"); XCTFail("deleted") } catch let p as Problem { XCTAssertEqual(p.kind, .other) }

        d = try await c.send("GET", "/accounts/\(home)")
        XCTAssertEqual(d.loan, .init(rate: 0.05, payment: 190_000, day: 1))
        var loan = LoanForm(d)
        loan.rate = "4.5"; loan.day = 31
        try await change(c, try loan.request())
        d = try await c.send("GET", "/accounts/\(home)")
        XCTAssertEqual(d.loan, .init(rate: 0.045, payment: 190_000, day: 31))
        try await change(c, d.account.stop("loan"))
        d = try await c.send("GET", "/accounts/\(home)")
        XCTAssertNil(d.loan)

        // Nothing is downloaded until someone asks for the list.
        let areas: HouseAreas = try await c.send("GET", "/house-areas")
        XCTAssertEqual(areas.areas, [])
        let all: Overview = try await c.send("GET", "/overview?range=all"), house = try XCTUnwrap(all.accounts.first { $0.name == "House" })
        try await change(c, house.stop("area"))
        do { try await change(c, HouseAreas.follow("1", house)); XCTFail("no such area") } catch let p as Problem { XCTAssertEqual(p.message, "Choose an area from the list.") }
    }

    /// What the sheets on the Mac app's investments page send. Prices aren't refreshed, because that asks the internet.
    private func editHoldings(_ c: Client) async throws {
        func made() async throws -> Holdings.Holding? { (try await c.send("GET", "/holdings") as Holdings).holdings.first { $0.symbol == "MADEUP" } }
        let all: Holdings = try await c.send("GET", "/holdings"), place = try XCTUnwrap(all.addTo?.first)
        var new = NewHoldingForm(account: place.id)
        new.symbol = "MADEUP"; new.quantity = "3"; new.price = "10"
        try await change(c, try new.request())
        var h = try await made()
        XCTAssertEqual(h?.spots, [.init(id: place.id, name: place.name, quantity: 3)])
        XCTAssertEqual(h?.cents, 3_000)

        var price = PriceForm(try XCTUnwrap(h))
        price.mode = .index; price.symbol = "VTI"; price.price = "10"
        try await change(c, try price.request())
        h = try await made()
        XCTAssertEqual(h?.proxy, .init(symbol: "VTI", nav: 10, date: Day.iso(price.date)))
        price.mode = .hand; price.price = "12"
        try await change(c, try price.request())
        h = try await made()
        XCTAssertNil(h?.proxy)
        XCTAssertEqual(h?.cents, 3_600)
        XCTAssertEqual(h?.priceNote, "price entered by hand")

        var amounts = AmountsForm(try XCTUnwrap(h))
        amounts.rows[0].text = "5"
        try await change(c, try XCTUnwrap(try amounts.request()))
        h = try await made()
        XCTAssertEqual(h?.cents, 6_000)
        amounts = AmountsForm(try XCTUnwrap(h))
        amounts.rows[0].text = "0"
        try await change(c, try XCTUnwrap(try amounts.request()))
        h = try await made()
        XCTAssertNil(h)
    }

    /// What the Mac app's retirement and settings screens send. The server needs every figure back, so a missing one shows here.
    private func editRetirement(_ c: Client) async throws {
        var d: RetirementDesk = try await c.send("GET", "/retirement")
        XCTAssertTrue(d.started)
        let was = d.input, file = try await c.data("GET", ServerFile.retirement.path)
        var i = d.input
        i.age += 1; i.payoff = true; i.costs.append(.init(name: "Roof", cents: 2_000_000))
        let tried: RetirementLook = try await c.send("POST", "/retirement/try", body: RetirementChange.save(i))
        XCTAssertEqual(tried.result?.target, i.age)
        XCTAssertNotNil(tried.bridgeNote)
        XCTAssertNotNil(tried.savedNote)
        d = try await c.send("GET", "/retirement")
        XCTAssertEqual(d.input, was)
        let _: Done = try await c.send("PUT", "/retirement", body: RetirementChange.save(i))
        d = try await c.send("GET", "/retirement")
        XCTAssertEqual(d.input, i)
        try await change(c, try RetirementChange.file(file))
        d = try await c.send("GET", "/retirement")
        XCTAssertEqual(d.input, was)
        for on in [false, true] {
            try await change(c, RetirementChange.track(on))
            d = try await c.send("GET", "/retirement")
            XCTAssertEqual(d.look.track != nil, on)
            XCTAssertEqual(d.look.terms != nil, on)
        }

        var s: ServerSettings = try await c.send("GET", "/settings")
        XCTAssertNil(s.plansNote)
        let born = try XCTUnwrap(s.birthYear)
        try await change(c, try RetirementChange.birthYear("1970"))
        s = try await c.send("GET", "/settings")
        XCTAssertEqual(s.birthYear, 1970)
        try await change(c, try RetirementChange.birthYear(String(born)))
        let b: Backups = try await c.send("GET", "/backups")
        XCTAssertFalse(b.failed)
        for f in [ServerFile.backup] + b.copies.prefix(1).map({ .copy($0.name) }) {
            let copy = try await c.data("GET", f.path, slow: true)
            XCTAssertEqual(String(decoding: copy.prefix(15), as: UTF8.self), "SQLite format 3")
        }
    }

    /// What the Mac app's cash plan and projects send.
    private func editCash(_ c: Client) async throws {
        func desk(_ path: String = "/cash") async throws -> CashDesk { try await c.send("GET", path) }
        var d = try await desk()
        let file = try await c.data("GET", ServerFile.cashPlan.path), year = d.thisYear, count = d.events.count

        // Two months of an event, tried first.
        var f = EventForm(d, year: year)
        f.name = "Made-up bill"; f.amountText = "20"; f.months = "2"
        let tried: CashTry = try await c.send("POST", "/cash/try", body: f.trial())
        XCTAssertEqual(tried.event?.cents, -2000)
        XCTAssertNotNil(tried.note(f))
        try await change(c, try f.request())
        d = try await desk()
        XCTAssertEqual(d.events.count, count + 2)
        let e = try XCTUnwrap(d.events.first { $0.name == "Made-up bill" }), to = "\(year)-12-20"
        try await change(c, CashChange.move(e.id, to: to))
        d = try await desk()
        var old = EventForm(d, year: year, event: d.events.first { $0.id == e.id })
        XCTAssertEqual(old.old?.date, to)
        XCTAssertNotNil(d.page.years.first { $0.year == year }?.rows.first { $0.id == e.id })
        old.tab = .vest; old.symbol = "ACME"; old.shares = "3"; old.keep = "60"
        try await change(c, try old.request())
        d = try await desk()
        let vest = try XCTUnwrap(d.events.first { $0.id == e.id })
        XCTAssertEqual(vest.shares, 3)
        try await change(c, CashChange.delete(vest))

        // The loan and the settings go back whole, so nothing that wasn't changed is lost.
        let loan = try XCTUnwrap(d.settings.loan)
        let again: CashTry = try await c.send("POST", "/cash/try", body: PlanLoanForm(loan).trial())
        XCTAssertNotNil(again.payoffNote)
        try await change(c, try PlanLoanForm(loan).request())
        var s = PlanSettingsForm(d, year: year)
        let years = d.settings.years
        s.cushion = "123"; s.fund = d.follow.funds.first?.id
        try await change(c, try s.request())
        d = try await desk()
        XCTAssertEqual(d.settings.loan, loan)
        XCTAssertEqual(d.settings.cushion, 12300)
        XCTAssertNotNil(d.followsNote)
        for (y, setup) in years where y != String(year) { XCTAssertEqual(d.settings.years[y], setup) }
        s = PlanSettingsForm(d, year: year)
        s.fund = nil
        try await change(c, try s.request())

        try await change(c, try CashChange.check(on: try XCTUnwrap(Day.date(d.page.today)), loan: false, "5,000"))
        d = try await desk()
        let check = try XCTUnwrap(d.checks.last)
        XCTAssertEqual(check.cents, 500_000)
        XCTAssertNotNil(d.soFar(year))
        try await change(c, CashChange.delete(check))
        try await change(c, try CashChange.price("ACME", "99.5"))
        d = try await desk(CashDesk.path(drop: 30))
        XCTAssertEqual(d.stocks.first?.price, 99.5)

        let last = d.lastYear
        try await change(c, CashChange.addYear(after: last))
        d = try await desk()
        XCTAssertEqual(d.lastYear, last + 1)
        try await change(c, CashChange.removeYear(last + 1))

        var p = ProjectForm()
        p.name = "Made-up shed"
        XCTAssertTrue(p.paste("Wood\t100\nRoof\t50.25"))
        try await change(c, try p.request())
        func shed() async throws -> Project? { (try await c.send("GET", "/projects") as ProjectsPage).projects.first { $0.name == "Made-up shed" } }
        let made = try await shed()
        XCTAssertEqual(made?.cents, 15025)
        var q = ProjectForm(made)
        q.lines[0].done = true
        try await change(c, try q.request())
        let now = try await shed()
        XCTAssertEqual(now?.items.map(\.done), [true, false])
        try await change(c, try XCTUnwrap(now).delete)
        let gone = try await shed()
        XCTAssertNil(gone)

        try await change(c, CashChange.removeLoan)
        try await change(c, try CashPlanFile(file).load(replace: true))
        d = try await desk()
        XCTAssertEqual(d.events.count, count)
        XCTAssertEqual(d.settings.loan, loan)
    }

    /// What the Mac app's import page sends, for one made-up file that is undone again.
    private func importFile(_ c: Client) async throws {
        let csv = "Date,Description,Amount\n03/05/2026,Grocer,-12.50\n03/06/2026,Pay,100.00\nsoon,Broken,-1.00\n"
        func send(_ choices: ImportChoices, _ id: Int) async throws -> ImportPreview { try await c.send("POST", "/imports/\(id)/preview", body: choices.body) }
        var p: ImportPreview = try await c.upload("/imports", filename: "Zebra \"77\" checking.csv", Data(csv.utf8))
        XCTAssertEqual(p.totals.new, 2)
        XCTAssertEqual(p.unreadable.count, 1)
        var choices = ImportChoices()
        let place = try XCTUnwrap(p.accounts.first), s = try XCTUnwrap(p.sections.first)
        XCTAssertTrue(place.hint.contains("77"))
        choices.create("Zebra checking", kind: "checking", for: place.hint)
        choices.sign("flipped", for: place.hint)
        p = try await send(choices, p.id)
        XCTAssertEqual(p.transactions.map(\.cents).sorted(), [-10000, 1250])
        XCTAssertNil(p.accounts[0].swap(choices).sign)
        choices.sign(nil, for: place.hint)
        choices.setDateOrder("dmy", s)
        p = try await send(choices, p.id)
        XCTAssertEqual(p.transactions.map(\.date).sorted(), ["2026-05-03", "2026-06-03"])
        choices.setColumn("memo", 1, p.sections[0])
        choices.tick(try XCTUnwrap(p.tabs.first { $0.kind == .new }?.lines.first { $0.title == "Grocer" }), false)
        p = try await send(choices, p.id)
        XCTAssertEqual(p.importTitle, "Import 1 transaction")
        let added: ImportSummary = try await c.send("POST", "/imports/\(p.id)/commit", body: choices.body)
        XCTAssertEqual(added.text, "1 transaction")
        let past: [PastImport] = try await c.send("GET", "/imports")
        let mine = try XCTUnwrap(past.first)
        XCTAssertEqual(mine.id, p.id)
        try await change(c, mine.undo)
        let after: [PastImport] = try await c.send("GET", "/imports")
        XCTAssertTrue(after[0].isUndone)
        let left: ImportPreview = try await c.upload("/imports", filename: "b.csv", Data(csv.utf8))
        _ = try await c.data("DELETE", "/imports/\(left.id)")
    }

    /// The load-ahead against the real server, through a session of its own.
    @MainActor private func loadAhead(_ c: Client, today: String) async throws {
        let answers = Answers(), defaults = freshDefaults(), saved = freshSaved()
        defaults.set(c.server, forKey: "server")
        let session = Session(tokens: FakeTokens(c.token), defaults: defaults, saved: saved, transport: answers.transport)
        func visit() async {
            let loader = Loader<CashPage>()
            await loader.load("/cash", session)
            XCTAssertEqual(loader.status, .fine)
            await session.ahead.task?.value
        }
        func check<T: Decodable>(_ path: String, _: T.Type) throws {
            let copy = try XCTUnwrap(saved.read(path), path)
            XCTAssertNotNil(copy.tag, path)
            _ = try Client.decode(copy.data) as T
        }

        await visit()
        let accounts = Ahead.openAccounts(in: saved)
        XCTAssertEqual(accounts.count, 6)
        for (range, _) in Overview.ranges { try check(Overview.path(range: range), Overview.self) }
        try check("/retirement", RetirementPage.self)
        try check("/cash", CashPage.self)
        try check("/holdings", Holdings.self)
        try check("/checkin", Checkin.self)
        try check("/changes?by=month", Changes.self)
        try check("/changes?by=year", Changes.self)
        for id in accounts { try check("/accounts/\(id)", AccountDetail.self) }
        XCTAssertTrue(try answers.take().allSatisfy { $0.body != nil })

        let card = try XCTUnwrap((Client.decode(try XCTUnwrap(saved.read("/overview?range=all")).data) as Overview).accounts.first { $0.name == "Travel card" })
        await Loader<AccountDetail>().load(card.path, session)
        await session.ahead.task?.value
        for path in Ahead.ranges(of: card.id) { try check(path, AccountDetail.self) }
        _ = try answers.take()

        session.refresh()
        await visit()
        let again = try answers.take()
        XCTAssertEqual(again.count, 11 + accounts.count)
        XCTAssertEqual(again.filter { $0.body != nil || $0.status != nil }.map(\.path), [])

        let _: Done = try await c.send("POST", "/accounts/\(card.id)/balances", body: NewBalance(cents: -123_456, date: today))
        session.refresh()
        await visit()
        let changed = Set(try answers.take().filter { $0.body != nil }.map(\.path))
        XCTAssertTrue(changed.isSuperset(of: Overview.ranges.map { Overview.path(range: $0.0) } + ["/checkin", card.path]), "\(changed)")
        XCTAssertTrue(changed.isDisjoint(with: ["/holdings"] + accounts.filter { $0 != card.id }.map { "/accounts/\($0)" }), "\(changed)")
    }
}
