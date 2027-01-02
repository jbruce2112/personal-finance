import Foundation

// The cash plan as the Mac app edits it: the page itself, and everything behind it that can be changed.

struct CashDesk: Decodable {
    struct Event: Decodable, Identifiable, Equatable {
        let id: Int
        let date, kind, name: String
        let cents: Int?
        let key: String?
        let shares, keep: Double?
        let project_id: Int?
    }
    struct Check: Decodable, Identifiable, Equatable {
        /// Below zero for one that comes from an account.
        let id: Int
        let date, of: String
        let cents: Int
        let planned: Int?
        let from: String?
        let accountId: Int?
        var gap: Int { cents - (planned ?? cents) }
        /// Far enough off that an event is probably missing.
        var isMissing: Bool { of == "fund" && abs(gap) >= 100_000 }
    }
    struct Stock: Decodable { let key, symbol: String; let price: Double? }
    struct Loan: Decodable, Equatable {
        let name: String
        let cents: Int
        let date: String
        let rate: Double
        let payment: Int
        let paymentName, next: String
        let number: Int
    }
    struct Terms: Decodable { let rate: Double; let payment, day: Int }
    struct Fund: Decodable { let accountId: Int; let key: String?; let label, since, asOf: String }
    struct Owed: Decodable { let accountId: Int; let label, since, asOf: String; let terms: Terms? }
    struct FundChoice: Decodable, Identifiable { let accountId: Int; let key: String?; let label: String; let cents: Int?; var id: PlanLink { .init(accountId: accountId, key: key) } }
    struct LoanChoice: Decodable, Identifiable { let accountId: Int; let label: String; var id: PlanLink { .init(accountId: accountId, key: nil) } }
    struct Follow: Decodable { let fund: Fund?; let loan: Owed?; let funds: [FundChoice]; let loans: [LoanChoice] }
    struct Start: Decodable { let date: String; let cents: Int }
    struct Settings: Decodable { let start: Start?; let cushion: Int; let loan: Loan?; let years: [String: JSONValue] }

    let page: CashPage
    let settings: Settings
    let follow: Follow
    let events: [Event]
    let checks: [Check]
    let stocks: [Stock]
    let projects: [Project]

    private enum Keys: String, CodingKey { case settings, follow, events, checks, stocks, projects }
    init(from decoder: Decoder) throws {
        page = try CashPage(from: decoder)
        let c = try decoder.container(keyedBy: Keys.self)
        settings = try c.decode(Settings.self, forKey: .settings)
        follow = try c.decode(Follow.self, forKey: .follow)
        events = try c.decode([Event].self, forKey: .events)
        checks = try c.decode([Check].self, forKey: .checks)
        stocks = try c.decode([Stock].self, forKey: .stocks)
        projects = try c.decode([Project].self, forKey: .projects)
    }
}

/// An account, or one holding in it.
struct PlanLink: Hashable { let accountId: Int; let key: String? }

extension Day {
    /// Without its year, such as Feb 1.
    static func short(_ iso: String) -> String { String(label(iso).prefix { $0 != "," }) }
}

// What the page says.

extension CashDesk {
    var thisYear: Int { Int(page.today.prefix(4)) ?? 0 }
    var firstYear: Int { page.years.first?.year ?? thisYear }
    var lastYear: Int { page.years.last?.year ?? thisYear }
    /// Only the last year can go, and only before it starts.
    var canRemoveYear: Bool { lastYear > firstYear && lastYear > thisYear }
    var removeYearTitle: String {
        let n = events.filter { $0.date.hasPrefix(String(lastYear)) }.count
        return n == 0 ? "Remove \(lastYear)" : "Remove \(lastYear) and Its \(n) \(n == 1 ? "Event" : "Events")"
    }
    /// Real balances can't be in the future, so a later year compares this one. There are none before the plan starts.
    func realYear(_ shown: Int?) -> CashPage.Year? { page.years.last { $0.year <= min(shown ?? thisYear, thisYear) } }
    /// Whether there's still a balance to type, because no account gives it.
    var typesBalances: Bool { follow.fund == nil || (settings.loan != nil && follow.loan == nil) }

