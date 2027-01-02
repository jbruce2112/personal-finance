import Charts
import SwiftUI

/// The year's cash by date: what comes in and goes out, and the balance after each event.
struct CashDeskPage: View {
    let go: (DeskPage) -> Void
    @Environment(Session.self) private var session
    @Environment(\.undoManager) private var undo
    /// A year, or 0 for all of them.
    @State private var picked: Int?
    /// The plan with the stock price down.
    @State private var what = CashWhatIf()
    @State private var desk: CashDesk?
    @State private var sheet: Sheet?
    @State private var editing: Editing?
    @State private var error: String?
    @State private var done: String?
    @State private var replacing: CashPlanFile?
    @State private var removesYear = false
    @State private var moved: Moved?

    enum Sheet: Identifiable {
        case real, loan, settings, price(String), project(Project?)
        var id: String {
            switch self {
            case .real: "real"
            case .loan: "loan"
            case .settings: "settings"
            case .price(let s): "price \(s)"
            case .project(let p): "project \(p?.id ?? 0)"
            }
        }
    }
    /// What's in the panel on the right. Each opening is a new one, so that nothing typed before stays in it.
    struct Editing: Identifiable { let id = UUID(); var event: CashDesk.Event?; var fill = EventForm.Fill() }
    struct Moved: Equatable { let id: Int; let from, to: String }
    private struct Ask: Hashable { let drop, version: Int }
    private var drop: Int { what.drop }

    var body: some View {
        MacPage<CashDesk, _>(path: "/cash", onLoad: { desk = $0 }) { d in
            if let error = error ?? what.error { Banner(symbol: "exclamationmark.triangle.fill") { Text(error) } }
            if let done { Banner(symbol: "checkmark.circle.fill") { Text(done) } }
            if d.settings.start == nil { StartCard(load: load) } else { plan(d) }
        }
        .task(id: Ask(drop: drop, version: session.version)) { await ask() }
        .sidePanel(isShown: editing != nil && desk != nil, width: 310) {
            if let e = editing, let d = desk {
                EventEditor(d: d, form: EventForm(d, year: shownYear(d) ?? d.thisYear, event: e.event, fill: e.fill)) { editing = nil }
                    .id(e.id)
            }
        }
        .sheet(item: $sheet) { s in
            if let d = desk { sheetView(s, d) }
        }
        .confirmationDialog("Replace your cash plan?", isPresented: .init(get: { replacing != nil }, set: { if !$0 { replacing = nil } }), presenting: replacing) { f in
            Button("Replace It", role: .destructive) { put(f, replace: true) }
        } message: { Text($0.question) }
        .onDisappear { undo?.removeAllActions(withTarget: session) }
    }

    private func year(_ d: CashDesk) -> CashPage.Year? { picked == 0 ? nil : d.page.year(picked) }
    private func shownYear(_ d: CashDesk) -> Int? { year(d)?.year }

    @ViewBuilder private func sheetView(_ s: Sheet, _ d: CashDesk) -> some View {
        switch s {
        case .real: if let y = d.realYear(shownYear(d)) { RealBalanceSheet(d: d, year: y.year, go: go) { c in sheet = nil; editing = Editing(fill: .init(date: c.date, cents: c.gap)) } }
        case .loan: PlanLoanSheet(d: d)
        case .settings: PlanSettingsSheet(form: PlanSettingsForm(d, year: shownYear(d) ?? d.lastYear), d: d)
        case .price(let symbol): PlanPriceSheet(symbol: symbol)
        case .project(let p): ProjectSheet(p)
        }
    }

