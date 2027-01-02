import Foundation
import Observation

/// What a file holds, as the server read it, before anything is saved.
struct ImportPreview: Decodable {
    struct Issue: Decodable { let row: Int; let reason, level, text: String }
    struct Section: Decodable, Identifiable {
        let index: Int
        let name, signature, kind: String
        let editable, skipped, remembered: Bool
        let headers: [String]
        let sample: [[String]]
        let mapping: [String: Int]
        let dateOrder, positionsDate: String?
        let issues: [Issue]
        let warnings: [String]
        var id: Int { index }
    }
    struct Target: Decodable, Equatable {
        struct New: Decodable, Equatable { let name, kind: String }
        let accountId: Int?
        let create: New?
        let skip: Bool?
    }
    struct Similar: Decodable, Identifiable { let id: Int; let name: String }
    struct Counts: Decodable { let transactions, positions, balances: Int? }
    struct Place: Decodable, Identifiable {
        let hint: String
        let target: Target
        let remembered: Bool
        let sign: String
        let signReason: String?
        let flipped, hasTransactions, credit: Bool
        let counts: Counts
        let similar: [Similar]
        let warnings: [String]
        var id: String { hint }
    }
    struct Transaction: Decodable { let key, hint, date: String; let cents: Int; let payee, category, state: String; let selected: Bool; let match: String? }
    struct Holding: Decodable { let key, hint, symbol, name: String; let quantity: Double; let price: Double?; let valueCents: Int?; let selected: Bool }
    struct Balance: Decodable { let key, hint, date: String; let cents: Int; let state: String; let selected, derived: Bool }
    struct Totals: Decodable { let new, duplicate, possible, positions, balances: Int }

    let id: Int
    let filename: String
    let previously: String?
    let sections: [Section]
    let accounts: [Place]
    let transactions: [Transaction]
    let positions: [Holding]
    let balances: [Balance]
    let warnings: [String]
    let totals: Totals
}

/// What an import added.
struct ImportSummary: Decodable, Equatable {
    var transactions: Int? = nil
    var positions: Int? = nil
    var balances: Int? = nil
    var text: String {
        let parts = [(transactions, "transaction"), (positions, "holding"), (balances, "balance")].compactMap { n, w in (n ?? 0) > 0 ? counted(n!, w) : nil }
        return parts.isEmpty ? "nothing" : parts.joined(separator: ", ")
    }
}

struct PastImport: Decodable, Identifiable {
    let id: Int
    let filename, status: String
    let summary: ImportSummary
    let committed_at: String?
    var isUndone: Bool { status == "undone" }
    var date: String { serverDay(committed_at) }
    var undo: Change { Change(method: "POST", path: "/imports/\(id)/undo", body: .object([:])) }
}

private func counted(_ n: Int, _ word: String) -> String { "\(n.formatted(.number.locale(Locale(identifier: "en_US")))) \(word)\(n == 1 ? "" : "s")" }
/// The day here of a moment the server wrote down in UTC.
private func serverDay(_ stamp: String?) -> String {
    guard let stamp else { return "–" }
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return f.date(from: String(stamp.replacingOccurrences(of: "T", with: " ").prefix(19))).map { Day.label(Day.iso($0)) } ?? Day.label(String(stamp.prefix(10)))
}

/// What someone changed about how a file is read. The server works out the rest again each time.
struct ImportChoices: Equatable {
    private(set) var sections: [String: [String: JSONValue]] = [:]
    private(set) var accounts: [String: JSONValue] = [:]
    private(set) var signs: [String: String] = [:]
    private(set) var include: Set<String> = []
    private(set) var exclude: Set<String> = []

    var body: JSONValue {
        .object([
            "sections": .object(sections.mapValues { .object($0) }), "accounts": .object(accounts), "signs": .object(signs.mapValues { .text($0) }),
            "include": .list(include.sorted().map { .text($0) }), "exclude": .list(exclude.sorted().map { .text($0) }),
        ])
    }

