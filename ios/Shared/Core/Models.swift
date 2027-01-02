import Foundation

// What the server sends. Money is in cents, and debts are negative.

enum Basis: String, Codable, CaseIterable, Identifiable {
    case investments, net
    var id: Self { self }
    var label: String { self == .net ? "Net worth" : "Investments" }
}

enum AccountGroup: String, CaseIterable, Identifiable {
    case investments, property, cash, debt
    var id: Self { self }
    var label: String {
        switch self {
        case .investments: "Investments"
        case .property: "Property"
        case .cash: "Cash"
        case .debt: "Debts"
        }
    }
}

struct SessionInfo: Decodable { let setup: Bool; let authed: Bool }
struct SignedIn: Decodable { let token: String }
struct Done: Decodable {}
struct ServerError: Decodable { let error: String }

struct Account: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let kind: String
    let closed: Bool
    /// A loan or mortgage that has reached 0. An older server leaves it out.
    let paidOff: Bool?
    let group: String
    let cents: Int?
    let asOf: String?
    /// Whether the monthly check-in asks for it. An older server leaves it out.
    let due: Bool?
    /// Whether a closed account had a balance in the overview's time range. An older server leaves it out.
    let inRange: Bool?

    static let kinds = [
        "checking": "Checking", "savings": "Savings", "cash": "Cash", "brokerage": "Brokerage", "retirement": "Retirement", "hsa": "HSA", "crypto": "Crypto",
        "property": "Home or property", "vehicle": "Vehicle", "other_asset": "Other asset", "credit_card": "Credit card", "loan": "Loan", "mortgage": "Mortgage",
    ]
    var kindLabel: String { Self.kinds[kind] ?? kind }
    var isDebt: Bool { group == AccountGroup.debt.rawValue }
    /// Overdrawn, or a card that owes you.
    var canBeNegative: Bool { group == AccountGroup.cash.rawValue || kind == "credit_card" }
    /// The amount as people say it: what you owe on a debt is a plain number.
    var shown: Int? { cents.map(asShown) }
    func isStale(now: Date = .now) -> Bool {
        if let due { return due && asOf != nil }
        guard let asOf, let d = Day.date(asOf) else { return false }
        return now.timeIntervalSince(d) > 45 * 86400
    }
}

struct Overview: Decodable {
    struct Point: Decodable, Identifiable { let date: String; let net: Int; let assets: Int; let debts: Int; var id: String { date } }
    struct Change: Decodable {
        struct Added: Decodable { let name: String; let cents: Int }
        /// The time range, or nil when there's no figure from around its start. Then `since` says what it compares with.
        let period: String?
        let since: String
        /// For debts, owing more is a plus.
        let cents: Int
        let pct: Double?
        /// Accounts that had no balance back then.
        let added: [Added]

        private static let periods = ["1m": "in the past month", "6m": "in the past 6 months", "ytd": "this year", "1y": "in the past year", "5y": "in the past 5 years"]
        var when: String { period.flatMap { Self.periods[$0] } ?? "since \(Day.label(since))" }
        /// Nil when nothing changed, to the dollar.
        var amount: String? {
            guard abs(cents) >= 50 else { return nil }
            let share = pct.map { abs($0) < 0.0005 ? " (<0.1%)" : " (\(percent(abs($0))))" } ?? ""
            return "\(cents < 0 ? "▼" : "▲") \(Money.whole(abs(cents)))\(share)"
        }
    }
    struct ByMeasure: Decodable { let net: Change?; let assets: Change?; let debts: Change? }
    struct Goal: Decodable, Identifiable { let id: Int; let name: String; let cents: Int; let basis: Basis; let current: Int }
    let net: Int
    let assets: Int
    let debts: Int
    let byGroup: [String: Int]
    let accounts: [Account]
    let series: [Point]
    /// What the chosen time range changed, for each thing the chart can show. An older server leaves it out.
    let change: ByMeasure?
    let goals: [Goal]
    /// What moved net worth in the newest month with a change. An older server leaves it out.
    let why: Period?
    /// The last automatic backup didn’t work. An older server leaves it out.
    let backupFailed: Bool?
    /// The first day in `series` that each side is known. An older server leaves it out.
    struct Since: Decodable { let assets: String?; let debts: String? }
    let since: Since?

