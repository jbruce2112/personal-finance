import Foundation

/// Shares of one total for a ring chart, largest first. The ten largest are named and any more are added up as "Other".
struct Ring: Equatable {
    struct Share: Equatable { let key: String; let label: String; let cents: Int }
    struct Slice: Equatable, Identifiable {
        let key: String
        let label: String
        let cents: Int
        /// Which of the chart colors it takes, from 1 to 10. Nil for "Other".
        let color: Int?
        var id: String { key }
    }
    let slices: [Slice]
    let total: Int
    /// A share can't be below zero, so these are left out.
    let below: [Share]

    init(_ shares: [Share]) {
        let some = shares.filter { $0.cents > 0 }.sorted { $0.cents > $1.cents }, rest = some.dropFirst(10)
        // The ring ends beside the first slice, and violet (6) is hard to tell from blue (1), so six slices end on green (7).
        var s = some.prefix(10).enumerated().map { i, x in Slice(key: x.key, label: x.label, cents: x.cents, color: some.count == 6 && i == 5 ? 7 : i + 1) }
        if let first = rest.first { s.append(Slice(key: " other", label: rest.count > 1 ? "Other (\(rest.count))" : first.label, cents: rest.reduce(0) { $0 + $1.cents }, color: nil)) }
        slices = s
        total = some.reduce(0) { $0 + $1.cents }
        below = shares.filter { $0.cents < 0 }
    }

    func share(_ s: Slice) -> Double { Double(s.cents) / Double(max(1, total)) }

    /// The slice at a point, measured from the middle of the ring. Nil in the hole and outside.
    func slice(x: Double, y: Double, inner: Double, outer: Double) -> Slice? {
        let r = (x * x + y * y).squareRoot()
        guard r >= inner, r <= outer else { return nil }
        // Clockwise from the top, as a share of the whole turn.
        var turn = atan2(x, -y) / (2 * .pi)
        if turn < 0 { turn += 1 }
        var end = 0.0
        for s in slices { end += share(s); if turn < end { return s } }
        return slices.last
    }
}

extension Holdings {
    var byHolding: Ring {
        Ring(holdings.map { .init(key: $0.key, label: $0.symbol.isEmpty ? $0.name : $0.symbol, cents: $0.cents) } + (unlistedCents == 0 ? [] : [.init(key: " unlisted", label: "Not itemized", cents: unlistedCents)]))
    }
    var byAccount: Ring { Ring((accounts ?? []).map { .init(key: String($0.id), label: $0.name, cents: $0.cents) }) }
    /// The ones to list: every open account, and a closed one that still holds something.
    var shownAccounts: [Place] { (accounts ?? []).filter { !$0.closed || $0.cents != 0 } }
}
