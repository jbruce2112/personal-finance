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

func rateLabel(_ x: Double) -> String { percent(x, digits: (x * 1000).rounded().truncatingRemainder(dividingBy: 10) == 0 ? 0 : 1) }

/// The age a goal is reached, in words.
func when(_ age: Int?, now: Int) -> String { age.map { $0 <= now ? "Now" : "Age \($0)" } ?? "Not by 100" }
