import Foundation

// What the sheets on the investments page send.

extension Session {
    /// Saves a change that may need a new price, and asks for one. The change stands even if no price comes.
    func saveThenPrice(_ c: Change) async throws {
        _ = try await run { try await $0.data(c.method, c.path, body: c.body) }
        _ = try? await run { try await $0.data("POST", "/prices/refresh", body: JSONValue.object([:]), slow: true) }
        refresh()
    }
}

extension Holdings.Holding {
    struct Spot: Equatable, Identifiable { let id: Int; let name: String; var quantity: Double }
    /// A file can list one holding in several lots, so an account can come up more than once.
    var spots: [Spot] {
        accounts.reduce(into: []) { out, a in
            if let i = out.firstIndex(where: { $0.id == a.id }) { out[i].quantity += a.quantity ?? 0 } else { out.append(Spot(id: a.id, name: a.name, quantity: a.quantity ?? 0)) }
        }
    }
    var isCash: Bool { key == "CASH" }
    /// Where a price comes from, when that isn't simply its own ticker.
    var priceNote: String? {
        if isCash { return nil }
        if let proxy { return "price follows \(proxy.symbol)" }
        guard let quoteSymbol, !quoteSymbol.isEmpty else { return "price entered by hand" }
        return quoteSymbol == symbol ? nil : "price of \(quoteSymbol)"
    }
}

extension Holdings.Quotes {
    /// Why some prices weren't updated. A reason can hold a price, which hiding amounts covers.
    func failures(isHidden: Bool) -> [String] {
        guard enabled, let last else { return [] }
        return last.failed.map { f in
            "\(f.key.dropFirst(2)): \(isHidden ? f.reason.replacingOccurrences(of: #"\d+\.\d+"#, with: "•••", options: .regularExpression) : f.reason)"
        }
    }
}

/// How much of one holding each account has.
struct AmountsForm {
    struct Row: Identifiable, Equatable {
        let id: Int
        let name: String
        let was: String
        var text: String
        var isGone: Bool { Money.number(text) == 0 }
    }
    let holding: Holdings.Holding
    var rows: [Row]

    init(_ h: Holdings.Holding) {
        holding = h
        rows = h.spots.map { s in
            let t = Money.plain(s.quantity, digits: 8)
            return Row(id: s.id, name: s.name, was: t, text: t)
        }
    }

    func label(_ r: Row) -> String { "\(holding.isCash ? "Dollars" : "Quantity") in \(r.name)" }
    var note: String {
        let gain = holding.gain == nil ? "" : " Changing an amount clears its gain or loss until you import a file with the new cost."
        return "Counts from today; earlier days keep the old amount.\(gain) To change the ticker or name, open \(rows.map(\.name).joined(separator: " or ")) and edit its holdings."
    }
    /// Nil when nothing was changed.
    func request() throws -> Change? {
        let changed: [JSONValue] = try rows.filter { $0.text != $0.was }.map { r in
            guard let n = Money.number(r.text) else { throw Problem(message: "Enter the amount in \(r.name) as a number, or 0 to remove it.") }
            return ["id": .int(r.id), "quantity": .number(n)]
        }
        return changed.isEmpty ? nil : Change(method: "PUT", path: "/holdings", body: ["key": .text(holding.key), "accounts": .list(changed)])
    }
}

/// One more holding in an account that lists them.
struct NewHoldingForm {
    var account: Int
    var symbol = "", name = "", quantity = "", price = ""

    var canSave: Bool { !quantity.trimmingCharacters(in: .whitespaces).isEmpty }
    func request() throws -> Change {
        guard let n = Money.number(quantity) else { throw Problem(message: "Enter the quantity as a number.") }
        var cost: JSONValue = .null
        if !price.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let p = Money.number(price), p >= 0 else { throw Problem(message: "Enter the price as a number.") }
            cost = .number(p)
        }
        return Change(method: "POST", path: "/holdings", body: ["account": .int(account), "symbol": .text(symbol), "name": .text(name), "quantity": .number(n), "price": cost])
    }
}

/// Where the price of a holding comes from.
struct PriceForm {
    enum Mode: String, CaseIterable, Identifiable {
        case ticker, index, hand
        var id: Self { self }
        var label: String {
            switch self {
            case .ticker: "Look up a ticker"
            case .index: "Follow an index from a known price"
            case .hand: "I’ll enter it"
            }
        }
    }
    let holding: Holdings.Holding
    var mode: Mode
    var symbol: String
    var price: String
    var date: Date

    init(_ h: Holdings.Holding, now: Date = .now) {
        holding = h
        mode = h.proxy != nil ? .index : (h.quoteSymbol ?? "").isEmpty ? .hand : .ticker
        symbol = h.proxy?.symbol ?? h.quoteSymbol ?? ""
        price = h.proxy.map { Money.plain($0.nav, digits: 8) } ?? ""
        date = h.proxy.flatMap { Day.date($0.date) } ?? now
    }

    var tickerLabel: String { mode == .index ? "Ticker to follow" : "Ticker" }
    var note: String? {
        switch mode {
        case .ticker: "As Yahoo Finance writes it. Coins look like BTC-USD."
        case .index: "For funds with no public price, such as a 401(k) trust that tracks the US market (VTI)."
        case .hand: nil
        }
    }
    private var ticker: String { symbol.trimmingCharacters(in: .whitespaces) }
    var canSave: Bool {
        switch mode {
        case .ticker: !ticker.isEmpty
        case .index: !ticker.isEmpty && !price.isEmpty
        case .hand: true
        }
    }
    func request() throws -> Change {
        var body: [String: JSONValue] = ["key": .text(holding.key)]
        func known() throws -> Double {
            guard let p = Money.number(price), p > 0 else { throw Problem(message: "Enter the price as a number above 0.") }
            return p
        }
        switch mode {
        case .ticker: body["quoteSymbol"] = .text(ticker)
        case .index: body["proxy"] = ["symbol": .text(ticker), "nav": .number(try known()), "date": .text(Day.iso(date))]
        case .hand:
            body["quoteSymbol"] = ""
            if !price.trimmingCharacters(in: .whitespaces).isEmpty { body["price"] = .number(try known()) }
        }
        return Change(method: "PUT", path: "/securities", body: .object(body))
    }
}