    /// What the chart can show.
    enum Measure {
        case net, assets, debts
        var label: String {
            switch self {
            case .net: "Net worth"
            case .assets: "Assets"
            case .debts: "Debts"
            }
        }
    }
    func amount(_ m: Measure) -> Int { m.amount(net: net, assets: assets, debts: debts) }
    func change(_ m: Measure) -> Change? {
        switch m {
        case .net: change?.net
        case .assets: change?.assets
        case .debts: change?.debts
        }
    }
    /// Leaves out the days before the first debt or asset was added, because what was owed or owned then is unknown, not zero.
    func points(_ m: Measure) -> [Point] {
        guard m != .net, let since else { return series }
        guard let first = m == .debts ? since.debts : since.assets else { return [] }
        return series.filter { $0.date >= first }
    }
    /// The closed accounts that had a balance in the chosen time range.
    var closedAccounts: [Account] { accounts.filter { $0.closed && $0.inRange != false } }

    func accounts(in g: AccountGroup) -> [Account] {
        accounts.filter { !$0.closed && $0.group == g.rawValue }.sorted { abs($0.cents ?? 0) > abs($1.cents ?? 0) }
    }
    /// Nil when the server is too old to have the check-in.
    var dueCount: Int? { accounts.contains { $0.due != nil } ? accounts.filter { $0.due == true }.count : nil }
    func total(_ g: AccountGroup) -> Int { (byGroup[g.rawValue] ?? 0) * (g == .debt ? -1 : 1) }
}

extension Overview.Measure {
    /// What you owe is a plain number, the way people say it.
    func amount(net: Int, assets: Int, debts: Int) -> Int {
        switch self {
        case .net: net
        case .assets: assets
        case .debts: -debts
        }
    }
}
extension Overview.Point {
    func amount(_ m: Overview.Measure) -> Int { m.amount(net: net, assets: assets, debts: debts) }
}

/// What a chart draws.
struct DayAmount: Equatable { let date: Date; let cents: Int }
extension Sequence {
    /// The one nearest in time, which is what a finger on a chart picks.
    func nearest(_ d: Date, by date: (Element) -> Date) -> Element? { self.min { abs(date($0).timeIntervalSince(d)) < abs(date($1).timeIntervalSince(d)) } }
}
extension [DayAmount] {
    func nearest(_ d: Date) -> DayAmount? { nearest(d, by: \.date) }
    /// A line needs two days.
    var makesChart: Bool { count > 1 }
    /// The chart read out. It takes the days oldest first.
    func spoken(_ label: String) -> String {
        guard let first, let last else { return label }
        return "\(label) from \(Day.label(Day.iso(first.date))) to \(Day.label(Day.iso(last.date))), now \(Money.whole(last.cents))"
    }
}

