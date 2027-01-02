import Foundation

/// Something to save for, with what it costs line by line.
struct Project: Decodable, Identifiable {
    struct Item: Decodable, Equatable { let name: String; let cents: Int; let done: Bool }
    let id: Int
    let name: String
    let cents: Int
    let done: Bool
    let items: [Item]
    /// Its event in the cash plan, and the day it's on.
    let eventId: Int?
    let date: String?
    let savingIn: [Int]

    private var paid: Int { items.filter(\.done).reduce(0) { $0 + $1.cents } }
    private var count: Int { items.filter(\.done).count }
    /// How much of it is done, once some of it is and some isn't.
    var progress: Double? { count > 0 && !done ? cents > 0 ? min(1, max(0, Double(paid) / Double(cents))) : 0 : nil }
    var progressNote: String { "\(count) of \(items.count) done. \(PlanMoney.whole(cents - paid)) still to go." }
    var uses: [String] {
        let list = savingIn.map(String.init), years = list.count > 2 ? list.dropLast().joined(separator: ", ") + " and " + list.last! : list.joined(separator: " and ")
        return [date.map { "In the cash plan on \(Day.label($0))" }, list.isEmpty ? nil : "Savings target in the cash plan for \(years)"].compactMap { $0 }
    }
    var deleteTitle: String { eventId == nil ? "Delete Project" : "Delete It and Its Event" }
    var delete: Change { Change(method: "DELETE", path: "/cash/projects/\(id)") }
}

struct ProjectsPage: Decodable {
    let projects: [Project]
    /// Broken-down projects first, and finished ones last.
    var sorted: [Project] {
        func rank(_ p: Project) -> Int { p.done ? 2 : p.items.isEmpty ? 1 : 0 }
        return projects.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }
}

/// A new project, or changes to one.
struct ProjectForm {
    struct Line: Identifiable, Equatable {
        let id: Int
        var name = "", cost = ""
        var done = false
        var isBlank: Bool { (name + cost).allSatisfy(\.isWhitespace) }
    }
    let old: Project?
    var name: String
    var cost: String
    var done: Bool
    var lines: [Line] = []
    private var nextId = 0

    init(_ p: Project? = nil) {
        old = p
        name = p?.name ?? ""
        cost = p.map { Self.dollars($0.cents) } ?? ""
        done = p?.done ?? false
        lines = (p?.items ?? []).map { line($0.name, Self.dollars($0.cents), $0.done) }
    }
    private static func dollars(_ c: Int) -> String { c % 100 == 0 ? String(c / 100) : String(format: "%.2f", Double(c) / 100) }
    private mutating func line(_ name: String = "", _ cost: String = "", _ done: Bool = false) -> Line { nextId += 1; return Line(id: nextId, name: name, cost: cost, done: done) }

    var title: String { old.map { "Edit \($0.name)" } ?? "Add a Project" }
    var canSave: Bool { !name.allSatisfy(\.isWhitespace) }
    var total: Int { lines.reduce(0) { $0 + (Money.cents($1.cost) ?? 0) } }

    mutating func addLine() { lines.append(line()) }
    mutating func remove(_ id: Int) { lines.removeAll { $0.id == id } }
    mutating func move(_ id: Int, to: Int) {
        guard let from = lines.firstIndex(where: { $0.id == id }), lines.indices.contains(to), from != to else { return }
        lines.insert(lines.remove(at: from), at: to)
    }
    /// Puts rows copied from a spreadsheet where a line is, and keeps the line if it has something in it. False when the text has no such rows.
    mutating func paste(_ text: String, at id: Int? = nil) -> Bool {
        let rows = Self.pasted(text)
        guard !rows.isEmpty else { return false }
        let new = rows.map { line($0.name, $0.cost, $0.done) }, at = lines.firstIndex { $0.id == id } ?? lines.lastIndex(where: \.isBlank)
        if let at { lines.replaceSubrange(at...at, with: (lines[at].isBlank ? [] : [lines[at]]) + new) } else { lines += new }
        return true
    }
    /// Rows copied from a spreadsheet: a name, then the first amount after it. A checkbox column says what's done, and totals and headings are left out.
    static func pasted(_ text: String) -> [(name: String, cost: String, done: Bool)] {
        text.split(whereSeparator: \.isNewline).compactMap { row in
            var cells = row.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            let box = ["true", "false"].contains(cells[0].lowercased()) ? cells.removeFirst().lowercased() : ""
            guard let at = cells.firstIndex(where: { !$0.isEmpty && Money.cents($0) == nil }), let cost = cells[(at + 1)...].lazy.compactMap({ Money.cents($0) }).first,
                  cells[at].range(of: #"^(sub)?total\b"#, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
            return (cells[at], dollars(cost), box == "true")
        }
    }

    func request() throws -> Change {
        let items = try lines.filter { !$0.isBlank }.map { l -> JSONValue in
            let n = l.name.trimmingCharacters(in: .whitespaces)
            guard !n.isEmpty else { throw Problem(message: "Give every line a name.") }
            guard let c = Money.cents(l.cost) else { throw Problem(message: "Enter what “\(n)” costs in dollars.") }
            return ["name": .text(n), "cents": .int(c), "done": .bool(l.done)]
        }
        let single = Money.cents(cost)
        if items.isEmpty, (single ?? -1) < 0 { throw Problem(message: "Enter the cost in dollars, or break it down.") }
        return Change(method: old == nil ? "POST" : "PUT", path: old.map { "/cash/projects/\($0.id)" } ?? "/cash/projects",
                      body: ["name": .text(name.trimmingCharacters(in: .whitespaces)), "cents": .int(items.isEmpty ? single! : 0), "done": .bool(done), "items": .list(items)])
    }
}