    var followsNote: String? {
        let parts = [follow.fund.map { "The balance follows \($0.label), last updated \(Day.label($0.asOf))." }, follow.loan.map { "The loan follows \($0.label), last updated \(Day.label($0.asOf))." }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
    var missingPrices: [Stock] { stocks.filter { $0.price == nil } }
    var whatIfTitle: String { "What if \(stocks.map(\.symbol).joined(separator: " and ")) is" }
    func dropLabel(_ drop: Int) -> String {
        if drop > 0 { return "Down \(drop)%" }
        guard stocks.count == 1, let p = stocks[0].price else { return "Today" }
        return "Today, \(PlanMoney.price(p))"
    }
    static let drops = [0, 10, 20, 30]
    static func path(drop: Int) -> String { drop == 0 ? "/cash" : "/cash?drop=\(Double(drop) / 100)" }

    func checks(in year: Int) -> [Check] { checks.filter { $0.date.hasPrefix(String(year)) } }
    /// How far the real balances are from what the events add up to.
    func soFar(_ year: Int) -> String? {
        let off = checks(in: year).filter { $0.of == "fund" }.reduce(0) { $0 + $1.gap }
        return off == 0 ? nil : "So far you have \(PlanMoney.whole(abs(off))) \(off < 0 ? "less" : "more") than the events add up to."
    }
    func biggestGap(_ year: Int) -> String? {
        let fund = checks(in: year).filter { $0.of == "fund" }
        guard fund.count > 1, let w = fund.max(by: { abs($0.gap) < abs($1.gap) }), w.gap != 0 else { return nil }
        return "The biggest gap is \(PlanMoney.whole(abs(w.gap))) on \(Day.short(w.date))."
    }

    /// An event someone entered, which can be changed and moved.
    func event(_ r: CashPage.Row) -> Event? { r.isCheck || r.isLoanCheck || r.kind == "initial" || r.kind == "scheduled" ? nil : events.first { $0.id == r.id } }
    func note(_ r: CashPage.Row, in y: CashPage.Year) -> String? {
        switch r.kind {
        case "initial": y.year > firstYear ? "Carried over from \(y.year - 1)" : nil
        case "project": "Cost from Projects"
        default: r.note
        }
    }
    func loanLabel(_ y: CashPage.Year) -> (title: String, value: String)? {
        guard let loan = settings.loan, let a = y.loanStart, a != 0 else { return nil }
        return (loan.name, "\(PlanMoney.whole(a)) → \((y.loanEnd ?? 0) == 0 ? "paid off" : PlanMoney.whole(y.loanEnd))")
    }

    /// Below the chart of all the years.
    var allNotes: [CashPage.Note] {
        var out: [CashPage.Note] = []
        if let payoff = page.payoff, let loan = settings.loan { out.append(.init(kind: .good, text: "\(loan.name) is paid off on \(Day.label(payoff)). After that, its payments stay in the fund.")) }
        if let y = page.years.first(where: { $0.target != nil }) { out += page.notes(y).filter { $0.kind == .target } }
        return out
    }
}

// Moving an event to another place in the year. The same rules as web/src/drop.ts.

enum PlanDrop {
    private static let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    /// Days since 1970.
    private static func day(_ iso: String) -> Int {
        let p = iso.split(separator: "-").compactMap { Int($0) }
        let d = calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))!
        return Int((d.timeIntervalSince1970 / 86400).rounded())
    }
    private static func parts(_ day: Int) -> DateComponents { calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: Double(day) * 86400)) }
    private static func monthLength(_ c: DateComponents) -> Int { calendar.range(of: .day, in: .month, for: calendar.date(from: DateComponents(year: c.year, month: c.month))!)!.count }

    /// The date for row `i` of a year when it's dropped above row `gap`, or nil when that's where it is.
    /// It keeps its day of the month in the nearest month that fits between the rows around it. When none does, it takes the closest day between them.
    static func date(_ rows: [(date: String, kind: String)], _ i: Int, gap: Int, today: String) -> String? {
        guard gap >= 1, gap <= rows.count, gap != i, gap != i + 1, rows.indices.contains(i) else { return nil }
        let above = rows[gap - 1], below = gap < rows.count ? day(rows[gap].date) : nil, from = rows[i].date, was = day(from), want = Int(from.suffix(2))!
        let last = below ?? day("\(from.prefix(4))-12-31"), before = day(above.date), now = day(today)
        // A real balance already has its whole day in it. And what hasn't happened yet doesn't go in the past, if there's a choice.
        let open = before + (above.kind == "check" || above.kind == "loan" ? 1 : 0)
        let first = min(last, now > open && now <= last ? now : open)
        let days = (first...last).map { t -> (t: Int, off: Int) in let c = parts(t); return (t, abs(c.day! - min(want, monthLength(c)))) }
        // On a neighbor's own day it could end up on the other side of it, so that's only for a day that matches.
        let clear = days.filter { $0.off == 0 || ($0.t != before && $0.t != below) }
        let best = (clear.isEmpty ? days : clear).reduce(nil as (t: Int, off: Int)?) { a, b in
            guard let a else { return b }
            return b.off < a.off || (b.off == a.off && abs(b.t - was) < abs(a.t - was)) ? b : a
        }!
        let c = parts(best.t)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
}