    mutating func use(_ account: Int, for hint: String) { accounts[hint] = ["accountId": .int(account)] }
    mutating func skip(_ hint: String) { accounts[hint] = ["skip": true] }
    mutating func create(_ name: String, kind: String, for hint: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        accounts[hint] = ["create": ["name": .text(String((n.isEmpty ? hint : n).prefix(100))), "kind": .text(kind)]]
    }
    /// Nil goes back to what the server makes of it.
    mutating func sign(_ sign: String?, for hint: String) { signs[hint] = sign }
    mutating func tick(_ l: ImportLine, _ on: Bool) {
        include.remove(l.id); exclude.remove(l.id)
        if on != l.isNormal { if on { include.insert(l.id) } else { exclude.insert(l.id) } }
    }

    mutating func setSkip(_ skip: Bool, _ s: ImportPreview.Section) { sections["\(s.index)", default: [:]]["skip"] = .bool(skip) }
    /// Other contents have other columns, so the server finds them again.
    mutating func setKind(_ kind: String, _ s: ImportPreview.Section) { sections["\(s.index)", default: [:]]["kind"] = .text(kind); sections["\(s.index)"]!["mapping"] = nil }
    mutating func setDateOrder(_ order: String, _ s: ImportPreview.Section) { sections["\(s.index)", default: [:]]["dateOrder"] = .text(order) }
    mutating func setDate(_ d: Date, _ s: ImportPreview.Section) { sections["\(s.index)", default: [:]]["positionsDate"] = .text(Day.iso(d)) }
    mutating func setColumn(_ field: String, _ column: Int?, _ s: ImportPreview.Section) {
        var m = s.mapping
        m[field] = column
        sections["\(s.index)", default: [:]]["kind"] = .text(s.kind)
        sections["\(s.index)"]!["mapping"] = .object(m.mapValues { .int($0) })
    }
}

/// One row of a file on the review page.
struct ImportLine: Identifiable {
    let id: String
    let date: String
    let title: String
    let note: String?
    let detail: String
    let amount: String
    let isSelected: Bool
    /// Whether it's imported unless someone says otherwise. Nil for a row that can't be.
    let isNormal: Bool?
    let row: String
}

struct ImportTab: Identifiable {
    enum Kind: String { case possible, new, duplicate, positions, balances, skipped }
    let kind: Kind
    let lines: [ImportLine]
    var id: Kind { kind }
    var title: String {
        let name = switch kind {
        case .possible: "Possible duplicates"
        case .new: "New transactions"
        case .duplicate: "Already imported"
        case .positions: "Holdings"
        case .balances: "Balances"
        case .skipped: "Skipped rows"
        }
        return "\(name) (\(lines.count.formatted(.number.locale(Locale(identifier: "en_US")))))"
    }
    var isTransactions: Bool { [.possible, .new, .duplicate].contains(kind) }
}

