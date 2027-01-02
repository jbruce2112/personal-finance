import Foundation

/// Amounts as they are, even while they're hidden elsewhere. The cash plan uses these.
enum PlanMoney {
    private static func format(_ v: Double, _ digits: Int, max: Int? = nil) -> String {
        let s = abs(v).formatted(.number.precision(.fractionLength(digits...(max ?? digits))).rounded(rule: .toNearestOrAwayFromZero).locale(Locale(identifier: "en_US")))
        // Rounding can leave nothing, and "−$0" would look wrong.
        let zero = !s.contains { ("1"..."9").contains($0) }
        return (v < 0 && !zero ? "−$" : "$") + s
    }
    static func whole(_ cents: Int?) -> String { cents.map { format(Double($0) / 100, 0) } ?? "–" }
    static func exact(_ cents: Int?) -> String { cents.map { format(Double($0) / 100, 2) } ?? "–" }
    static func signed(_ cents: Int) -> String { (cents >= 50 ? "+" : "") + whole(cents) }
    static func price(_ dollars: Double?) -> String { dollars.map { format($0, 2, max: $0 < 1 ? 6 : 2) } ?? "–" }
    /// Short enough for a chart axis: $1.2M.
    static func compact(_ cents: Double) -> String {
        let v = abs(cents / 100)
        // Steps sit just under the next unit, so 999,960 becomes $1M and not $1000K.
        for (size, unit) in [(1e9, "B"), (1e6, "M"), (1e3, "K")] where v >= size * 0.99995 {
            return format(cents / 100 / size, 0, max: v / size < 10 ? 2 : 1) + unit
        }
        return format(cents / 100, 0)
    }
    static func quantity(_ x: Double) -> String { x.formatted(.number.precision(.fractionLength(0...8)).locale(Locale(identifier: "en_US"))) }
}

/// Amounts for the screens that can hide them.
enum Money {
    /// Dots for the digits while hidden. The sign stays, and so does the dash for no figure.
    private static func masked(_ s: String) -> String {
        guard Privacy.shared.isHidden, s != "–" else { return s }
        return (s.hasPrefix("−") ? "−" : s.hasPrefix("+") ? "+" : "") + "$•••"
    }
    static func whole(_ cents: Int?) -> String { masked(PlanMoney.whole(cents)) }
    static func exact(_ cents: Int?) -> String { masked(PlanMoney.exact(cents)) }
    static func signed(_ cents: Int) -> String { masked(PlanMoney.signed(cents)) }
    static func price(_ dollars: Double?) -> String { masked(PlanMoney.price(dollars)) }
    /// For a chart's axis, which is left blank while hidden.
    static func compact(_ cents: Double) -> String { Privacy.shared.isHidden ? "" : PlanMoney.compact(cents) }
    /// The way someone would type it.
    static func typed(_ cents: Int) -> String { String(format: "%.2f", Double(cents) / 100) }
    /// Puts a minus in front or takes it away, because the number pad has no key for it.
    static func flipped(_ text: String) -> String { text.hasPrefix("-") ? String(text.dropFirst()) : "-" + text }
    /// Reads what someone typed. Nil when it isn't an amount.
    static func cents(_ text: String) -> Int? {
        let s = text.replacingOccurrences(of: "−", with: "-").filter { !"$, \u{a0}".contains($0) }
        guard s.range(of: #"^-?(\d+(\.\d*)?|\.\d+)$"#, options: .regularExpression) != nil,
              let d = Decimal(string: s, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        var x = d * 100, r = Decimal()
        NSDecimalRound(&r, &x, 0, .plain)
        // The server's own limit.
        guard abs(r) <= 100_000_000_000_000 else { return nil }
        return NSDecimalNumber(decimal: r).intValue
    }
}

func percent(_ x: Double, digits: Int = 1) -> String { String(format: "%.\(digits)f%%", x * 100).replacingOccurrences(of: "-", with: "−") }

/// A count of shares.
func quantity(_ x: Double) -> String { Privacy.shared.isHidden ? "•••" : PlanMoney.quantity(x) }

/// The server's dates are plain days such as 2026-12-30. Noon keeps them on that day in any time zone.
enum Day {
    static func date(_ iso: String) -> Date? {
        let p = iso.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12))
    }
    static func iso(_ d: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    // Put together by hand, because a date formatter is slow to make and lists ask for hundreds of these.
    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    static func label(_ iso: String?) -> String { parts(iso).map { "\(months[$0.month - 1].prefix(3)) \($0.day), \($0.year)" } ?? "–" }
    static func month(_ iso: String?) -> String { parts(iso).map { "\(months[$0.month - 1]) \($0.year)" } ?? "–" }
    private static func parts(_ iso: String?) -> (year: Int, month: Int, day: Int)? {
        let p = (iso ?? "").prefix(10).split(separator: "-").compactMap { Int($0) }
        return p.count == 3 && (1...12).contains(p[1]) ? (p[0], p[1], p[2]) : nil
    }
}