struct AccountDetail: Decodable {
    struct Position: Decodable, Identifiable { let id: Int; let key: String; let symbol: String; let name: String; let quantity: Double; let cents: Int; let current: Double? }
    struct Balance: Decodable, Identifiable { let id: Int; let date: String; let cents: Int }
    struct Transaction: Decodable, Identifiable { let id: Int; let date: String; let cents: Int; let payee: String; let memo: String; let category: String }
    /// What a loan that pays itself down does next. An older server leaves it out.
    struct Outlook: Decodable {
        struct Payment: Decodable { let date: String; let interest: Int; let principal: Int }
        let next: Payment?
        let payoff: String?
    }
    /// What it was worth, or what was owed, over a time range. Missing until it's known on two days, and from an older server.
    struct History: Decodable {
        struct Point: Decodable { let date: String; let cents: Int }
        /// The one asked for, or else the one the server picked.
        let range: String
        let points: [Point]
        let change: Overview.Change
    }
    /// The terms of a loan that pays itself down.
    struct Loan: Codable, Equatable { let rate: Double; let payment: Int; let day: Int }
    /// The house price index a home's value moves with.
    struct Follows: Decodable { let code: String; let name: String; let through: String; let error: String? }
    /// The list of holdings that a newer balance replaced.
    struct Last: Decodable { let date: String; let rows: [Position] }
    let account: Account
    let chart: History?
    let outlook: Outlook?
    let loan: Loan?
    let follows: Follows?
    let positions: [Position]?
    let lastPositions: Last?
    let balances: [Balance]
    let transactions: [Transaction]
    let transactionCount: Int

    private enum Keys: String, CodingKey { case chart, outlook, loan, follows, positions, lastPositions, balances, transactions, transactionCount }
    init(from decoder: Decoder) throws {
        account = try Account(from: decoder)
        let c = try decoder.container(keyedBy: Keys.self)
        chart = try c.decodeIfPresent(History.self, forKey: .chart)
        outlook = try c.decodeIfPresent(Outlook.self, forKey: .outlook)
        loan = try c.decodeIfPresent(Loan.self, forKey: .loan)
        follows = try c.decodeIfPresent(Follows.self, forKey: .follows)
        positions = try c.decodeIfPresent([Position].self, forKey: .positions)
        lastPositions = try c.decodeIfPresent(Last.self, forKey: .lastPositions)
        balances = try c.decode([Balance].self, forKey: .balances)
        transactions = try c.decode([Transaction].self, forKey: .transactions)
        transactionCount = try c.decode(Int.self, forKey: .transactionCount)
    }
    /// The amounts as people say them: what you owe is a plain number.
    var history: [DayAmount] { (chart?.points ?? []).compactMap { p in Day.date(p.date).map { DayAmount(date: $0, cents: account.asShown(p.cents)) } } }
}

struct Holdings: Decodable {
    struct Owner: Decodable { let id: Int; let name: String; let quantity: Double? }
    /// A price worked out from how an index has moved since a day its price was known.
    struct Proxy: Decodable, Equatable { let symbol: String; let nav: Double; let date: String }
    /// An open account that one more holding can go in.
    struct Choice: Decodable, Identifiable, Equatable { let id: Int; let name: String }
    struct Place: Decodable, Identifiable {
        let id: Int
        let name: String
        let kind: String
        let closed: Bool
        let cents: Int
        let asOf: String?
        /// How many holdings it lists. Nil when it only has a total balance.
        let count: Int?

        /// What opens its page.
        var account: Account { Account(id: id, name: name, kind: kind, closed: closed, paidOff: nil, group: AccountGroup.investments.rawValue, cents: cents, asOf: asOf, due: nil, inRange: nil) }
        var note: String {
            [account.kindLabel, count.map { "\($0) holding\($0 == 1 ? "" : "s")" } ?? "total balance only", asOf.map(Day.label)].compactMap { $0 }.joined(separator: " · ")
        }
    }
    struct Holding: Decodable, Identifiable {
        let key: String
        let symbol: String
        let name: String
        let quantity: Double
        let cents: Int
        let costCents: Int
        let costKnown: Bool
        let price: Double?
        let priceDate: String?
        let accounts: [Owner]
        let quoteSymbol: String?
        let proxy: Proxy?
        var id: String { key }
        var gain: Int? { costKnown && costCents > 0 ? cents - costCents : nil }
    }
    struct Failure: Decodable { let key: String; let reason: String }
    struct Refresh: Decodable { let at: String; let failed: [Failure] }
    struct Quotes: Decodable { let enabled: Bool; let last: Refresh? }
    let holdings: [Holding]
    let unlistedCents: Int
    /// Every investment account with a balance, largest first. An older server leaves it out.
    let accounts: [Place]?
    let addTo: [Choice]?
    let quotes: Quotes
    var total: Int { holdings.reduce(unlistedCents) { $0 + $1.cents } }
}

