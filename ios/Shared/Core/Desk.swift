import Foundation

// What the wider screens of the Mac app say and work out, beyond what the iPhone shows.

extension AccountDetail {
    /// As many as the server sends at once.
    static let transactionsAtOnce = 100

    /// An account's page, starting `offset` transactions back from the newest.
    static func path(_ id: Int, range: String?, offset: Int) -> String {
        guard offset > 0 else { return path(id, range: range) }
        return "/accounts/\(id)?offset=\(offset)\(range.map { "&range=\($0)" } ?? "")"
    }

    func hasOlder(than offset: Int) -> Bool { offset + Self.transactionsAtOnce < transactionCount }
    var transactionsTitle: String { "Transactions (\(transactionCount.formatted()))" }

    /// What the account holds, as shares of a ring. Lots of one holding share a slice.
    var ring: Ring {
        var order: [String] = [], cents: [String: Int] = [:], labels: [String: String] = [:]
        for p in positions ?? [] {
            if cents[p.key] == nil { order.append(p.key); labels[p.key] = p.title }
            cents[p.key, default: 0] += p.cents
        }
        return Ring(order.map { .init(key: $0, label: labels[$0]!, cents: cents[$0]!) })
    }

    /// A holding's part of the account.
    func share(_ p: Position) -> String { percent(Double(p.cents) / Double(max(1, account.cents ?? 1))) }

    /// The latest twelve balances, or every one the server sent.
    func balances(all: Bool) -> [Balance] { all ? balances : recentBalances }
    var hasMoreBalances: Bool { balances.count > recentBalances.count }
    func balancesButton(all: Bool) -> String { all ? "Show the latest \(recentBalances.count)" : "Show all \(balances.count)" }
}

extension Overview {
    struct Owned: Identifiable, Equatable {
        let group: AccountGroup
        let cents: Int
        let share: Double
        var id: AccountGroup { group }
    }
    /// What you own, by kind, leaving out debts and anything that isn't above zero.
    var owned: [Owned] {
        let some = AccountGroup.allCases.filter { $0 != .debt }.map { ($0, byGroup[$0.rawValue] ?? 0) }.filter { $0.1 > 0 }
        let total = some.reduce(0) { $0 + $1.1 }
        return some.map { Owned(group: $0.0, cents: $0.1, share: Double($0.1) / Double(total)) }
    }
}

extension Overview.Goal {
    /// The note with how far there is left.
    var fullNote: String { "\(note). \(current >= cents ? "You’ve reached it." : "\(Money.whole(cents - current)) to go.")" }
}

/// Which column a table is sorted by, if any.
struct ColumnSort: Equatable {
    private(set) var column: String?
    private(set) var ascending = true

    /// Picking the same column again turns the order around. A new one starts at its usual end.
    mutating func pick(_ id: String, startsAscending: Bool) {
        if column == id { ascending.toggle() } else { column = id; ascending = startsAscending }
    }

    /// `rows` as they are when no column is picked. Rows that tie stay in the order they came.
    func sorted<Row>(_ rows: [Row], by keys: [String: (Row) -> SortKey]) -> [Row] {
        guard let column, let key = keys[column] else { return rows }
        return rows.enumerated().sorted { a, b in
            let x = key(a.element), y = key(b.element)
            if x == y { return a.offset < b.offset }
            return ascending ? x < y : y < x
        }.map(\.element)
    }
}

/// What a column sorts by. A column holds one kind only.
enum SortKey: Comparable {
    case text(String), number(Double)
    static func < (a: SortKey, b: SortKey) -> Bool {
        switch (a, b) {
        case let (.text(x), .text(y)): x.localizedStandardCompare(y) == .orderedAscending
        case let (.number(x), .number(y)): x < y
        case (.number, .text): true
        case (.text, .number): false
        }
    }
}

/// Where the Mac app's sidebar can go.
enum DeskPage: Hashable {
    case overview, holdings, retirement, cash, projects, checkin, changes, importFiles
    case account(Int)

    /// The five pages, which are the web app's menu and ⌘1 to ⌘5.
    static let main: [DeskPage] = [.overview, .holdings, .retirement, .cash, .projects]
    /// The jobs that keep the figures current.
    static let jobs: [DeskPage] = [.checkin, .changes, .importFiles]

    private static let names: [(page: DeskPage, id: String)] = [
        (.overview, "overview"), (.holdings, "holdings"), (.retirement, "retirement"), (.cash, "cash"), (.projects, "projects"), (.checkin, "checkin"), (.changes, "changes"), (.importFiles, "import"),
    ]
    /// How the last page is remembered.
    var id: String {
        if case .account(let n) = self { return "account:\(n)" }
        return Self.names.first { $0.page == self }!.id
    }
    /// Anything unknown is the overview.
    init(id: String) {
        if id.hasPrefix("account:"), let n = Int(id.dropFirst(8)) { self = .account(n) } else { self = Self.names.first { $0.id == id }?.page ?? .overview }
    }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .holdings: "Investments"
        case .retirement: "Retirement"
        case .cash: "Cash plan"
        case .projects: "Projects"
        case .checkin: "Update balances"
        case .changes: "Why it changed"
        case .importFiles: "Import files"
        case .account: "Account"
        }
    }
    /// The same page in the web app.
    var webPath: String {
        switch self {
        case .overview: "/"
        case .account(let n): "/account/\(n)"
        default: "/\(id)"
        }
    }
    var symbol: String {
        switch self {
        case .overview: "chart.line.uptrend.xyaxis"
        case .holdings: "chart.pie"
        case .retirement: "beach.umbrella"
        case .cash: "calendar"
        case .projects: "house"
        case .checkin: "square.and.pencil"
        case .changes: "chart.bar"
        case .importFiles: "square.and.arrow.down"
        case .account: "circle.fill"
        }
    }
}

extension Overview {
    /// The nudge to update balances. Nil when nothing is due.
    var dueNudge: String? {
        guard let n = dueCount, n > 0 else { return nil }
        return "\(n == 1 ? "1 account needs" : "\(n) accounts need") an update."
    }
}

extension AccountDetail.Transaction {
    /// Under the description, beside a date column of its own.
    var details: String { [category, memo].filter { !$0.isEmpty }.joined(separator: " · ") }
}

extension AccountDetail {
    /// Said over the transactions of an account that isn't valued from them.
    var transactionsNote: String? { account.group == AccountGroup.investments.rawValue ? "For reference. This account’s value comes from its holdings." : nil }
    /// A loan that pays itself down has estimates between the balances that were entered.
    var balancesTitle: String { outlook == nil ? "Balance history" : "Balances you entered" }
}
