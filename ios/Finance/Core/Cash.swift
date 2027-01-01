import Foundation

/// The year's cash plan. The server does the sums; this only says what they mean.
struct CashPage: Decodable {
    struct Row: Decodable {
        /// initial, amount, project, vest, payment, extra, move, scheduled, check or loan. The last two are real balances, of the fund and of the loan.
        let kind: String
        let date: String
        let name: String
        let cents: Int
        let balance: Int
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
            if isLoanCheck { return "Plan said \(Money.whole(planned))" + (loan.map { ", really \(Money.whole($0))" } ?? "") }
            if let planned { return "Plan said \(Money.whole(planned))" }
            if let shares, let keep { return price == nil ? "\(quantity(shares)) shares, no price yet" : "\(quantity(shares)) shares × \(Money.price(price)) × \(percent(keep, digits: 0))" }
            if notNeeded == true { return "The loan is already paid off" }
            let parts = [interest.map { "\(Money.whole($0)) interest" }, paysOff == true ? "pays off the loan" : nil].compactMap { $0 }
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
            guard today == true else { return "Below your \(Money.whole(cushion)) cushion after \(events(count)), first on \(Day.label(first))." }
            return "Below your \(Money.whole(cushion)) cushion today\(count > 1 ? ", and after \(events(count - 1)) still to come" : "")."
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

struct NewCheck: Encodable { let date: String; let of: String; let cents: Int }
