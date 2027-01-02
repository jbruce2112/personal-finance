import Foundation

/// The year's cash plan. The server does the sums; this only says what they mean.
struct CashPage: Decodable {
    struct Row: Decodable {
        /// initial, amount, project, vest, payment, extra, move, scheduled, check or loan. The last two are real balances, of the fund and of the loan.
        let kind: String
        /// Of the event, for the rows that are one.
        let id: Int?
        let date: String
        let name: String
        let cents: Int
        let balance: Int
        /// What's been put in since the plan started.
        let saved: Int?
        /// The account a real balance came from.
        let from: String?
        let loan: Int?
        let side: Int
        let interest: Int?
        let paysOff: Bool?
        let notNeeded: Bool?
        let shares: Double?
        let keep: Double?
        let price: Double?
        let planned: Int?

        var isCheck: Bool { kind == "check" }
        var isLoanCheck: Bool { kind == "loan" }
        var isOut: Bool { !isCheck && cents < 0 }
        var isIn: Bool { !isCheck && cents > 0 }
        /// The first row and a real balance of the loan move no money.
        var hasAmount: Bool { !isLoanCheck && kind != "initial" }
        /// One of four icons, as in the web app: money in, money out, a project or a loan payment. The first row and real balances have none.
        var symbol: String? {
            switch kind {
            case "check", "loan", "initial": nil
            case "scheduled", "payment", "extra": "creditcard"
            case "project": "house"
            default: cents < 0 ? "minus" : "plus"
            }
        }
        var note: String? {
            if isLoanCheck { return "Plan said \(PlanMoney.whole(planned))" + (loan.map { ", really \(PlanMoney.whole($0))" } ?? "") }
            if let planned { return "Plan said \(PlanMoney.whole(planned))" }
            if let shares, let keep { return price == nil ? "\(PlanMoney.quantity(shares)) shares, no price yet" : "\(PlanMoney.quantity(shares)) shares × \(PlanMoney.price(price)) × \(percent(keep, digits: 0))" }
            if notNeeded == true { return "The loan is already paid off" }
            let parts = [interest.map { "\(PlanMoney.whole($0)) interest" }, paysOff == true ? "pays off the loan" : nil].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: ", ")
        }
    }
    struct Low: Decodable, Equatable { let date: String; let cents: Int; let name: String }
    struct Under: Decodable {
        let count: Int
        let first: String
        /// Already below the cushion, before anything else happens. An older server leaves it out.
        let today: Bool?

        func note(cushion: Int) -> String {
            func events(_ n: Int) -> String { "\(n) \(n == 1 ? "event" : "events")" }
            guard today == true else { return "Below your \(PlanMoney.whole(cushion)) cushion after \(events(count)), first on \(Day.label(first))." }
            return "Below your \(PlanMoney.whole(cushion)) cushion today\(count > 1 ? ", and after \(events(count - 1)) still to come" : "")."
        }
    }
    struct Target: Decodable { let name: String; let cents: Int }
    struct Year: Decodable, Identifiable {
        let year: Int
        let main: String
        let side: String?
        let target: Target?
        let start: Int
        let end: Int
        let saved: Int
        let loanStart: Int?
        let loanEnd: Int?
        let sideEnd: Int
        let low: Low
        /// The lowest point from today on, in the year that today is in.
        let ahead: Low?
        let under: Under?
        let rows: [Row]
        var id: Int { year }
        var lowest: Low { ahead ?? low }

        /// What the plan says the fund, or the loan, is at the end of a day in this year.
        func planned(on date: String, loan: Bool) -> Int? {
            let r = rows.last { $0.date <= date }
            return loan ? r?.loan : r?.balance
        }
        /// Whether the next row is in another month, which is where the list has a line.
        func endsMonth(_ i: Int) -> Bool { i + 1 < rows.count && rows[i].date.prefix(7) != rows[i + 1].date.prefix(7) }
        /// Where the lowest point is in the list. A real balance replaces what the plan said for that day.
        var lowestRow: Int? { rows.lastIndex { !$0.isLoanCheck && $0.date == lowest.date && $0.balance == lowest.cents } }
    }
    struct Loan: Decodable { let name: String; let date: String }
    struct Settings: Decodable { let start: Start?; let cushion: Int; let loan: Loan? }
    struct Start: Decodable { let date: String }
    /// An account the plan reads its balance from, so it isn't typed here.
    struct Followed: Decodable { let label: String; let asOf: String }
    struct Follow: Decodable { let fund: Followed? }

    let today: String
    let settings: Settings
    let years: [Year]
    let payoff: String?
    /// An older server leaves it out.
    let follow: Follow?

    /// The year that was picked. Otherwise this year while it has events left, then the next one.
    func year(_ picked: Int?) -> Year? {
        let now = Int(today.prefix(4)) ?? 0
        return years.first { $0.year == picked }
            ?? years.first { y in y.year >= now && y.rows.contains { $0.date >= today && $0.kind != "initial" } }
            ?? years.last
    }
}