extension CashPage.Year {
    func dropDate(_ i: Int, gap: Int, today: String) -> String? { PlanDrop.date(rows.map { ($0.date, $0.kind) }, i, gap: gap, today: today) }
    /// Where the arrow keys take a held row: one place up or down, over its own.
    func step(_ i: Int, from gap: Int?, by step: Int) -> Int {
        var g = (gap ?? (step < 0 ? i : i + 1)) + step
        if g == i || g == i + 1 { g = step < 0 ? i : i + 1 }
        return g >= 1 && g <= rows.count ? g : gap ?? i
    }
}

// What the sheets send.

private func dollars(_ cents: Int?) -> String { cents.map { $0 % 100 == 0 ? String($0 / 100) : String(format: "%.2f", Double($0) / 100) } ?? "" }
private func typedPercent(_ x: Double) -> String { Money.plain(x * 100, digits: 6) }
private func amount(_ text: String, _ what: String = "an amount") throws -> Int {
    guard let c = Money.cents(text) else { throw Problem(message: "Enter \(what) in dollars.") }
    return c
}
private func share(_ text: String, _ what: String) throws -> JSONValue {
    guard let n = Money.number(text), (0...100).contains(n) else { throw Problem(message: "Enter \(what) as a percentage, from 0 to 100.") }
    return .number((n * 1e6).rounded() / 1e8)
}
private func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

enum CashChange {
    static func start(on date: Date, _ balance: String) throws -> Change { Change(method: "PUT", path: "/cash/settings", body: ["start": ["date": .text(Day.iso(date)), "cents": .int(try amount(balance, "the balance"))]]) }
    static func move(_ id: Int, to date: String) -> Change { Change(method: "PUT", path: "/cash/events/\(id)/date", body: ["date": .text(date)]) }
    static func delete(_ e: CashDesk.Event) -> Change { Change(method: "DELETE", path: "/cash/events/\(e.id)") }
    static func delete(_ c: CashDesk.Check) -> Change { Change(method: "DELETE", path: "/cash/checks/\(c.id)") }
    static func addYear(after last: Int) -> Change { Change(method: "POST", path: "/cash/years", body: ["year": .int(last + 1)]) }
    static func removeYear(_ year: Int) -> Change { Change(method: "DELETE", path: "/cash/years/\(year)") }
    static let removeLoan = Change(method: "PUT", path: "/cash/settings", body: ["loan": nil])
    static func price(_ symbol: String, _ text: String) throws -> Change {
        guard let p = Money.number(text), p > 0 else { throw Problem(message: "Enter a price in dollars.") }
        return Change(method: "PUT", path: "/cash/price", body: ["symbol": .text(symbol), "price": .number(p)])
    }
    static func check(on date: Date, loan: Bool, _ text: String) throws -> Change {
        Change(method: "POST", path: "/cash/checks", body: ["date": .text(Day.iso(date)), "of": loan ? "loan" : "fund", "cents": .int(try amount(text, "the balance"))])
    }
}

/// A cash plan that this app or the web app saved to a file.
struct CashPlanFile: Identifiable {
    let id = UUID()
    let plan: JSONValue
    let events: Int
    init(_ data: Data) throws {
        guard case .object(let o)? = try? JSONDecoder().decode(JSONValue.self, from: data), case .object(let plan)? = o["cashPlan"] else {
            throw Problem(message: "That isn’t a cash plan file. Balances go on the Import files page.")
        }
        self.plan = .object(plan)
        if case .list(let l)? = plan["events"] { events = l.count } else { events = 0 }
    }
    func load(replace: Bool) -> Change { Change(method: "POST", path: "/cash/import", body: ["cashPlan": plan, "replace": .bool(replace)]) }
    var question: String { "The file’s \(events) \(events == 1 ? "event" : "events"), loan, projects and real balances take the place of everything on this page. To keep what you have now, save it to a file first." }
    var done: String { "Cash plan loaded, with \(events) \(events == 1 ? "event" : "events")." }
}

