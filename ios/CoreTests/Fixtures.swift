import Foundation
@testable import FinanceCore

// Made-up answers from the server, put together as JSON and read the way the app reads them.
// A nil value is left out, which is also what an older server does.
typealias JSON = [String: Any]

func json(_ pairs: [String: Any?]) -> JSON { pairs.compactMapValues { $0 } }
func decode<T: Decodable>(_ object: JSON) throws -> T { try Client.decode(JSONSerialization.data(withJSONObject: object)) }

func account(id: Int = 1, name: String = "Bank", kind: String = "checking", group: String = "cash", cents: Int? = 0, asOf: String? = nil, closed: Bool = false, paidOff: Bool? = nil, due: Bool? = nil, inRange: Bool? = nil) -> JSON {
    json(["id": id, "name": name, "kind": kind, "group": group, "cents": cents, "asOf": asOf, "closed": closed, "paidOff": paidOff, "due": due, "inRange": inRange])
}

func overview(net: Int = 0, assets: Int = 0, debts: Int = 0, byGroup: [String: Int] = [:], accounts: [JSON] = [], series: [JSON] = [], goals: [JSON] = [], why: JSON? = nil) throws -> Overview {
    try decode(json(["net": net, "assets": assets, "debts": debts, "byGroup": byGroup, "accounts": accounts, "series": series, "goals": goals, "why": why]))
}

func change(period: String? = nil, since: String = "2030-01-01", cents: Int, pct: Double? = nil, added: [JSON] = []) -> JSON {
    json(["period": period, "since": since, "cents": cents, "pct": pct, "added": added])
}

func point(_ date: String, net: Int = 0, assets: Int = 0, debts: Int = 0) -> JSON { ["date": date, "net": net, "assets": assets, "debts": debts] }
func goal(cents: Int, current: Int, basis: String = "investments") -> JSON { ["id": 0, "name": "Retirement", "cents": cents, "basis": basis, "current": current] }
func period(_ id: String = "2030-03", from: String = "2030-02-28", to: String = "2030-03-31", cents: Int = 0, parts: [JSON] = []) -> JSON { ["id": id, "from": from, "to": to, "cents": cents, "parts": parts] }
func day(_ iso: String) -> Date { Day.date(iso)! }

func balance(id: Int = 1, date: String = "2030-01-31", cents: Int = 100) -> JSON { ["id": id, "date": date, "cents": cents] }
func position(key: String = "T:AAA", symbol: String = "AAA", name: String = "A fund", quantity: Double = 1, current: Double? = nil) -> JSON {
    json(["id": 1, "key": key, "symbol": symbol, "name": name, "quantity": quantity, "cents": 100, "current": current])
}
func transaction(id: Int = 1, date: String = "2030-01-31", payee: String = "Shop", category: String = "") -> JSON { ["id": id, "date": date, "cents": -100, "payee": payee, "memo": "", "category": category] }
func detail(_ account: JSON, balances: [JSON] = [], transactions: [JSON] = [], count: Int? = nil, positions: [JSON]? = nil, outlook: JSON? = nil) throws -> AccountDetail {
    try decode(account.merging(json(["balances": balances, "transactions": transactions, "transactionCount": count ?? transactions.count, "positions": positions, "outlook": outlook])) { $1 })
}

func checkinItem(_ account: JSON, due: Bool = true, hasPositions: Bool = false, oldPrice: String? = nil) -> JSON {
    account.merging(json(["due": due, "hasPositions": hasPositions, "oldPrice": oldPrice])) { $1 }
}
func checkin(_ items: [JSON]) throws -> Checkin { try decode(["accounts": items]) }

func row(_ kind: String = "amount", _ date: String = "2030-02-01", name: String = "x", cents: Int = -5, balance: Int = 0, _ more: JSON = [:]) -> JSON {
    ["kind": kind, "date": date, "name": name, "cents": cents, "balance": balance, "side": 0].merging(more) { $1 }
}
func year(_ year: Int = 2030, rows: [JSON] = [], end: Int = 0, low: Int = 0, lowDate: String? = nil, lowName: String = "x", ahead: JSON? = nil, under: JSON? = nil, target: JSON? = nil, loanStart: Int? = nil, loanEnd: Int? = nil) -> JSON {
    json(["year": year, "main": "Fund", "target": target, "start": 0, "end": end, "saved": 0, "loanStart": loanStart, "loanEnd": loanEnd, "sideEnd": 0,
          "low": ["date": lowDate ?? "\(year)-02-01", "cents": low, "name": lowName], "ahead": ahead, "under": under, "rows": rows])
}
func cashPage(today: String = "2030-03-15", cushion: Int = 0, loan: String? = nil, payoff: String? = nil, fund: JSON? = nil, years: [JSON] = []) throws -> CashPage {
    let settings = json(["cushion": cushion, "loan": loan.map { ["name": $0, "date": "2030-01-01"] }])
    return try decode(json(["today": today, "settings": settings, "payoff": payoff, "follow": fund.map { ["fund": $0] }, "years": years]))
}

func ageAmount(_ age: Int, _ cents: Int) -> JSON { ["date": "\(1990 + age)-12-31", "age": age, "cents": cents] }
func retirement(growth: Double = 0.07, age: Int = 40, goal: Int = 1000, atTarget: Int = 500, progress: Double? = nil, points: [JSON] = [], rates: [JSON] = [], track: JSON? = nil) throws -> RetirementPage {
    let result = json(["age": age, "target": 62, "need": ["annual": 1, "goal": goal], "atTarget": atTarget, "surplus": atTarget - goal, "progress": progress, "points": points, "rates": rates])
    return try decode(json(["date": "2030-03-15", "birthYear": 1990, "investments": 0, "input": ["growth": growth], "result": result, "track": track]))
}
func track(expected: Int? = 100, earlyUntil: String? = nil, newAccounts: Int = 0, before: [JSON]? = nil, history: [JSON] = [], ahead: [JSON] = []) throws -> RetirementPage.Track {
    try decode(json(["date": "2030-01-15", "age": 62, "expected": expected, "newAccounts": newAccounts, "earlyUntil": earlyUntil, "before": before, "history": history, "ahead": ahead]))
}

func holding(key: String = "T:AAA", symbol: String = "AAA", name: String = "A fund", quantity: Double = 1, cents: Int = 100, costCents: Int = 0, costKnown: Bool = false, price: Double? = nil, accounts: [String] = ["Broker"]) -> JSON {
    json(["key": key, "symbol": symbol, "name": name, "quantity": quantity, "cents": cents, "costCents": costCents, "costKnown": costKnown, "price": price,
          "accounts": accounts.enumerated().map { ["id": $0.offset, "name": $0.element] }])
}
func holdings(_ list: [JSON] = [], unlisted: Int = 0, enabled: Bool = true, at: String? = nil, failed: [String] = []) throws -> Holdings {
    let last: JSON? = at.map { ["at": $0, "failed": failed.map { ["key": $0, "reason": "x"] }] }
    return try decode(["holdings": list, "unlistedCents": unlisted, "quotes": json(["enabled": enabled, "last": last])])
}
