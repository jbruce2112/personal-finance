import Foundation

// What the Mac app's sheets for accounts ask for, check and send.

extension Session {
    /// Sends a change, and loads every page again once it's saved.
    func save(_ c: Change, slow: Bool = false) async throws {
        _ = try await run { try await $0.data(c.method, c.path, body: c.body, slow: slow) }
        // A deleted account's saved pages go at once.
        if c.method == "DELETE", c.path.hasPrefix("/accounts/"), let id = Int(c.path.dropFirst("/accounts/".count)) { saved.removeAccounts { $0 == id } }
        refresh()
    }
}

extension Money {
    /// A plain number as someone types it, such as a count of shares or a percentage. Nil when it isn't one.
    static func number(_ text: String) -> Double? {
        let s = text.replacingOccurrences(of: "−", with: "-").filter { !"$,% \u{a0}".contains($0) }
        guard s.range(of: #"^-?(\d+(\.\d*)?|\.\d+)$"#, options: .regularExpression) != nil else { return nil }
        return Double(s)
    }
    /// A number to put in a box, without the noise a sum of fractions leaves behind.
    static func plain(_ x: Double, digits: Int = 8) -> String {
        var s = String(format: "%.\(digits)f", x)
        if s.contains(".") { while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() } }
        return s == "-0" ? "0" : s
    }
}

extension Account {
    static let debtKinds: Set = ["credit_card", "loan", "mortgage"]
    /// The types to choose from, in the web app's order.
    static let kindGroups: [(label: String, kinds: [String])] = [
        ("Cash", ["checking", "savings", "cash"]), ("Investments", ["brokerage", "retirement", "hsa", "crypto"]),
        ("Property", ["property", "vehicle", "other_asset"]), ("Debts", ["credit_card", "loan", "mortgage"]),
    ]
    var isInvestment: Bool { group == AccountGroup.investments.rawValue }
    /// One that can go down by itself every month.
    var canPayDown: Bool { kind == "loan" || kind == "mortgage" }
}

struct NewAccount: Decodable { let id: Int }

/// A new account, or changes to one.
struct AccountForm {
    let old: AccountDetail?
    var name: String
    var kind: String
    var closed: Bool
    /// Only a new account asks for its first balance.
    var balance = ""
    var date: Date

    init(old: AccountDetail? = nil, now: Date = .now) {
        self.old = old
        name = old?.account.name ?? ""
        kind = old?.account.kind ?? "checking"
        closed = old?.account.closed ?? false
        date = now
    }

    private var isDebt: Bool { Account.debtKinds.contains(kind) }
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canSave: Bool { !trimmed.isEmpty }
    var balanceLabel: String { isDebt ? "Amount you owe" : "Value" }
    /// Said when a new type turns what it holds from owned to owed, or back.
    var kindNote: String? {
        guard let old, !old.balances.isEmpty, isDebt != Account.debtKinds.contains(old.account.kind) else { return nil }
        return isDebt ? "Its balances will count as money you owe." : "Its balances will count as money you have."
    }
    func request() throws -> Change {
        // The server's own limit.
        guard trimmed.count <= 100 else { throw Problem(message: "Use a name of 100 characters or fewer.") }
        if let old { return Change(method: "PATCH", path: old.account.path, body: ["name": .text(trimmed), "kind": .text(kind), "closed": .bool(closed)]) }
        var body: [String: JSONValue] = ["name": .text(trimmed), "kind": .text(kind)]
        if !balance.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let c = Money.cents(balance) else { throw Problem(message: "Enter the balance as a number.") }
            body["cents"] = .int(isDebt ? -c : c)
            body["date"] = .text(Day.iso(date))
        }
        return Change(method: "POST", path: "/accounts", body: .object(body))
    }
}

extension AccountDetail {
    /// What a new balance does here, said under its box.
    var newBalanceNote: String {
        if loan != nil { return "This becomes the new starting point, and the monthly payments carry on from the day you choose." }
        if follows != nil { return "This becomes the new starting point, and the index moves it from there." }
        if positions != nil { return "This account is valued from its holdings. A balance dated after them replaces that value until you update the holdings." }
        return "Add older balances too, so your net worth history doesn’t jump on the day you added this account."
    }
    var enteredTitle: String { loan != nil ? "Balances you entered" : follows != nil ? "Values you entered" : "Balance history" }
    var showsHousePrices: Bool { account.kind == "property" && !account.closed }
    var showsPayments: Bool { account.canPayDown && !account.closed && (account.paidOff != true || loan != nil) }

    /// Where the index takes the value from.
    var followsNote: String? {
        guard let f = follows else { return nil }
        let start = balances.first.map { "It starts from the \(Money.whole($0.cents)) you entered for \(Day.label($0.date))." } ?? "Enter a balance to give it a starting point."
        return "This value moves with house prices in \(f.name). The index is known through \(f.through). \(start)"
    }
    var followsProblem: String? { follows?.error.map { "The last look for new figures didn’t work: \($0). The server keeps trying." } }
    /// What the monthly payments do to the balance.
    var paymentsNote: String? {
        guard let t = loan else { return nil }
        if account.cents == 0 { return "By this estimate, the loan is paid off. Check it against your last statement." }
        let start = balances.first.map { "It starts from the \(Money.exact(-$0.cents)) you entered for \(Day.label($0.date))." } ?? "Enter a balance to give it a starting point."
        return "This balance goes down by itself on day \(t.day) of each month, from a \(Money.exact(t.payment)) payment at \(Money.plain(t.rate * 100, digits: 3))% interest. \(start)"
    }
    /// The payment is smaller than the interest.
    var neverPaysOff: Bool { outlook?.next != nil && outlook?.payoff == nil }
}

