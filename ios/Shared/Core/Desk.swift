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
