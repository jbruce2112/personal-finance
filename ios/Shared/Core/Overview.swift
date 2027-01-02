import Foundation

// What the overview says.

extension Overview {
    static func path(range: String) -> String { "/overview?range=\(range)" }
    /// The time ranges a chart can show, and what each is called on its button.
    static let ranges = [("1m", "1M"), ("6m", "6M"), ("ytd", "YTD"), ("1y", "1Y"), ("5y", "5Y"), ("all", "All")]

    /// Nil when the server is too old to have the check-in.
    var dueNote: String? {
        dueCount.map { $0 == 0 ? "Everything is up to date" : "\($0) account\($0 == 1 ? " needs" : "s need") an update" }
    }
    /// Whether Update balances belongs at the top.
    var updateIsDue: Bool { (dueCount ?? 0) > 0 }
    /// A figure on the day picked in the chart, or today's.
    func amount(_ m: Measure, at point: Point?) -> Int { point?.amount(m) ?? amount(m) }
    static func netTitle(at point: Point?) -> String { point.map { "Net worth on \(Day.label($0.date))" } ?? "Net worth" }
}

extension Overview.Measure {
    var hint: String { "Shows \(label.lowercased()) in the chart" }
    /// What changed, named only when it isn't the figure right above the line.
    var changeName: String? { self == .net ? nil : label }
    /// Owing less is the good direction.
    var isOwed: Bool { self == .debts }
    /// Why there's no chart, when there are too few days for one.
    func emptyChart(days: Int) -> String? {
        days == 0 ? "Nothing to show for \(label.lowercased()) yet." : days < 2 ? "One day of data in this range so far." : nil
    }
}

extension Overview.Goal {
    var share: Double { cents == 0 ? 0 : Double(current) / Double(cents) }
    var note: String { "\(Money.whole(current)) of \(Money.whole(cents)) in \(basis.label.lowercased())" }
}

extension Overview.Change {
    /// The line under a figure, in pieces so that the amount can be colored.
    struct Words: Equatable {
        let lead: String
        /// Nil when nothing changed.
        let amount: String?
        let isGood: Bool
        /// The same, as it's read out.
        let spoken: String
    }
    /// `owed` is for a debt, where less is the good direction.
    func words(name: String?, owed: Bool) -> Words {
        let start = name.map { "\($0) " } ?? "", good = (cents < 0) == owed
        guard let amount else { return Words(lead: "\(start)\(name == nil ? "No" : "no") change ", amount: nil, isGood: good, spoken: "\(start)no change \(when)") }
        return Words(lead: start, amount: amount, isGood: good, spoken: "\(start)\(cents < 0 ? "down" : "up")\(amount.dropFirst()) \(when)")
    }
    /// `when` with spaces that don't break, so a date moves to the next line whole.
    var unbrokenWhen: String { when.replacingOccurrences(of: " ", with: "\u{00A0}") }
    var addedNote: String { "Includes \(added.count == 1 ? "an account" : "\(added.count) accounts") with no balance before then:" }
    /// Said of the button that lists those accounts.
    static func listState(isOpen: Bool) -> String { isOpen ? "Shown" : "Hidden" }
}

extension Account {
    /// Under the name in a list.
    func rowNote(now: Date = .now) -> String {
        asOf == nil ? "\(kindLabel) · no balance yet" : isStale(now: now) ? "Needs an update · \(Day.label(asOf))" : "\(kindLabel) · \(Day.label(asOf))"
    }
}

extension Period {
    /// The heading over the overview's reasons. They're always about net worth.
    func heading(_ measure: Overview.Measure) -> String { "Why \(measure == .net ? "it" : "net worth") changed in \(name)" }
}