extension ImportPreview {
    private var live: [Section] { sections.filter { !$0.skipped } }
    var previouslyNote: String? { previously.map { "You imported this exact file on \(serverDay($0))." } }
    var allWarnings: [String] { (warnings + live.flatMap(\.warnings)).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    /// Rows that look real but couldn't be read.
    var unreadable: [Issue] { live.flatMap(\.issues).filter { $0.level == "error" } }
    var unreadableTitle: String { "\(counted(unreadable.count, "row")) couldn’t be read and won’t be imported" }

    var tabs: [ImportTab] {
        func txns(_ kind: ImportTab.Kind) -> ImportTab {
            ImportTab(kind: kind, lines: transactions.filter { $0.state == kind.rawValue }.map { t in
                ImportLine(id: t.key, date: Day.label(t.date), title: t.payee, note: t.match.map { "Matches \($0)" }, detail: accounts.count > 1 ? t.hint : t.category, amount: PlanMoney.exact(t.cents), isSelected: t.selected, isNormal: t.state == "new", row: "\(t.payee), \(Day.label(t.date))")
            })
        }
        let holdings = positions.map { p in
            ImportLine(id: p.key, date: "", title: p.symbol.isEmpty ? p.name : p.symbol, note: p.symbol.isEmpty || p.name.isEmpty ? nil : p.name, detail: "\(p.hint) · \(PlanMoney.quantity(p.quantity)) × \(PlanMoney.price(p.price))", amount: PlanMoney.exact(p.valueCents), isSelected: p.selected, isNormal: true, row: p.symbol.isEmpty ? p.name : p.symbol)
        }
        let worth = balances.map { b in
            ImportLine(id: b.key, date: Day.label(b.date), title: b.hint, note: b.derived ? "From the running balance" : nil, detail: "", amount: PlanMoney.exact(b.cents), isSelected: b.selected, isNormal: b.state == "new", row: "the balance of \(b.hint), \(Day.label(b.date))")
        }
        let skipped = live.flatMap { s in s.issues.filter { $0.level == "skipped" }.map { (s.index, $0) } }.enumerated().map { n, i in
            ImportLine(id: "skipped \(n)", date: "Row \(i.1.row)", title: i.1.reason, note: nil, detail: i.1.text, amount: "", isSelected: false, isNormal: nil, row: "")
        }
        return [txns(.possible), txns(.new), txns(.duplicate), ImportTab(kind: .positions, lines: holdings), ImportTab(kind: .balances, lines: worth), ImportTab(kind: .skipped, lines: skipped)].filter { !$0.lines.isEmpty }
    }

    /// Accounts that could be ones there already are. Nothing is imported until that's answered.
    var asks: [Place] { accounts.filter { !$0.similar.isEmpty } }
    private var picked: ImportSummary { ImportSummary(transactions: transactions.filter(\.selected).count, positions: totals.positions, balances: totals.balances) }
    var importTitle: String { "Import \(picked.text)" }
    var canImport: Bool { asks.isEmpty && picked.text != "nothing" }
    var footnote: String {
        let first = !asks.isEmpty ? "Say where \(asks.map(\.hint).joined(separator: " and ")) \(asks.count > 1 ? "go" : "goes") first. " : totals.duplicate > 0 ? "\(counted(totals.duplicate, "duplicate")) left out. " : ""
        return first + "You can undo this import later."
    }

    /// The only section, when there's nothing about it to change.
    var plain: Section? { sections.count == 1 && !sections[0].editable && sections[0].positionsDate == nil ? sections[0] : nil }
    /// Nothing was found in the only section, so how it was read comes first.
    var opensSections: Bool { sections.count == 1 && totals.new + totals.positions + totals.balances + totals.duplicate + totals.possible == 0 }

    /// Accounts whose money in and out could be the wrong way round.
    func swaps(_ known: [Account]) -> [Place] {
        accounts.filter { a in
            let kind = a.kind(known)
            return a.hasTransactions && a.target.skip != true && !["brokerage", "retirement", "hsa", "crypto"].contains(kind ?? "")
        }
    }
}

extension ImportPreview.Place {
    func kind(_ known: [Account]) -> String? { target.create?.kind ?? known.first { $0.id == target.accountId }?.kind }
    var isSkipped: Bool { target.skip == true }
    var note: String { ImportSummary(transactions: counts.transactions, positions: counts.positions, balances: counts.balances).text + (remembered ? " · same account as last time" : "") }
    var question: String { similar.count == 1 ? "Is this your \(similar[0].name) account?" : "Is this one of your accounts?" }
    var owesNote: String? { target.create.map { Account.debtKinds.contains($0.kind) } == true && (counts.balances ?? 0) > 0 ? "Balances are treated as money you owe." : nil }

    /// The link that swaps money in and out, or takes that back.
    func swap(_ c: ImportChoices) -> (title: String, sign: String?) {
        // Ticking "I'm in credit" settles the signs too, but that isn't a swap to take back.
        if let own = c.signs[hint], !(credit && own == "normal") { return ("Money in and out are swapped. Swap them back", nil) }
        return ("Money in and out look swapped?", flipped ? "normal" : "flipped")
    }
}

extension ImportPreview.Section {
    static let kinds = [("transactions", "Transactions"), ("positions", "Holdings"), ("balances", "Balances")]
    private static let fields: [String: [(String, String)]] = [
        "transactions": [("date", "Date"), ("amount", "Amount"), ("debit", "Money out"), ("credit", "Money in"), ("direction", "Debit/credit flag"), ("description", "Description"), ("memo", "Memo"), ("category", "Category"), ("balance", "Running balance"), ("id", "Transaction ID"), ("status", "Status"), ("account", "Account")],
        "positions": [("symbol", "Ticker"), ("name", "Name"), ("quantity", "Quantity"), ("price", "Price"), ("value", "Market value"), ("costBasis", "Cost basis"), ("account", "Account")],
        "balances": [("date", "Date"), ("balance", "Balance"), ("account", "Account")],
    ]
    var fields: [(id: String, label: String)] { (Self.fields[kind] ?? []).map { ($0.0, $0.1) } }
    /// Only when the dates could be read either way.
    var asksDateOrder: Bool { editable && dateOrder != nil && dateOrder != "ymd" }

