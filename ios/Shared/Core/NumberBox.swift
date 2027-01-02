import Foundation

/// What a box for a number takes, and how it's shown. The value is in the server's units: cents for dollars, and fractions for percentages.
struct NumberBox: Equatable {
    var scale = 1.0
    var min = -Double.infinity
    var max = Double.infinity
    /// Whether it can be left empty.
    var blank = false
    var whole = false
    var isMoney = false

    static func dollars(min: Double = 0, blank: Bool = false) -> NumberBox { NumberBox(scale: 100, min: min, max: 1e11, blank: blank, isMoney: true) }
    static func percent(_ min: Double, _ max: Double) -> NumberBox { NumberBox(scale: 0.01, min: min, max: max) }
    static func count(_ min: Double, _ max: Double) -> NumberBox { NumberBox(min: min, max: max, whole: true) }

    enum Reading: Equatable { case value(Double), empty, bad }
    func read(_ text: String) -> Reading {
        if text.trimmingCharacters(in: .whitespaces).isEmpty { return blank ? .empty : .bad }
        guard let n = Money.number(text), n >= min, n <= max, !whole || n == n.rounded() else { return .bad }
        return .value((n * scale * 1e8).rounded() / 1e8)
    }
    /// The way someone would type it.
    func text(_ value: Double?) -> String { value.map { Money.plain($0 / scale, digits: 6) } ?? "" }
    /// How it looks while nobody is typing in it.
    func shown(_ value: Double?) -> String {
        guard let value else { return "" }
        guard isMoney else { return text(value) }
        let cents = Int(value.rounded())
        return cents % 100 == 0 ? PlanMoney.whole(cents) : PlanMoney.exact(cents)
    }
}