    @ViewBuilder private func plan(_ d: CashDesk) -> some View {
        let shown = what.plan ?? d, y = year(shown)
        let buttons = Group {
            if d.follow.fund != nil { Button("Update Balances") { go(.checkin) }.buttonStyle(.borderedProminent) }
            if d.typesBalances, d.realYear(y?.year) != nil { Button("Enter Real Balance…") { sheet = .real } }
            Button(d.settings.loan == nil ? "Add a Loan…" : "Edit Loan…") { sheet = .loan }
            Button("Plan Settings…") { sheet = .settings }
        }
        ViewThatFits(in: .horizontal) { HStack { buttons }; VStack(alignment: .leading) { buttons } }
        if let note = d.followsNote { Text(note).foregroundStyle(.secondary) }
        ForEach(d.missingPrices, id: \.key) { s in
            Banner(symbol: "exclamationmark.triangle.fill") {
                Text("There is no price for \(s.symbol) yet, so its vests count as $0.")
                Button("Enter a Price…") { sheet = .price(s.symbol) }
            }
        }
        Card {
            HStack {
                let years = Picker("Year", selection: .init(get: { y?.year ?? 0 }, set: { picked = $0 })) {
                    ForEach(d.page.years) { Text(String($0.year)).tag($0.year) }
                    if d.firstYear != d.lastYear { Text("All years").tag(0) }
                }.labelsHidden().fixedSize()
                ViewThatFits(in: .horizontal) { years.pickerStyle(.segmented); years.pickerStyle(.menu) }
                Button("Add \(String(d.lastYear + 1))") { addYear(d) }.help("Copies \(String(d.lastYear))’s events, except projects and loan payments")
            }
            if let y { YearTop(d: d, y: y, ghost: what.plan == nil ? nil : d.page.years.first { $0.year == y.year }) { sheet = .real } } else { AllTop(d: shown) }
            if !d.stocks.isEmpty {
                let what = Picker(d.whatIfTitle, selection: .init(get: { drop }, set: { what.choose($0) })) { ForEach(CashDesk.drops, id: \.self) { Text(d.dropLabel($0)).tag($0) } }.fixedSize()
                ViewThatFits(in: .horizontal) { what.pickerStyle(.segmented); what.pickerStyle(.menu) }
            }
        }
        if let y {
            HStack { Text(y.planTitle).font(.headline); Spacer(); Button("Add an Event") { editing = Editing() }.buttonStyle(.borderedProminent) }
            PlanRows(d: d, y: y, moved: moved, open: { editing = Editing(event: $0) }, openLoan: { sheet = .loan }) { e, to in move(e.id, e.name, from: e.date, to: to) } undo: { m in
                moved = nil
                Task { await send(CashChange.move(m.id, to: m.from)) }
            }
            .id(y.year)
            Text("Drag an event by its handle to move it to another month.").font(.callout).foregroundStyle(.secondary)
        } else { Titled(title: "Year by year") { Rows(columns: yearColumns(d), rows: shown.page.years) { picked = $0.year }; Text("Each year starts from the one before, so a change in one year carries into every later one.").font(.callout).foregroundStyle(.secondary) } }
        projects(d)
        Card(title: "This plan") {
            HStack {
                SaveFileButton(title: "Save to a File…", file: .cashPlan)
                LoadFileButton(title: "Load a Cash Plan File…", load: load)
                if d.canRemoveYear {
                    Button("Remove \(String(d.lastYear))…", role: .destructive) { removesYear = true }
                        .confirmationDialog("Remove \(String(d.lastYear)) from the plan?", isPresented: $removesYear) { Button(d.removeYearTitle, role: .destructive) { removeYear(d) } }
                }
            }
        }
    }

    @ViewBuilder private func projects(_ d: CashDesk) -> some View {
        // What this project and the ones before it come to.
        let totals = d.projects.reduce(into: (sum: 0, at: [Int: Int]())) { t, p in t.sum += p.cents; t.at[p.id] = t.sum }.at
        HStack { Text("Projects").font(.headline); Spacer(); Button("Add a Project…") { sheet = .project(nil) } }
        if d.projects.isEmpty { Text("List home projects and what they cost, then give each one a date in the plan.").foregroundStyle(.secondary) } else {
            Rows(columns: [
                Column<Project>("Project", key: { .text($0.name) }) { p in Button(p.name) { sheet = .project(p) }.buttonStyle(.link) },
                Column<Project>("When", width: 130, key: { .text($0.done ? "0" : $0.date ?? "9") }) { p in
                    if p.done { Text("✓ Done") } else if let on = p.date { Text(Day.label(on)) } else { Button("Add to a Year") { editing = Editing(fill: .init(projectId: p.id)) }.buttonStyle(.link).accessibilityLabel("Add \(p.name) to a year") }
                },
                Column<Project>("Cost", width: 120, isNumber: true, key: { .number(Double($0.cents)) }) { Text(PlanMoney.whole($0.cents)).monospacedDigit() },
                Column<Project>("Total spent", width: 120, isNumber: true, key: { .number(Double(totals[$0.id] ?? 0)) }) { Text(PlanMoney.whole(totals[$0.id] ?? 0)).monospacedDigit() },
            ], rows: d.projects, hasButtons: true)
        }
    }

