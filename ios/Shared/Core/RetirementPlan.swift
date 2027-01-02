import Foundation

/// The figures behind the retirement page, in the server's units: cents, and fractions for percentages. Costs in `spend` are a month; the rest is a year or one time.
struct RetirementInput: Codable, Equatable {
    struct Line: Codable, Equatable {
        var name = ""
        var cents = 0.0
        /// The house loan payment, which paying off the house drops.
        var loan: Bool?
    }
    struct Pay: Codable, Equatable { var goal, salary, bonus, plan, planBonus, hsa, ira, other: Double }
    var age: Int
    var spend: [Line]
    var costs: [Line]
    var payoff: Bool
    /// Nil for today's mortgage balance.
    var owed: Double?
    var saving, growth, tax, withdrawal, inflation: Double
    var pay: Pay

    private enum Keys: String, CodingKey { case age, spend, costs, payoff, owed, saving, growth, tax, withdrawal, inflation, pay }
    /// The server wants an empty `owed` said, not left out.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(age, forKey: .age); try c.encode(spend, forKey: .spend); try c.encode(costs, forKey: .costs)
        try c.encode(payoff, forKey: .payoff); try c.encode(owed, forKey: .owed); try c.encode(saving, forKey: .saving)
        try c.encode(growth, forKey: .growth); try c.encode(tax, forKey: .tax); try c.encode(withdrawal, forKey: .withdrawal)
        try c.encode(inflation, forKey: .inflation); try c.encode(pay, forKey: .pay)
    }
    struct Body: Encodable { let input: RetirementInput }

    static let mostLines = 100
}

/// The server's answer for one set of figures, saved or just tried.
struct RetirementLook: Decodable {
    struct Limits: Decodable { let year, plan, ira, hsaSelf, hsaFamily: Int }
    struct More: Decodable {
        struct Need: Decodable { let annual, gross, pot, goal: Int }
        struct Bridge: Decodable { let years: Double; let need, have: Int }
        struct Pay: Decodable { let goal, plan, saved: Int; let share: Double? }
        let need: Need
        let bridge: Bridge
        let pay: Pay
    }
    let birthYear: Int?
    let investments: Int
    /// Investments that can be used at any age.
    let open: Int
    let mortgage: Int
    let limits: Limits
    let track: RetirementPage.Track?
    let terms: RetirementPage.Track.Terms?
    /// Both are missing until there's a birth year.
    let result: RetirementPage.Result?
    let more: More?

    private enum Keys: String, CodingKey { case birthYear, investments, open, mortgage, limits, track, result }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        birthYear = try c.decodeIfPresent(Int.self, forKey: .birthYear)
        investments = try c.decode(Int.self, forKey: .investments)
        open = try c.decode(Int.self, forKey: .open)
        mortgage = try c.decode(Int.self, forKey: .mortgage)
        limits = try c.decode(Limits.self, forKey: .limits)
        track = try c.decodeIfPresent(RetirementPage.Track.self, forKey: .track)
        terms = try c.decodeIfPresent(RetirementPage.Track.Terms.self, forKey: .track)
        result = try c.decodeIfPresent(RetirementPage.Result.self, forKey: .result)
        more = try c.decodeIfPresent(More.self, forKey: .result)
    }
}

/// The whole retirement page, for changing it.
struct RetirementDesk: Decodable {
    let input: RetirementInput
    /// Whether any figures have been saved.
    let started: Bool
    let look: RetirementLook

    private enum Keys: String, CodingKey { case input, started }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        input = try c.decode(RetirementInput.self, forKey: .input)
        started = try c.decode(Bool.self, forKey: .started)
        look = try RetirementLook(from: decoder)
    }
}

/// Figures typed but not saved. Typed over ones that have since been saved elsewhere, they'd undo those, so then they're dropped.
struct RetirementDraft: Equatable {
    private var from: RetirementInput?
    private var typed: RetirementInput?

    func input(over saved: RetirementInput) -> RetirementInput { from == saved ? typed ?? saved : saved }
    func isChanged(from saved: RetirementInput) -> Bool { input(over: saved) != saved }
    mutating func set(_ input: RetirementInput, over saved: RetirementInput) {
        from = input == saved ? nil : saved
        typed = input == saved ? nil : input
    }
}

// What the page says about the figures. It adds up what was typed at once, before the server has answered.

extension RetirementInput {
    var monthly: Double { spend.reduce(0) { $0 + (payoff && $1.loan == true ? 0 : $1.cents) } }
    var hasLoan: Bool { spend.contains { $0.loan == true } }
    func oneTime(mortgage: Int) -> Double { costs.reduce(payoff ? owed ?? Double(mortgage) : 0) { $0 + $1.cents } }
    func owedNote(mortgage: Int) -> String { mortgage > 0 ? "Blank uses today’s mortgage balance." : "You have no mortgage account to read this from." }
    func ageNote(now: Int) -> String {
        let years = age - now
        return years > 0 ? "\(years) \(years == 1 ? "year" : "years") from now" : "Now"
    }
}

