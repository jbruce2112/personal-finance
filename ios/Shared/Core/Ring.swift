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

// What the investments page and its rings say.

extension Ring {
    /// One slice says nothing.
    var isWorthDrawing: Bool { slices.count > 1 }
    /// Nil when every share is in the ring.
    var belowNote: String? {
        below.isEmpty ? nil : "Leaves out \(below.map { "\($0.label) (\(Money.whole($0.cents)))" }.joined(separator: ", ")), because a share can’t be below zero."
    }
    /// Picking the same one again goes back to the total.
    static func pick(_ key: String?, from picked: String?) -> String? { key == picked ? nil : key }
    /// The gap beside a slice, which shrinks with it, so a tiny one still shows.
    func gap(_ s: Slice) -> Double { slices.count > 1 ? min(1, share(s) * 120) : 0 }
    /// What the middle says: the picked slice, or the total.
    func middle(_ picked: Slice?) -> (label: String, cents: Int, share: String?) {
        (picked?.label ?? "Total", picked?.cents ?? total, picked.map { percent(share($0)) })
    }
}

extension Holdings {
    var unlistedNote: String? { unlistedCents == 0 ? nil : "Includes \(Money.whole(unlistedCents)) in accounts that only have a total balance." }
    func share(_ x: Holding) -> Double { Double(x.cents) / Double(max(1, total)) }
}

extension Holdings.Quotes {
    /// When prices were last fetched, and what got none. `time` words the moment in the phone's time zone.
    func note(time: (Date) -> String = { $0.formatted(date: .abbreviated, time: .shortened) }) -> String? {
        guard let last, let updated = updatedNote(time: time) else { return nil }
        // A key starts with two characters that say what kind it is, such as T: for a ticker.
        guard !last.failed.isEmpty else { return updated }
        return "\(updated) No new price for \(last.failed.map { String($0.key.dropFirst(2)) }.joined(separator: ", "))."
    }
    func updatedNote(time: (Date) -> String = { $0.formatted(date: .abbreviated, time: .shortened) }) -> String? {
        guard enabled, let last else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return "Updated \(f.date(from: last.at).map(time) ?? Day.label(last.at))."
    }
}

extension Holdings.Holding {
    var title: String { symbol.isEmpty ? name : symbol }
    /// The name under the symbol, when there are both.
    var subtitle: String? { symbol.isEmpty || name.isEmpty ? nil : name }
    /// Its share of all investments, what it is at its price, and what it has gained.
    func line(share: Double) -> String {
        [percent(share), key == "CASH" ? nil : sharesAtPrice(quantity, price), gain.map { "\($0 < 0 ? "loss" : "gain") \(Money.whole(abs($0)))" }].compactMap { $0 }.joined(separator: " · ")
    }
    var owners: String { accounts.map(\.name).joined(separator: ", ") }
}