/// A new event, or changes to one.
struct EventForm: Equatable {
    /// What a new event starts from, such as a gap between the plan and a real balance.
    struct Fill: Equatable { var date: String? = nil; var cents: Int? = nil; var projectId: Int? = nil }
    enum Tab: String, CaseIterable, Identifiable {
        case amount, vest, loan, project, move
        var id: Self { self }
        var label: String {
            switch self {
            case .amount: "Amount"
            case .vest: "Stock vest"
            case .loan: "Loan"
            case .project: "Project"
            case .move: "Between funds"
            }
        }
    }
    let old: CashDesk.Event?
    var tab: Tab
    var isOut: Bool
    /// A loan payment that covers interest, instead of an extra one.
    var hasInterest: Bool
    var date: Date
    var name: String
    var amountText: String
    var symbol: String
    var shares: String
    var keep: String
    var projectId: Int?
    var months = "1"

    init(_ d: CashDesk, year: Int, event e: CashDesk.Event? = nil, fill: Fill = Fill()) {
        old = e
        let kind = e?.kind ?? (fill.projectId == nil ? "amount" : "project"), cents = e?.cents ?? fill.cents
        tab = kind == "extra" || kind == "payment" ? .loan : Tab(rawValue: kind) ?? .amount
        isOut = (cents ?? -1) < 0
        hasInterest = kind == "payment"
        date = Day.date(e?.date ?? fill.date ?? (year == d.thisYear ? d.page.today : "\(year)-01-01")) ?? .now
        name = e?.name ?? ""
        amountText = dollars(cents.map(abs))
        symbol = d.stocks.first { $0.key == e?.key }?.symbol ?? d.stocks.first?.symbol ?? ""
        shares = e?.shares.map { Money.plain($0) } ?? ""
        keep = (e?.keep ?? d.events.last { $0.kind == "vest" }?.keep).map(typedPercent) ?? ""
        projectId = e?.project_id ?? fill.projectId
    }

    var title: String { old.map { "Edit \($0.name)" } ?? "Add an Event" }
    var kind: String { tab == .loan ? (hasInterest ? "payment" : "extra") : tab.rawValue }
    var namePrompt: String { tab == .vest ? "RSU" : tab == .loan ? (hasInterest ? "Loan payment" : "Extra loan payment") : "" }
    /// A project has one date, and what's there already is changed one at a time.
    var canRepeat: Bool { old == nil && tab != .project }
    /// The kinds there's something to choose from for.
    func tabs(_ d: CashDesk) -> [Tab] {
        Tab.allCases.filter { t in
            switch t {
            case .loan: d.settings.loan != nil || tab == .loan
            case .move: d.page.years.contains { $0.side != nil } || tab == .move
            case .project: !d.projects.isEmpty || tab == .project
            default: true
            }
        }
    }
    func projects(_ d: CashDesk) -> [Project] { d.projects.filter { $0.id == old?.project_id || (!$0.done && $0.eventId == nil) } }

    func event() throws -> [String: JSONValue] {
        let b: [String: JSONValue] = ["date": .text(Day.iso(date)), "kind": .text(kind)]
        switch tab {
        case .project:
            guard let projectId else { throw Problem(message: "Choose a project.") }
            return b.merging(["projectId": .int(projectId)]) { $1 }
        case .vest:
            guard let n = Money.number(shares), n > 0 else { throw Problem(message: "Enter the number of shares.") }
            return b.merging(["name": .text(trimmed(name)), "symbol": .text(trimmed(symbol)), "shares": .number(n), "keep": try share(keep, "what you keep after tax")]) { $1 }
        default:
            let c = abs(try amount(amountText))
            return b.merging(["name": .text(trimmed(name)), "cents": .int(tab == .amount && isOut ? -c : c)]) { $1 }
        }
    }
    func request() throws -> Change {
        var b = try event()
        if tab == .amount, trimmed(name).isEmpty { throw Problem(message: "Say what it’s for.") }
        if canRepeat {
            guard let n = Int(trimmed(months)), (1...120).contains(n) else { throw Problem(message: "Repeat for 1 to 120 months.") }
            b["months"] = .int(n)
        }
        return Change(method: old == nil ? "POST" : "PUT", path: old.map { "/cash/events/\($0.id)" } ?? "/cash/events", body: .object(b))
    }
    /// What to ask the server while it's being typed. Nil while something is missing.
    func trial() -> JSONValue? {
        guard var b = try? event() else { return nil }
        if tab == .amount, trimmed(name).isEmpty { b["name"] = "New event" }
        var out: [String: JSONValue] = ["event": .object(b)]
        if let old { out["id"] = .int(old.id) }
        return .object(out)
    }
}