    private func yearColumns(_ d: CashDesk) -> [Column<CashPage.Year>] {
        typealias Y = CashPage.Year
        func money(_ title: String, _ value: @escaping (Y) -> Int) -> Column<Y> { Column(title, width: 110, isNumber: true, key: { .number(Double(value($0))) }) { Text(PlanMoney.whole(value($0))).monospacedDigit() } }
        var out = [
            Column<Y>("Year", key: { .number(Double($0.year)) }) { Text(String($0.year)).fontWeight(.medium) },
            money("Starts at", \.start),
            Column<Y>("Lowest point", width: 120, isNumber: true, key: { .number(Double($0.low.cents)) }) { y in VStack(alignment: .trailing) { Text(PlanMoney.whole(y.low.cents)).fontWeight(.semibold).monospacedDigit(); Text(Day.short(y.low.date)).font(.caption).foregroundStyle(.secondary) } },
            money("Ends at", \.end), money("Total money in", \.saved),
        ]
        if let loan = d.settings.loan { out.append(Column(loan.name, width: 110, isNumber: true, key: { .number(Double($0.loanEnd ?? 0)) }) { Text($0.loanEnd == 0 ? "Paid off" : PlanMoney.whole($0.loanEnd)).monospacedDigit() }) }
        return out
    }

    // MARK: Changes

    private func ask() async {
        let asked = drop
        guard asked > 0 else { return }
        do { what.answered(try await session.run { try await $0.send("GET", CashDesk.path(drop: asked)) }, for: asked) } catch is CancellationError {} catch { if !Task.isCancelled { what.failed(error.localizedDescription, for: asked) } }
    }
    /// True once it worked.
    @discardableResult private func send(_ c: Change) async -> Bool {
        do { try await session.save(c); error = nil; done = nil; return true } catch is CancellationError {} catch { self.error = error.localizedDescription }
        return false
    }
    private func move(_ id: Int, _ name: String, from: String, to: String) {
        Task {
            guard await send(CashChange.move(id, to: to)) else { return }
            moved = Moved(id: id, from: from, to: to)
            canUndo(id, name, from: from, to: to)
        }
    }
    /// Edit, Undo puts the event back, and Redo moves it again.
    private func canUndo(_ id: Int, _ name: String, from: String, to: String) {
        undo?.registerUndo(withTarget: session) { _ in
            MainActor.assumeIsolated {
                canUndo(id, name, from: to, to: from)
                moved = nil
                Task { await send(CashChange.move(id, to: from)) }
            }
        }
        undo?.setActionName("Move \(name)")
    }
    private func addYear(_ d: CashDesk) { let last = d.lastYear; Task { if await send(CashChange.addYear(after: last)) { picked = last + 1 } } }
    private func removeYear(_ d: CashDesk) {
        let last = d.lastYear, first = d.firstYear
        Task { if await send(CashChange.removeYear(last)), picked == last || last - 1 == first { picked = last - 1 } }
    }
    private func load(_ data: Data) async throws {
        let f = try CashPlanFile(data)
        if desk?.settings.start == nil { try await session.save(f.load(replace: false)); done = f.done } else { replacing = f }
    }
    private func put(_ f: CashPlanFile, replace: Bool) {
        editing = nil
        Task { if await send(f.load(replace: replace)) { done = f.done; picked = nil; what.choose(0) } }
    }
}

/// Before there's a plan.
private struct StartCard: View {
    let load: (Data) async throws -> Void
    @Environment(Session.self) private var session
    @State private var date = Calendar.current.date(from: Calendar.current.dateComponents([.year], from: .now)) ?? .now
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        Card(title: "Plan the year’s cash") {
            Text("List what comes in and goes out by date. You’ll see the balance after each event, and the lowest point of the year.")
            HStack {
                DatePicker("Start on", selection: $date, displayedComponents: .date).fixedSize()
                Text("Balance that day")
                AmountField(label: "Balance that day", text: $text, showsLabel: false, hides: false).frame(width: 130)
            }
            HStack {
                Button("Start the Plan") { start() }.buttonStyle(.borderedProminent).disabled(text.isEmpty)
                LoadFileButton(title: "Load a Cash Plan File…", load: load)
            }
            if let error { Text(error).foregroundStyle(Color.down) }
        }
    }
    private func start() {
        Task { do { try await session.save(CashChange.start(on: date, text)) } catch is CancellationError {} catch { self.error = error.localizedDescription } }
    }
}

private struct Stat: View {
    let title, value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) { Text(title).font(.callout).foregroundStyle(.secondary); Text(value).font(.headline).monospacedDigit() }.fixedSize().accessibilityElement(children: .combine)
    }
}
private struct Key: View {
    let title: String
    let color: Color
    var isDot = false
    var body: some View { HStack(spacing: 5) { if isDot { Circle().fill(color).frame(width: 9, height: 9) } else { Capsule().fill(color).frame(width: 14, height: 3) }; Text(title) } }
}

