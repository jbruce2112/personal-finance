import Foundation

/// A file the server makes, to be saved on this Mac.
enum ServerFile: Equatable {
    case backup, copy(String), retirement, cashPlan, oldPlans

    var path: String {
        switch self {
        case .backup: "/backup"
        case .copy(let name): "/backups/\(name)"
        case .retirement: "/retirement/export"
        case .cashPlan: "/cash/export"
        case .oldPlans: "/plans/export"
        }
    }
    /// The same names the web app gives them.
    func name(today: Date = .now) -> String {
        let day = Day.iso(today)
        return switch self {
        case .backup: "personal-finance-\(day).db"
        case .copy(let name): name
        case .retirement: "retirement-\(day).json"
        case .cashPlan: "cash-plan-\(day).json"
        case .oldPlans: "plans-\(day).json"
        }
    }
}

extension Session {
    /// Making a backup of everything can take a while.
    func file(_ f: ServerFile) async throws -> Data { try await run { try await $0.data("GET", f.path, slow: true) } }
}

/// The copies of the data that the server keeps.
struct Backups: Decodable {
    struct Copy: Decodable, Identifiable {
        let name, date, kind: String
        let bytes: Int
        var id: String { name }
        var note: String { "\(kind == "upgrade" ? "Before an upgrade" : "Daily") · \(size)" }
        var size: String { bytes < 1_000_000 ? "\(max(1, Int((Double(bytes) / 1000).rounded()))) KB" : String(format: "%.1f MB", Double(bytes) / 1_000_000) }
    }
    let failed: Bool
    let copies: [Copy]
    var title: String? { copies.first.map { "Saved copies (\(copies.count)), latest \(Day.label($0.date))" } }
}

/// What's kept on the server for every device.
struct ServerSettings: Decodable {
    let quotes: Bool
    let birthYear: Int?
    /// Plans from a page the web app no longer has.
    let plans: Int?
    var plansNote: String? {
        guard let plans, plans > 0 else { return nil }
        return "The Plan page is gone, but your \(plans == 1 ? "saved plan is" : "\(plans) saved plans are") still in the database."
    }
}