/// What a change would do, before it's saved.
struct CashTry: Decodable {
    struct Low: Decodable { let date: String; let cents: Int }
    struct Year: Decodable { let year: Int; let before, after: Low? }
    struct Event: Decodable { let cents, balance: Int; let price: Double?; let notNeeded: Bool? }
    let payoff: String?
    let event: Event?
    let years: [Year]

    func note(_ f: EventForm) -> String? {
        guard let event else { return nil }
        var out = f.tab == .vest && event.price == nil ? ["There is no price for this ticker yet, so it counts as $0."] : []
        out.append(event.notNeeded == true ? "The loan is already paid off by then." : "\(PlanMoney.whole(event.cents)), leaving \(PlanMoney.whole(event.balance)).")
        if let y = years.first(where: { String($0.year) == Day.iso(f.date).prefix(4) }), let after = y.after {
            if let b = y.before, b.cents != after.cents {
                out.append("The lowest point in \(y.year) goes from \(PlanMoney.whole(b.cents)) to \(PlanMoney.whole(after.cents)), on \(Day.short(after.date)).")
            } else { out.append("The lowest point in \(y.year) stays at \(PlanMoney.whole(after.cents)).") }
        }
        return out.joined(separator: " ")
    }
    var payoffNote: String? { payoff.map { "With this plan, it’s paid off on \(Day.label($0))." } }
}

/// The loan the plan pays off.
struct PlanLoanForm: Equatable {
    let isNew: Bool
    var name, cents, rate, payment, paymentName, number: String
    var date, next: Date

    init(_ l: CashDesk.Loan?, now: Date = .now) {
        isNew = l == nil
        name = l?.name ?? ""
        cents = dollars(l?.cents)
        rate = l.map { typedPercent($0.rate) } ?? ""
        payment = dollars(l?.payment)
        paymentName = l?.paymentName ?? "Loan payment"
        number = String(l?.number ?? 1)
        date = l.flatMap { Day.date($0.date) } ?? now
        next = l.flatMap { Day.date($0.next) } ?? now
    }
    var canSave: Bool { ![name, cents, paymentName].contains { trimmed($0).isEmpty } }
    func request() throws -> Change {
        let owed = try amount(cents, "the principal"), r = try share(rate, "the rate"), p = try amount(payment, "the payment")
        guard let n = Int(trimmed(number)), (1...10000).contains(n) else { throw Problem(message: "Enter the payment’s number, from 1 to 10000.") }
        return Change(method: "PUT", path: "/cash/settings", body: ["loan": [
            "name": .text(trimmed(name)), "cents": .int(owed), "date": .text(Day.iso(date)), "rate": r, "payment": .int(p), "paymentName": .text(trimmed(paymentName)), "next": .text(Day.iso(next)), "number": .int(n),
        ]])
    }
    func trial() -> JSONValue? { canSave ? (try? request())?.body : nil }
}

extension CashDesk.Owed {
    /// The account has its own rate and payment, so they aren't typed here.
    var termsNote: String? { terms.map { "Its rate, payment and day of the month come from \(label): \(PlanMoney.exact($0.payment)) on day \($0.day), at \(typedPercent($0.rate))%. Change them there." } }
}

/// The plan's start, its accounts, and the setup of one year.
struct PlanSettingsForm {
    enum Goal: Hashable { case none, other, project(Int) }
    let year: Int
    private let years: [String: JSONValue]
    private let wasFund, wasOwed: PlanLink?
    private let projects: [Project]
    var date: Date
    var start, cushion, main, side, goalName, goalCost: String
    var fund, owed: PlanLink?
    var goal: Goal