extension RetirementLook {
    /// How the spending turns into a goal.
    func goalNote(_ d: RetirementInput) -> String? {
        guard let n = more?.need, n.annual > 0 else { return nil }
        let more = n.goal > n.pot ? ", and one-time costs make it \(Money.whole(n.goal))" : ""
        return "\(Money.whole(n.annual)) a year is \(Money.whole(n.gross)) before tax. At \(rateLabel(d.withdrawal)) withdrawn a year, that takes \(Money.whole(n.pot))\(more)."
    }
    /// Whether there's enough outside retirement accounts until they open.
    var bridgeNote: String? {
        guard let r = result, let m = more, !r.isEmpty, investments > 0 else { return nil }
        let b = m.bridge
        if b.years == 0 { return "You’d be past 59½ at your target age, so your retirement accounts are open to you without a penalty." }
        let costs = m.need.goal > m.need.pot ? ", with your one-time costs" : ""
        let end = b.have >= b.need ? "it’s covered" : "you’d be \(Money.whole(b.need - b.have)) short"
        return "Retiring at \(r.target) leaves \(Money.plain(b.years, digits: 1)) years before a 401k opens without a penalty. That takes about \(Money.whole(b.need))\(costs). If today’s split holds, your other investments would have about \(Money.whole(b.have)) by then, so \(end)."
    }
    var split: [(label: String, cents: Int)] {
        [("Brokerage and crypto, open at any age", open), ("Retirement accounts and HSA", investments - open)].filter { $0.1 > 0 }
    }

    var savedNote: String? {
        guard let p = more?.pay else { return nil }
        let share = p.share.map { ", \(percent($0)) of your gross income. That’s \(Money.whole(abs(p.saved - p.goal))) \(p.saved >= p.goal ? "over" : "short of") your goal of \(Money.whole(p.goal))" } ?? ""
        return "Total saved: \(Money.whole(p.saved))\(share)."
    }
    var limitsNote: String? {
        guard let p = more?.pay else { return nil }
        let over = p.plan > limits.plan ? ", which is \(Money.whole(p.plan - limits.plan)) over the limit" : ""
        return "401k total: \(Money.whole(p.plan))\(over). \(limits.year) limits: \(Money.whole(limits.plan)) for a 401k, \(Money.whole(limits.ira)) for an IRA, and \(Money.whole(limits.hsaSelf)) for an HSA or \(Money.whole(limits.hsaFamily)) for a family."
    }
    /// What the pay adds up to, when that isn't what's in use already.
    func savingFromPay(_ d: RetirementInput) -> Int? { more.flatMap { $0.pay.saved > 0 && Double($0.pay.saved) != d.saving ? $0.pay.saved : nil } }
}

extension RetirementPage.Track {
    /// What the comparison rests on.
    func basis(_ t: Terms) -> String { "From \(Day.label(date)), with \(Money.whole(t.saving)) saved a year and \(rateLabel(t.growth)) growth. This part is in actual dollars, so what’s expected includes \(rateLabel(t.inflation)) inflation." }
    struct Terms: Decodable { let saving: Int; let growth, inflation: Double }
    var newAccountsNote: String? {
        newAccounts == 0 ? nil : "\(newAccounts == 1 ? "An investment account was" : "\(newAccounts) investment accounts were") added since then, which changes the comparison. Start again to include \(newAccounts == 1 ? "it" : "them")."
    }
}

// What the page sends.

enum RetirementChange {
    static func save(_ input: RetirementInput) -> RetirementInput.Body { .init(input: input) }
    static func track(_ on: Bool) -> Change { Change(method: "PUT", path: "/retirement/track", body: ["on": .bool(on)]) }
    static func birthYear(_ text: String, now: Date = .now) throws -> Change {
        let t = text.trimmingCharacters(in: .whitespaces), last = Int(Day.iso(now).prefix(4))!
        if t.isEmpty { return Change(method: "PUT", path: "/settings", body: ["birthYear": .null]) }
        guard let year = Int(t), (1900...last).contains(year) else { throw Problem(message: "Enter a year from 1900 to \(last).") }
        return Change(method: "PUT", path: "/settings", body: ["birthYear": .int(year)])
    }
    /// What a saved retirement file holds. It's sent as it is, because the server brings files from older versions up to date.
    static func file(_ data: Data) throws -> Change {
        guard let all = try? JSONDecoder().decode([String: JSONValue].self, from: data), let input = all["retirement"], case .object = input else { throw Problem(message: "That isn’t a retirement file.") }
        return Change(method: "PUT", path: "/retirement", body: ["input": input])
    }
}

// What the charts say at one point.

extension RetirementPage.Result {
    func reading(_ age: Double) -> RetirementPage.Point? { shown.min { abs(Double($0.age) - age) < abs(Double($1.age) - age) } }
}
extension RetirementPage.Track {
    /// The nearest day with a figure, and what each line has on it.
    func reading(_ at: Date) -> (date: Date, lines: [String])? {
        let all = lines
        guard let date = all.flatMap(\.points).map(\.date).min(by: { abs($0.timeIntervalSince(at)) < abs($1.timeIntervalSince(at)) }) else { return nil }
        return (date, [Day.label(Day.iso(date))] + all.reversed().compactMap { l in l.points.first { $0.date == date }.map { "\(l.id) \(Money.whole($0.cents))" } })
    }
}

/// What the figures being typed on the retirement page come to, and what went wrong working that out.
struct RetirementTrial {
    private(set) var look: RetirementLook?
    private var failure: (input: RetirementInput, problem: Problem)?

    mutating func answered(_ look: RetirementLook) { self.look = look; failure = nil }
    /// True when it's worth asking again by itself, because the server was out of reach.
    mutating func failed(_ error: Error, for input: RetirementInput) -> Bool {
        let problem = error as? Problem ?? Problem(message: error.localizedDescription)
        failure = (input, problem)
        return problem.kind == .offline
    }
    func message(for input: RetirementInput) -> String? { failure.flatMap { $0.input == input ? $0.problem.message : nil } }
    /// Only a refusal of the figures on the page stands in the way of saving them. The server checks again anyway.
    func refuses(_ input: RetirementInput) -> Bool { failure.map { $0.input == input && $0.problem.refused } ?? false }
}
