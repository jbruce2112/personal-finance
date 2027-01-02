import Foundation

/// What retirement needs and when savings get there. The server does the sums, in today's money.
struct RetirementPage: Decodable {
    struct Input: Decodable { let growth: Double }
    struct Need: Decodable { let annual: Int; let goal: Int }
    struct Point: Decodable, Identifiable { let date: String; let age: Int; let cents: Int; var id: String { date } }
    struct Rate: Decodable, Identifiable { let growth: Double; let cents: Int; let reached: Int?; var id: Double { growth } }
    struct Result: Decodable {
        let age: Int
        let target: Int
        let need: Need
        let atTarget: Int
        let surplus: Int
        let goalAge: Int?
        let progress: Double?
        let points: [Point]
        let rates: [Rate]

        /// Nothing has been entered on the web page yet.
        var isEmpty: Bool { need.annual <= 0 }
        var good: Bool { surplus >= 0 }
        var headline: String { goalAge.map { $0 <= age ? "Already" : "At age \($0)" } ?? "Not by age 100" }

        var verdict: String {
            "At \(target) you’d have \(Money.whole(atTarget)). " + (good ? "That covers your goal, with \(Money.whole(surplus)) to spare." : "That’s \(Money.whole(-surplus)) short of your goal.")
        }
        /// The line stops well above the goal, so that a long, fast climb doesn't flatten it.
        var shown: [Point] {
            let top = 1.5 * Double(max(need.goal, atTarget))
            guard let over = points.firstIndex(where: { Double($0.cents) > top }) else { return points }
            return Array(points.prefix(max(2, over)))
        }
    }

    /// The projection as it was on `date`, in the dollars of each day, beside what really happened.
    struct Track: Decodable {
        struct Past: Decodable, Identifiable { let date: String; let cents: Int; let expected: Int?; var id: String { date } }
        struct Next: Decodable, Identifiable { let date: String; let cents: Int; var id: String { date } }
        let date: String
        let age: Int
        /// Missing once the projection has run out.
        let expected: Int?
        let newAccounts: Int
        /// Until when it's too early to say ahead or behind. Missing after that, and from an older server.
        let earlyUntil: String?
        /// Real balances from before the projection began. Missing from an older server.
        let before: [Next]?
        let history: [Past]
        let ahead: [Next]

        func verdict(now: Int) -> String {
            guard let expected else { return "You’ve passed \(age), the age this projection ran to." }
            if let earlyUntil { return "Too early to tell. From \(Day.label(earlyUntil)), this says whether you’re ahead or behind." }
            let off = now - expected
            return off == 0 ? "You’re right where you expected to be." : "You’re \(Money.whole(abs(off))) \(off < 0 ? "behind" : "ahead of") where you expected to be."
        }
    }

    /// Today, on the server.
    let date: String
    let birthYear: Int?
    let investments: Int
    let input: Input
    /// Missing until tracking is started in the web app.
    let track: Track?
    /// Missing until there's a birth year.
    let result: Result?

    var rate: String { rateLabel(input.growth) }
}

/// With as many digits as it needs, up to two.
func rateLabel(_ x: Double) -> String {
    let n = (x * 10_000).rounded()
    return percent(x, digits: n.truncatingRemainder(dividingBy: 100) == 0 ? 0 : n.truncatingRemainder(dividingBy: 10) == 0 ? 1 : 2)
}

/// The age a goal is reached, in words.
func when(_ age: Int?, now: Int) -> String { age.map { $0 <= now ? "Now" : "Age \($0)" } ?? "Not by 100" }

// What the retirement page says.

extension RetirementPage {
    var goalTitle: String { "At \(rate) a year, your goal" }
    /// The goal at the other returns; the one in use is the headline.
    var otherRates: [Rate] { result?.rates.filter { $0.growth != input.growth } ?? [] }
}

extension RetirementPage.Rate {
    var label: String { "\(rateLabel(growth)) a year" }
}

extension RetirementPage.Result {
    var targetNote: String { "Your target is age \(target)." }
    var savedNote: String? { progress.map { "\(percent($0)) of your goal saved" } }
    var atTargetTitle: String { "Savings at \(target)" }
    /// The ages the chart spans. A chart needs two.
    var ages: ClosedRange<Int> { age...max(age + 1, shown.last?.age ?? age) }
    /// The chart read out.
    func spoken(rate: String) -> String { "Savings by age at \(rate) a year. \(headline) for the goal of \(Money.whole(need.goal))." }
}

extension RetirementPage.Track {
    /// How things stand. Having exactly what was expected counts as on track.
    enum Pace: Equatable { case ended, early, behind, onTrack }
    func pace(now: Int) -> Pace {
        guard let expected else { return .ended }
        return earlyUntil != nil ? .early : now < expected ? .behind : .onTrack
    }

    struct Line: Identifiable {
        let isExpected: Bool
        let points: [DayAmount]
        var id: String { isExpected ? "Expected" : "Your investments" }
    }
    /// What was expected, then what really happened.
    var lines: [Line] {
        func point(_ day: String, _ cents: Int?) -> DayAmount? {
            guard let date = Day.date(day), let cents else { return nil }
            return DayAmount(date: date, cents: cents)
        }
        let expected = history.compactMap { point($0.date, $0.expected) } + ahead.compactMap { point($0.date, $0.cents) }
        let real = (before ?? []).compactMap { point($0.date, $0.cents) } + history.compactMap { point($0.date, $0.cents) }
        return [Line(isExpected: true, points: expected), Line(isExpected: false, points: real)]
    }
    /// Whether the word "Today" goes above its dot: on the side away from the projection, so the line doesn't cross it.
    var todayIsAbove: Bool {
        let lines = lines, now = lines[1].points.last
        return (now?.cents ?? 0) > (lines[0].points.first { $0.date == now?.date }?.cents ?? .max)
    }
    /// The chart read out.
    var spoken: String { "Your investments since \(Day.label(before?.first?.date ?? date)), beside what you expected" }
    var footer: String {
        "Compared with your projection from \(Day.label(date)), in actual dollars, so it includes inflation.\(newAccounts > 0 ? " Investment accounts added since then change the comparison." : "")"
    }
}