    init(_ d: CashDesk, year: Int) {
        self.year = year
        let y = d.page.years.first { $0.year == year }, t = y?.target
        years = d.settings.years
        projects = d.projects
        date = d.settings.start.flatMap { Day.date($0.date) } ?? .now
        start = dollars(d.settings.start?.cents)
        cushion = dollars(d.settings.cushion)
        main = y?.main ?? ""
        side = y?.side ?? ""
        wasFund = d.follow.fund.map { PlanLink(accountId: $0.accountId, key: $0.key) }
        wasOwed = d.follow.loan.map { PlanLink(accountId: $0.accountId, key: nil) }
        fund = wasFund
        owed = wasOwed
        var linked: Project?
        if case .object(let o)? = d.settings.years[String(year)], case .object(let g)? = o["target"], case .int(let id)? = g["projectId"] { linked = d.projects.first { $0.id == id } }
        goal = linked.map { .project($0.id) } ?? (t == nil ? .none : .other)
        goalName = linked == nil ? t?.name ?? "" : ""
        goalCost = linked == nil ? dollars(t?.cents) : ""
    }

    private var project: Project? { if case .project(let id) = goal { projects.first { $0.id == id } } else { nil } }
    /// The finished ones are out, unless it's the one that was chosen.
    var choices: [Project] { projects.filter { !$0.done || .project($0.id) == goal } }
    var fundNote: String { fund == nil ? "Choose an account, or one holding in it, and you won’t have to type its balance here." : "Whenever you update it, the plan carries on from the real figure. Balances you typed before stay as they are." }
    var goalNote: String? {
        guard let p = project else { return nil }
        let isIn = p.done || (p.date.flatMap { Int($0.prefix(4)) }.map { $0 <= year } ?? false)
        return isIn ? "This project is done or has a date in the plan, so its cost is already in the balance." : "Its cost, \(PlanMoney.whole(p.cents)), comes from Projects."
    }
    var canSave: Bool { !trimmed(start).isEmpty && !trimmed(main).isEmpty && (goal != .other || !trimmed(goalName).isEmpty) }

    func request() throws -> Change {
        var target = JSONValue.null
        if let p = project { target = ["name": .text(p.name), "cents": .int(p.cents), "projectId": .int(p.id)] }
        else if goal == .other { target = ["name": .text(trimmed(goalName)), "cents": .int(abs(try amount(goalCost, "the cost")))] }
        let second = trimmed(side)
        var all = years
        all[String(year)] = ["main": .text(trimmed(main)), "side": second.isEmpty ? .null : .text(second), "target": target]
        var b: [String: JSONValue] = [
            "start": ["date": .text(Day.iso(date)), "cents": .int(try amount(start, "the balance"))],
            "cushion": .int(try amount(trimmed(cushion).isEmpty ? "0" : cushion, "the cushion")), "years": .object(all),
        ]
        if fund != wasFund || owed != wasOwed {
            b["follow"] = [
                "fund": fund.map { ["accountId": .int($0.accountId), "key": $0.key.map { .text($0) } ?? .null] } ?? .null,
                "loan": owed.map { ["accountId": .int($0.accountId)] } ?? .null,
            ]
        }
        return Change(method: "PUT", path: "/cash/settings", body: .object(b))
    }
}

/// The cash plan with the stock price down. An answer counts only under the choice it was worked out for.
struct CashWhatIf {
    /// The choice on screen, as a percentage off.
    private(set) var drop = 0
    /// Why the last choice couldn't be worked out.
    private(set) var error: String?
    private var answer: (drop: Int, desk: CashDesk)?
    /// The last choice there was an answer for, which is where a failed one goes back to.
    private var good = 0

    var plan: CashDesk? { answer.flatMap { drop > 0 && $0.drop == drop ? $0.desk : nil } }
    mutating func choose(_ new: Int) {
        drop = new
        error = nil
        if new == 0 { good = 0; answer = nil }
    }
    mutating func answered(_ desk: CashDesk, for asked: Int) {
        guard asked == drop else { return }
        answer = (asked, desk)
        good = asked
    }
    mutating func failed(_ message: String, for asked: Int) {
        guard asked == drop else { return }
        error = message
        if answer?.drop != asked { drop = good }
    }
}
