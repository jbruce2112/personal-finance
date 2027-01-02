import Foundation

/// What moved net worth in one month or year. The server's changes.ts says how it's split.
struct Period: Decodable, Identifiable {
    enum Kind: String { case added, debt, market, unknown, tracked }
    struct Item: Decodable {
        let label: String
        let cents: Int
        /// The account to open for more. Nil for a holding, which can be in several.
        let account: Int?
        /// The day of the total this change started from.
        let since: String?
        func note(from start: String) -> String? { since.flatMap { $0 < start ? "Since \(Day.label($0))" : nil } }
    }
    struct Part: Decodable, Identifiable {
        let id: String
        let cents: Int
        let items: [Item]
        /// Nil for one that only a newer server knows.
        var kind: Kind? { Kind(rawValue: id) }
        var label: String { cents < 0 && kind == .added ? "Money spent or taken out" : cents < 0 && kind == .debt ? "New debt" : cents < 0 && kind == .unknown ? "Loss or withdrawal" : series }
        /// Its name in a chart, where the sign is on the axis.
        var series: String {
            switch kind {
            case .added: "Money added"
            case .debt: "Debt paid off"
            case .market: "Market moves"
            case .unknown: "Gain or deposit"
            case .tracked: "Newly tracked accounts"
            case nil: "Other"
            }
        }
        var meaning: String { meaning(on: .current) }
        /// Holdings are listed in the web app or on the Mac.
        func meaning(on device: Platform) -> String {
            switch kind {
            case .added: "Cash that came in, less what went out, and investments you bought, less what you sold."
            case .debt: "How much less you owe. The payments came out of your cash, so they lower the money added."
            case .market: "Price changes of what you hold, and house prices for a home that follows them."
            case .unknown: "Only a new total was entered here, so a gain and money you put in look the same, and so do a loss and money you took out. For an investment account, list its holdings\(device == .mac ? "" : " in the web app") and later changes are split."
            case .tracked: "The first balance of an account. You had it before; the app just didn’t know about it."
            case nil: "Update this app to see what this is."
            }
        }
    }
    let id: String
    let from: String
    let to: String
    let cents: Int
    let parts: [Part]

    var name: String { id.count == 4 ? id : Day.month("\(id)-15") }
    /// Without first balances, which aren't a change and would dwarf everything else.
    var charted: [Part] { parts.filter { $0.kind != .tracked && $0.cents != 0 } }
    var moved: Int { charted.reduce(0) { $0 + $1.cents } }
}

struct Changes: Decodable {
    let periods: [Period]
    /// There are periods before these.
    let earlier: Bool
    /// The one picked, or else the newest with a change.
    func shown(_ id: String?) -> Period? { periods.first { $0.id == id } ?? periods.last { !$0.parts.isEmpty } ?? periods.last }
}

// What Why it changed says.

/// Which periods are asked for, and which one is picked.
struct ChangesPaging: Equatable {
    var by = "month" { didSet { before = []; picked = nil } }
    /// The first period of each page passed on the way back.
    private(set) var before: [String] = []
    var picked: String?

    var path: String { "/changes?by=\(by)\(before.last.map { "&before=\($0)" } ?? "")" }
    var pickerTitle: String { by == "year" ? "Year" : "Month" }
    var canGoLater: Bool { !before.isEmpty }
    func showsButtons(_ c: Changes) -> Bool { c.earlier || canGoLater }
    mutating func earlier(than c: Changes) {
        guard let first = c.periods.first?.id else { return }
        before.append(first)
        picked = nil
    }
    mutating func later() {
        guard canGoLater else { return }
        before.removeLast()
        picked = nil
    }
}

extension Changes {
    /// Whether there's anything to draw beyond first balances.
    var hasChart: Bool { periods.contains { !$0.charted.isEmpty } }
}

extension [Period] {
    /// One part for each name in the chart's legend, in the legend's order.
    var legend: [Period.Part] {
        let parts = flatMap(\.charted)
        return ["Money added", "Debt paid off", "Market moves", "Gain or deposit", "Other"].compactMap { n in parts.first { $0.series == n } }
    }
    /// Every third one from the newest is named when there are many, which fits at any text size.
    func namesAxis(at i: Int) -> Bool { count <= 6 || (count - 1 - i) % 3 == 0 }
}

extension Period {
    /// `today` is a day such as 2030-03-15.
    func title(today: String) -> String { "\(name)\(to == today ? " so far" : "")" }
    /// Short enough for the chart's axis.
    static func short(_ id: String) -> String { id.count == 4 ? id : String(Day.month("\(id)-15").prefix(3)) }
}