struct NewBalance: Encodable, Equatable { let cents: Int; let date: String }
struct CloseAccount: Encodable { let closed = true }
/// Every open account, for typing a month's balances in one go.
struct Checkin: Decodable {
    struct Item: Decodable, Identifiable, Equatable {
        let account: Account
        let due: Bool
        /// Valued from its holdings, so it takes no balance of its own.
        let hasPositions: Bool
        /// The oldest price its value rests on, when that's a month old or more.
        let oldPrice: String?
        var id: Int { account.id }

        private enum Keys: String, CodingKey { case due, hasPositions, oldPrice }
        init(from decoder: Decoder) throws {
            account = try Account(from: decoder)
            let c = try decoder.container(keyedBy: Keys.self)
            due = try c.decode(Bool.self, forKey: .due)
            hasPositions = try c.decode(Bool.self, forKey: .hasPositions)
            oldPrice = try c.decodeIfPresent(String.self, forKey: .oldPrice)
        }
    }
    let accounts: [Item]

    func items(due: Bool) -> [Item] {
        AccountGroup.allCases.flatMap { g in
            accounts.filter { $0.due == due && $0.account.group == g.rawValue }.sorted { abs($0.account.cents ?? 0) > abs($1.account.cents ?? 0) }
        }
    }
}

/// What was typed on the check-in, by account.
struct CheckinDraft: Equatable {
    var typed: [Int: String] = [:]
    var same: Set<Int> = []

    func text(_ i: Checkin.Item) -> String { (typed[i.id] ?? "").trimmingCharacters(in: .whitespaces) }
    func isFilled(_ i: Checkin.Item) -> Bool { i.hasPositions ? i.due && same.contains(i.id) : !text(i).isEmpty }
    /// How far the typed amount is from the last one, as people say it: more debt is a plus. Nil until there is something to compare.
    func change(_ i: Checkin.Item) -> Int? {
        guard !i.hasPositions, let c = Money.cents(text(i)), let was = i.account.shown else { return nil }
        return c - was
    }
    func request(_ items: [Checkin.Item]) throws -> CheckinRequest {
        var r = CheckinRequest(balances: [], same: [])
        for i in items where isFilled(i) {
            if i.hasPositions { r.same.append(i.id); continue }
            guard let c = Money.cents(text(i)) else { throw Problem(message: "Enter the balance of \(i.account.name) as a number.") }
            r.balances.append(.init(id: i.id, cents: i.account.isDebt ? -c : c))
        }
        return r
    }
}
struct CheckinRequest: Encodable, Equatable {
    struct Balance: Encodable, Equatable { let id: Int; let cents: Int }
    var balances: [Balance]
    var same: [Int]
}
struct CheckinResult: Decodable, Equatable { let saved: Int; let before: Int; let net: Int }
struct Credentials: Encodable {
    /// The shortest password the server takes for a new one.
    static let shortest = 8
    let password: String
}

/// Pages to fetch at once, each with the tag of the copy on this phone.
struct PagesRequest: Encodable {
    struct Ask: Encodable, Equatable { let path: String; let tag: String? }
    let pages: [Ask]
}
struct PagesResult: Decodable {
    /// `body` is left out when the tag sent still stands, and `status` is there instead when the page failed.
    struct Page: Decodable { let path: String; let tag: String?; let body: String?; let status: Int? }
    let pages: [Page]
}

extension Credentials {
    /// Whether the sign-in form is ready to send.
    static func canSend(address: String, password: String, busy: Bool) -> Bool { !busy && !address.isEmpty && !password.isEmpty }
}