struct NewCheck: Encodable, Equatable { let date: String; let of: String; let cents: Int }

// What the cash plan's page says.

extension CashPage {
    /// A sentence under the chart.
    struct Note: Equatable {
        enum Kind { case bad, good, target }
        let kind: Kind
        let text: String
    }
    struct Line: Equatable { let title: String; let amount: String }
    /// What there is to do about real balances.
    enum Offer: Equatable {
        /// The plan follows an account, so its balance is updated like any other.
        case update(String)
        case compare
    }

    func notes(_ y: Year) -> [Note] {
        var notes: [Note] = []
        let cushion = settings.cushion
        if y.year >= Int(today.prefix(4)) ?? 0, cushion > 0 {
            if let u = y.under {
                notes.append(Note(kind: .bad, text: u.note(cushion: cushion)))
            } else {
                notes.append(Note(kind: .good, text: "Stays above your \(PlanMoney.whole(cushion)) cushion\(y.ahead == nil ? " all year" : " for the rest of the year")."))
            }
        }
        if let t = y.target {
            let left = t.cents - y.end
            notes.append(Note(kind: .target, text: left > 0 ? "\(t.name) costs \(PlanMoney.whole(t.cents)), which is \(PlanMoney.whole(left)) more than \(y.year) ends with." : "\(y.year) ends with enough for \(t.name), with \(PlanMoney.whole(-left)) to spare."))
        }
        if let payoff, let loan = settings.loan, payoff.hasPrefix(String(y.year)) { notes.append(Note(kind: .good, text: "\(loan.name) is paid off on \(Day.label(payoff)).")) }
        return notes
    }
    /// Nil when the year starts without a loan.
    func loanLine(_ y: Year) -> Line? {
        guard let loan = settings.loan, let owed = y.loanEnd, y.loanStart != 0 else { return nil }
        return Line(title: "\(loan.name) at the end", amount: owed == 0 ? "Paid off" : PlanMoney.whole(owed))
    }
    /// Nil for a year that hasn't begun, because real balances can't be in the future.
    func offer(_ y: Year) -> Offer? {
        if let fund = follow?.fund { return .update("The plan follows \(fund.label), last updated \(Day.label(fund.asOf))") }
        return "\(y.year)-01-01" <= today ? .compare : nil
    }
    /// Below the cushion.
    func isLow(_ r: Row) -> Bool { r.balance < settings.cushion }
}

extension CashPage.Row {
    var subtitle: String { [Day.label(date), note].compactMap { $0 }.joined(separator: " · ") }
}

extension CashPage.Year {
    /// One for each event, and one that carries the balance to the end of the year.
    var balances: [DayAmount] {
        (rows.map { ($0.date, $0.balance) } + [("\(year)-12-31", end)]).compactMap { date, cents in Day.date(date).map { DayAmount(date: $0, cents: cents) } }
    }
    /// What's above the chart: the lowest point, or the day a finger is on.
    struct Headline: Equatable { let title: String; let cents: Int; let note: String }
    func headline(picked: Date?) -> Headline {
        if let picked {
            let day = Day.iso(picked), at = rows.last { $0.date <= day } ?? rows[0]
            return Headline(title: "\(main) on \(Day.label(max(day, at.date)))", cents: at.balance, note: "After \(at.name)")
        }
        let low = lowest
        let after = low.name.isEmpty ? "" : ["Starting balance", "Initial"].contains(low.name) ? ", at the start" : ", after \(low.name)"
        return Headline(title: "Lowest point \(ahead == nil ? "in" : "left in") \(year)", cents: low.cents, note: "\(Day.label(low.date))\(after)")
    }
    /// The chart read out.
    var spoken: String { "Running balance in \(year), lowest \(PlanMoney.whole(lowest.cents)) on \(Day.label(lowest.date))" }
    var planTitle: String { "\(year) plan" }
    var rowsFooter: String { "The smaller figure is what’s left in \(main) after each event." }
}

/// A real balance of the fund, typed to compare the plan with.
struct CheckForm {
    let year: CashPage.Year
    var text = ""
    var date: Date
    /// From the start of the plan's year to its end, or today if that comes first.
    let days: ClosedRange<Date>

    init(year y: CashPage.Year, now: Date = .now) {
        year = y
        let first = Day.date(y.rows[0].date) ?? .distantPast, last = min(Day.date("\(y.year)-12-31") ?? now, now)
        days = first...max(first, last)
        date = max(first, last)
    }

    var footer: String { "The plan says \(PlanMoney.whole(year.planned(on: Day.iso(date), loan: false))). After you save, it continues from your figure." }
    var canSave: Bool { !text.isEmpty }
    mutating func flip() { text = Money.flipped(text) }
    func request() throws -> NewCheck {
        guard let c = Money.cents(text) else { throw Problem(message: "Enter the balance as a number.") }
        return NewCheck(date: Day.iso(date), of: "fund", cents: c)
    }
}