extension Account {
    func stop(_ what: String) -> Change { Change(method: "PUT", path: "\(path)/\(what)", body: .object([what: .null])) }
    var delete: Change { Change(method: "DELETE", path: path) }
    var close: Change { Change(method: "PATCH", path: path, body: ["closed": true]) }
}

/// The rate and payment that lower a loan each month.
struct LoanForm {
    let account: Account
    let isNew: Bool
    var rate: String
    var payment: String
    var day: Int

    init(_ d: AccountDetail) {
        account = d.account
        isNew = d.loan == nil
        rate = d.loan.map { Money.plain($0.rate * 100, digits: 4) } ?? ""
        payment = d.loan.map { Money.plain(Double($0.payment) / 100, digits: 2) } ?? ""
        day = d.loan?.day ?? 1
    }
    var note: String { isNew ? "Payments since your last balance are counted right away." : "If your terms just changed, enter today’s balance first. The new terms are used for every payment since your last balance." }
    func request() throws -> Change {
        guard let r = Money.number(rate), (0...100).contains(r) else { throw Problem(message: "Enter the rate as a percentage, such as 5.25.") }
        guard let p = Money.cents(payment), p > 0 else { throw Problem(message: "Enter the payment as a number.") }
        return Change(method: "PUT", path: "\(account.path)/loan", body: ["loan": ["rate": .number((r * 1e6).rounded() / 1e8), "payment": .int(p), "day": .int(day)]])
    }
}

struct HouseAreas: Decodable {
    struct Area: Decodable, Identifiable, Hashable { let code: String; let name: String; var id: String { code } }
    let areas: [Area]
    /// The areas with every word typed somewhere in their name.
    func matching(_ text: String) -> [Area] {
        let words = text.split(separator: " ").map(String.init)
        return words.isEmpty ? areas : areas.filter { a in words.allSatisfy { a.name.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil } }
    }
    static func follow(_ code: String, _ a: Account) -> Change { Change(method: "PUT", path: "\(a.path)/area", body: ["area": .text(code)]) }
}

/// Everything an account holds, as a table to type in. The last row is always an empty one.
struct HoldingsForm {
    struct Row: Identifiable, Equatable {
        let id: Int
        var symbol = ""
        var name = ""
        var quantity = ""
        var price = ""
        /// The price it has now, shown faintly in an empty box.
        var now: Double?
        var isEmpty: Bool { [symbol, name, quantity, price].allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }
        fileprivate var label: String { symbol.isEmpty ? name : symbol }
        /// Hidden with the other amounts.
        var priceHint: String { Privacy.shared.isHidden ? "" : now.map { Money.plain($0, digits: 4) } ?? "" }
    }
    let account: Account
    /// The day of the list this starts from, when a newer balance has replaced it.
    let restoredFrom: String?
    private(set) var rows: [Row] = []
    private var nextId = 0

    init(_ d: AccountDetail) {
        account = d.account
        restoredFrom = d.positions == nil ? d.lastPositions?.date : nil
        for p in d.positions ?? d.lastPositions?.rows ?? [] { add(Row(id: nextId, symbol: p.symbol, name: p.name, quantity: Money.plain(p.quantity), now: p.current)) }
        add(Row(id: nextId))
    }
    private mutating func add(_ r: Row) { rows.append(r); nextId += 1 }

    subscript(id: Int) -> Row? { rows.first { $0.id == id } }
    mutating func set(_ key: WritableKeyPath<Row, String>, _ text: String, of id: Int) {
        guard let i = rows.firstIndex(where: { $0.id == id }), rows[i][keyPath: key] != text else { return }
        rows[i][keyPath: key] = text
        if i == rows.count - 1 { add(Row(id: nextId)) }
    }
    mutating func remove(_ id: Int) { if rows.last?.id != id { rows.removeAll { $0.id == id } } }

    var note: String? { restoredFrom.map { "These are your holdings from \(Day.label($0)). A newer balance replaced their value; saving this list values the account from its holdings again." } }
    func request() throws -> Change {
        let list = try rows.filter { !$0.isEmpty }.map { r -> JSONValue in
            guard let quantity = Money.number(r.quantity) else { throw Problem(message: "Enter a quantity for \(r.label.isEmpty ? "every row" : r.label).") }
            var price = JSONValue.null
            if !r.price.trimmingCharacters(in: .whitespaces).isEmpty {
                guard let p = Money.number(r.price), p >= 0 else { throw Problem(message: "Enter the price of \(r.label) as a number.") }
                price = .number(p)
            }
            return ["symbol": .text(r.symbol), "name": .text(r.name), "quantity": .number(quantity), "price": price]
        }
        return Change(method: "PUT", path: "\(account.path)/positions", body: ["positions": .list(list)])
    }
}

extension CheckinDraft {
    /// What everything typed so far does to net worth. Same holdings change nothing.
    func netChange(_ items: [Checkin.Item]) -> Int {
        items.reduce(0) { sum, i in
            guard !i.hasPositions, let c = Money.cents(text(i)) else { return sum }
            return sum + i.account.asShown(c) - (i.account.cents ?? 0)
        }
    }
    /// Beside the Save button.
    func totalNote(_ items: [Checkin.Item]) -> String { count(items) == 0 ? "Leave out any you don’t have yet." : "Changes your net worth by \(Money.signed(netChange(items)))" }
}
