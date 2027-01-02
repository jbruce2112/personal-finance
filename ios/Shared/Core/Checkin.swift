import Foundation

// What Update balances says, and which of its boxes the keyboard goes through.

extension CheckinResult {
    var savedTitle: String { "Saved \(saved) account\(saved == 1 ? "" : "s")" }
    var netNote: String { "Net worth \(Money.whole(net))" + (net == before ? "" : ", \(net > before ? "up" : "down") \(Money.whole(abs(net - before)))") }
}

extension Checkin {
    /// Under the accounts that need an update.
    static func footer(due: [Item]) -> String {
        "Enter what each account holds today. For debts, enter what you owe. Leave out any you don’t have yet." + (due.contains(where: \.hasPositions) ? " If you bought or sold something, edit the holdings first." : "")
    }
    /// Said where the accounts that need an update would be. Nil when some do, or right after saving.
    func emptyNote(saved: Bool) -> String? {
        guard items(due: true).isEmpty, !saved else { return nil }
        return accounts.isEmpty ? "There are no accounts to update yet." : "Everything is up to date. You can still change a balance below."
    }
    static func restTitle(_ count: Int) -> String { "Up to date (\(count))" }

    /// The buttons above the keyboard.
    struct Keys: Equatable {
        /// What the minus button is called. Nil when the box in use can't be negative.
        var sign: String?
        /// The box Next goes to.
        var next: Int?
    }
    static func keys(_ items: [Item], focused: Int?, showRest: Bool) -> Keys {
        let boxes = items.filter { !$0.hasPositions && ($0.due || showRest) }
        guard let at = boxes.firstIndex(where: { $0.id == focused }) else { return Keys() }
        return Keys(sign: boxes[at].account.signLabel, next: at + 1 < boxes.count ? boxes[at + 1].id : nil)
    }
}

extension Checkin.Item {
    var asOfNote: String {
        account.asOf == nil ? "\(account.kindLabel) · no balance yet" : "\(account.isDebt ? "Owed" : hasPositions ? "Holdings from" : "As of") \(Day.label(account.asOf))"
    }
    var priceNote: String? { oldPrice.map { "Uses a price from \(Day.label($0))" } }
    var holdingsPage: String { "/holdings/\(id)" }
    var sameLabel: String { "Same holdings in \(account.name)" }
    var editLabel: String { "Edit holdings in \(account.name) in the web app" }
    var placeholder: String { account.isDebt ? "Owed now" : "Balance now" }
    var fieldLabel: String { account.isDebt ? "Owed on \(account.name)" : "Balance of \(account.name)" }
    var noChangeLabel: String { "No change in \(account.name)" }
}

extension CheckinDraft {
    /// What's beside a box.
    enum Note: Equatable {
        case same
        case good(Int), bad(Int)
        case notNumber
        /// A button that fills the box with this.
        case fill(String)
        var text: String {
            switch self {
            case .same, .fill: "No change"
            case .good(let change), .bad(let change): Money.signed(change)
            case .notNumber: "Not a number"
            }
        }
    }
    func note(_ i: Checkin.Item) -> Note? {
        // One valued from its holdings has no box.
        guard !i.hasPositions else { return nil }
        if isFilled(i) {
            // More debt is bad news, more of anything else is good.
            if let d = change(i) { return d == 0 ? .same : (d > 0) == i.account.isDebt ? .bad(d) : .good(d) }
            return Money.cents(text(i)) == nil ? .notNumber : nil
        }
        guard i.due, let was = i.account.shown else { return nil }
        return .fill(Money.typed(was))
    }

    func count(_ items: [Checkin.Item]) -> Int { items.filter(isFilled).count }
    static func saveTitle(count: Int, busy: Bool) -> String { busy ? "Saving…" : count == 0 ? "Save" : "Save \(count) account\(count == 1 ? "" : "s")" }
    static func canSave(count: Int, busy: Bool) -> Bool { !busy && count > 0 }
    /// Whether the up to date accounts should show from the start: when there's nothing else, or so that something typed there isn't hidden.
    func opensRest(_ checkin: Checkin) -> Bool { checkin.items(due: true).isEmpty || checkin.items(due: false).contains(where: isFilled) }

    mutating func setSame(_ id: Int, _ on: Bool) { if on { same.insert(id) } else { same.remove(id) } }
    mutating func flip(_ id: Int) { typed[id] = Money.flipped(typed[id] ?? "") }
    /// Empties it after saving, unless something else was typed in the meantime.
    mutating func clear(ifStill sent: CheckinDraft) { if self == sent { self = CheckinDraft() } }
}
