import Foundation

struct PlanPage: Decodable {
    struct Figures: Decodable { let net: Int; let investments: Int; subscript(_ b: Basis) -> Int { b == .net ? net : investments } }
    struct Now: Decodable { let date: String; let net: Int; let investments: Int; subscript(_ b: Basis) -> Int { b == .net ? net : investments } }
    struct Goal: Decodable, Identifiable {
        let id: Int
        let name: String
        let cents: Int
        let basis: Basis
        let year: Int?
        /// 1 when the target is in today's money and rises with inflation.
        let inflate: Int
    }
    struct Row: Decodable, Identifiable {
        let date: String
        let year: Int
        let net: Int
        let investments: Int
        /// Divide by this to get today's money.
        let inflation: Double
        let income: Int
        var id: String { date }
        func value(_ b: Basis, real: Bool) -> Int { inToday(b == .net ? net : investments, real) }
        func income(real: Bool) -> Int { inToday(income, real) }
        private func inToday(_ cents: Int, _ real: Bool) -> Int { real ? Int((Double(cents) / inflation).rounded()) : cents }
    }
    struct GoalResult: Decodable { let id: Int; let reached: String?; let done: Bool; let margin: Int? }
    struct Result: Decodable { let rows: [Row]; let goals: [GoalResult]; let runsOut: Int? }
    struct Assumptions: Decodable { let endYear: Int; let withdrawal: Double }
    struct Scenario: Decodable, Identifiable { let id: Int; let name: String; let plan: Assumptions; let result: Result }
    struct Track: Decodable { let scenarioId: Int; let name: String; let date: String; let planned: Figures?; let newAccounts: Int }

    let now: Now
    let history: [Now]
    let birthYear: Int?
    let goals: [Goal]
    let scenarios: [Scenario]
    let track: Track?

    /// The plan that was picked, else the tracked one, else the first.
    func scenario(_ picked: Int?) -> Scenario? {
        scenarios.first { $0.id == picked } ?? scenarios.first { $0.id == track?.scenarioId } ?? scenarios.first
    }
    func age(in year: Int) -> Int? { birthYear.map { year - $0 } }

    func target(_ g: Goal, in r: Row, real: Bool) -> Int {
        let then = g.inflate != 0 ? Double(g.cents) * r.inflation : Double(g.cents)
        return Int((real ? then / r.inflation : then).rounded())
    }
}

/// How a goal fares under one plan, in words.
struct GoalStatus: Equatable {
    let good: Bool
    let label: String
    let detail: String

    init(_ g: PlanPage.Goal, _ r: PlanPage.GoalResult, endYear: Int) {
        if r.done { good = true; label = "Reached"; detail = ""; return }
        good = r.margin.map { $0 >= 0 } ?? (r.reached != nil)
        label = good ? "On track" : r.margin != nil ? "Behind" : "Not reached"
        var parts = [r.reached.map { "This plan gets there in \($0.prefix(4))." } ?? "This plan doesn’t get there by \(String(max(endYear, g.year ?? 0)))."]
        if let m = r.margin, m < 0, let y = g.year { parts.append("It’s \(Money.whole(-m)) short at the end of \(String(y)).") }
        detail = parts.joined(separator: " ")
    }
}