    /// What a section that can't be changed holds, in words.
    var contents: String {
        guard signature == "across" else { return "\(Self.kinds.first { $0.0 == kind }?.1 ?? kind), as the bank’s file lists them" }
        let heads = headers.dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        func most(_ pattern: String) -> Bool { heads.filter { $0.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }.count * 2 > heads.count }
        // Months first, because "Jan 2025" also looks like a year with something before it.
        let each = most(#"^((jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*[\s.'-]+\d{2,4}|\d{4}[-/]\d{1,2}|\d{1,2}[-/]\d{4})$"#) ? "month" : most(#"^\D{0,4}(19|20)\d\d$"#) ? "year" : "date"
        return "Balances, with a column for each \(each)"
    }
}

/// A file someone chose, read only when its turn comes.
struct ImportFile {
    static let largest = 25 * 1024 * 1024
    let name: String
    let read: @Sendable () throws -> Data
}

/// Takes files one at a time: the server reads one, someone looks it over, and then it's saved.
@MainActor @Observable final class Importer {
    private(set) var queue: [ImportFile] = []
    private(set) var preview: ImportPreview? { didSet { tabs = preview?.tabs ?? [] } }
    /// Worked out once for each preview. A long file has thousands of rows.
    private(set) var tabs: [ImportTab] = []
    private(set) var choices = ImportChoices()
    private(set) var isBusy = false
    private(set) var error: String?
    private(set) var done: [String] = []
    private(set) var failed: [String] = []

    nonisolated init() {}

    var failedTitle: String { failed.count == 1 ? "One file wasn’t imported" : "\(failed.count) files weren’t imported" }
    var leftNote: String? { queue.isEmpty ? nil : "\(counted(queue.count, "more file")) after this" }

    /// More files while one is being looked over wait for their turn.
    @discardableResult func start(_ files: [ImportFile], _ session: Session) -> Task<Void, Never>? {
        guard !files.isEmpty else { return nil }
        queue += files
        guard preview == nil, !isBusy else { return nil }
        done = []; failed = []
        isBusy = true
        return Task { await next(session) }
    }

    private func next(_ session: Session) async {
        preview = nil; choices = ImportChoices(); error = nil
        isBusy = true
        defer { isBusy = false }
        while !queue.isEmpty {
            let f = queue.removeFirst()
            do {
                let data = try f.read()
                guard data.count <= ImportFile.largest else { throw Problem(message: "It’s over 25 MB, which is the most the server takes.") }
                preview = try await session.run { try await $0.upload("/imports", filename: f.name, data) }
                return
            } catch is CancellationError { queue = []; return } catch { failed.append("\(f.name): \(error.localizedDescription)") }
        }
    }

    /// Changes how the file is read, and reads it again.
    func change(_ session: Session, _ edit: (inout ImportChoices) -> Void) async {
        guard let p = preview, !isBusy else { return }
        // The choices of the preview on screen, which is what would be imported.
        let shown = choices
        edit(&choices)
        isBusy = true
        defer { isBusy = false }
        do {
            let body = choices.body
            preview = try await session.run { try Client.decode(await $0.data("POST", "/imports/\(p.id)/preview", body: body, slow: true)) }
            error = nil
        } catch is CancellationError { choices = shown } catch { choices = shown; self.error = error.localizedDescription }
    }

    func commit(_ session: Session) async {
        guard let p = preview, !isBusy else { return }
        isBusy = true
        do {
            let body = choices.body
            let r: ImportSummary = try await session.run { try Client.decode(await $0.data("POST", "/imports/\(p.id)/commit", body: body, slow: true)) }
            done.append("\(p.filename): \(r.text)")
            session.refresh()
            await next(session)
        } catch is CancellationError { isBusy = false } catch { self.error = error.localizedDescription; isBusy = false }
    }

    /// Leaves this file out, and goes on to the next one.
    func cancel(_ session: Session) async {
        guard let p = preview, !isBusy else { return }
        isBusy = true
        _ = try? await session.run { try await $0.data("DELETE", "/imports/\(p.id)") }
        await next(session)
    }
}