private struct YearTop: View {
    let d: CashDesk
    let y: CashPage.Year
    let ghost: CashPage.Year?
    let compare: () -> Void
    @State private var at: Date?

    var body: some View {
        let h = y.headline(picked: at), cushion = d.settings.cushion
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 24) { hero(h, cushion); Spacer(); HStack(alignment: .top, spacing: 20) { stats } }
            VStack(alignment: .leading, spacing: 10) { hero(h, cushion); HStack(alignment: .top, spacing: 20) { stats } }
            VStack(alignment: .leading, spacing: 10) { hero(h, cushion); LazyVGrid(columns: [GridItem(alignment: .leading), GridItem(alignment: .leading)], alignment: .leading, spacing: 10) { stats } }
        }
        CashChart(y: y, cushion: cushion, ghost: ghost, picked: $at, height: 240, every: 1)
        let keys = Group {
            Key(title: "Running balance", color: .main)
            Key(title: "Lowest point", color: .c2, isDot: true)
            if cushion > 0 { Key(title: "\(PlanMoney.whole(cushion)) cushion", color: .secondary) }
            if ghost != nil { Key(title: "At today’s price", color: .secondary.opacity(0.5)) }
        }.fixedSize()
        ViewThatFits(in: .horizontal) { HStack(spacing: 16) { keys }; VStack(alignment: .leading, spacing: 4) { keys } }
        .font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
        ForEach(Array(d.page.notes(y).enumerated()), id: \.offset) { _, n in CashNoteLabel(n) }
        if let off = d.soFar(y.year) { HStack { Text(off); Button("See Each Comparison…", action: compare).buttonStyle(.link) } }
    }
    private func hero(_ h: CashPage.Year.Headline, _ cushion: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(h.title).font(.callout).foregroundStyle(.secondary)
            Text(PlanMoney.whole(h.cents)).font(.system(size: 32, weight: .bold)).monospacedDigit().foregroundStyle(h.cents < cushion ? Color.down : .primary)
            Text(at.flatMap { a in ghost.map { "\(h.note). At today’s price \(PlanMoney.whole($0.headline(picked: a).cents))" } } ?? h.note).foregroundStyle(.secondary).lineLimit(1)
        }
    }
    @ViewBuilder private var stats: some View {
        Stat(title: "Starts at", value: PlanMoney.whole(y.start))
        Stat(title: "Ends at", value: PlanMoney.whole(y.end))
        Stat(title: "Total money in", value: PlanMoney.whole(y.saved))
        if let l = d.loanLabel(y) { Stat(title: l.title, value: l.value) }
    }
}

/// Each year's closing balance as a bar, and its lowest point as a dot.
private struct AllTop: View {
    let d: CashDesk
    var body: some View {
        let years = d.page.years
        if let end = years.last {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(end.main) at the end of \(String(end.year))").font(.callout).foregroundStyle(.secondary)
                Text(PlanMoney.whole(end.end)).font(.system(size: 32, weight: .bold)).monospacedDigit()
            }
        }
        Chart {
            ForEach(years) { y in
                BarMark(x: .value("Year", String(y.year)), y: .value("End of year", y.end.dollars), width: .ratio(0.5)).foregroundStyle(Color.main.opacity(0.45))
                    .accessibilityLabel(String(y.year)).accessibilityValue("ends at \(PlanMoney.whole(y.end)), lowest \(PlanMoney.whole(y.low.cents))")
                PointMark(x: .value("Year", String(y.year)), y: .value("Lowest", y.low.cents.dollars)).foregroundStyle(Color.c2).symbolSize(80).accessibilityHidden(true)
            }
            if let y = years.first(where: { $0.target != nil }), let t = y.target {
                RectangleMark(x: .value("Year", String(y.year)), y: .value("Target", t.cents.dollars), width: .ratio(0.9), height: 1.5).foregroundStyle(Color.primary)
                    .annotation(position: .top, spacing: 3) { Text("\(t.name), \(PlanMoney.whole(t.cents))").font(.caption) }
            }
        }
        .moneyAxis(alwaysShown: true).frame(height: 250)
        HStack(spacing: 16) { Key(title: "End of year", color: .main.opacity(0.45)); Key(title: "Lowest point in the year", color: .c2, isDot: true) }.font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
        ForEach(Array(d.allNotes.enumerated()), id: \.offset) { _, n in CashNoteLabel(n) }
    }
}
