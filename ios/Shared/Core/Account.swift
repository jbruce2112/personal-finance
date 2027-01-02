import Foundation

// What an account's page says, and what it sends.

extension Account {
    var path: String { "/accounts/\(id)" }
    /// An amount the way people say it: what you owe on a debt is a plain number.
    func asShown(_ cents: Int) -> Int { isDebt ? -cents : cents }
    var canMarkClosed: Bool { paidOff == true && !closed }
    var asOfNote: String { asOf == nil ? "No balance yet" : "As of \(Day.label(asOf))" }
    /// What the chart plots.
    var balanceLabel: String { isDebt ? "Owed" : "Balance" }
    /// Over the big figure, which is today's or the one picked in the chart.
    func heading(at picked: DayAmount?) -> String {
        if let picked { return "\(balanceLabel) on \(Day.label(Day.iso(picked.date)))" }
        return (isDebt ? "Amount you owe" : kindLabel) + (closed ? " · closed" : "")
    }
    /// The button that puts a minus in front of what's typed, since the number pad has no key for it. Nil where an amount is never negative.
    var signLabel: String? { canBeNegative ? (isDebt ? "In credit" : "Overdrawn") : nil }
}

extension AccountDetail {
    /// With no range the server picks one.
    static func path(_ id: Int, range: String?) -> String { "/accounts/\(id)\(range.map { "?range=\($0)" } ?? "")" }

    var recentBalances: [Balance] { Array(balances.prefix(12)) }
    var balancesFooter: String { "Tap a balance to edit or delete it." + (balances.count > 12 ? " These are the latest 12. The web app has the rest." : "") }
    /// Nil when every transaction is listed.
    var transactionsFooter: String? {
        transactionCount > transactions.count ? "The latest \(transactions.count.formatted()) of \(transactionCount.formatted()). The web app has the rest." : nil
    }
}

/// A holding worked out. It's out here because both kinds of holding have a `quantity` of their own, which hides the function.
func sharesAtPrice(_ shares: Double, _ price: Double?) -> String { "\(quantity(shares)) × \(Money.price(price))" }

extension AccountDetail.Position {
    var title: String { symbol.isEmpty ? name : symbol }
    /// Nil for cash, which has no price.
    var note: String? { key == "CASH" ? nil : sharesAtPrice(quantity, current) }
}

extension AccountDetail.Balance {
    var path: String { "/balances/\(id)" }
    var deleteTitle: String { "Delete the balance from \(Day.label(date))" }
}

extension AccountDetail.Transaction {
    var title: String { payee.isEmpty ? "No description" : payee }
    var note: String { [Day.label(date), category].filter { !$0.isEmpty }.joined(separator: " · ") }
}

extension AccountDetail.Outlook.Payment {
    var principalTitle: String { "Off the loan on \(Day.label(date))" }
}

/// A new balance, or an old one being edited.
struct BalanceForm {
    struct Request: Equatable { let method: String; let path: String; let body: NewBalance }
    let account: Account
    let old: AccountDetail.Balance?
    var text: String
    var date: Date

    init(account: Account, old: AccountDetail.Balance?, now: Date = .now) {
        self.account = account
        self.old = old
        text = old.map { Money.typed(account.asShown($0.cents)) } ?? ""
        date = old.flatMap { Day.date($0.date) } ?? now
    }

    /// As the server keeps it. Nil when what's typed isn't an amount.
    var cents: Int? { Money.cents(text).map(account.asShown) }
    /// Nothing is different from the balance being edited.
    var isSame: Bool { old.map { $0.cents == cents && $0.date == Day.iso(date) } ?? false }
    var canSave: Bool { !text.isEmpty && !isSame }
    var fieldLabel: String { account.isDebt ? "Amount you owe" : "Balance" }
    var footer: String? {
        if old != nil { return "Your net worth from that day on is worked out again." }
        return account.group == AccountGroup.investments.rawValue ? "If this account lists its holdings, a newer balance replaces their value until you update the holdings." : nil
    }
    mutating func flip() { text = Money.flipped(text) }
    func request() throws -> Request {
        guard let cents else { throw Problem(message: "Enter the balance as a number.") }
        let body = NewBalance(cents: cents, date: Day.iso(date))
        return old.map { Request(method: "PUT", path: $0.path, body: body) } ?? Request(method: "POST", path: "\(account.path)/balances", body: body)
    }
}
