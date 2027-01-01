import Charts
import SwiftUI

struct CashView: View {
    @Environment(Session.self) private var session
    @State private var picked: Int?
    @State private var entering: CashPage.Year?

    var body: some View {
        Loaded<CashPage, _>(path: "/cash") { d in
            if let y = d.year(picked) {
                Section {
                    Picker("Year", selection: .init(get: { y.year }, set: { picked = $0 })) { ForEach(d.years) { Text(String($0.year)).tag($0.year) } }
                    CashCard(d: d, y: y)
                }.listRowSeparator(.hidden)
                Section {
                    AmountRow(amount: Money.whole(y.start)) { Text("Starts at") }
                    AmountRow(amount: Money.whole(y.end)) { Text("Ends at") }
                    AmountRow(amount: Money.whole(y.saved)) { Text("Total money in") }
                    if let side = y.side { AmountRow(amount: Money.whole(y.sideEnd)) { Text(side) } }
                    if let loan = d.settings.loan, let owed = y.loanEnd, y.loanStart != 0 { AmountRow(amount: owed == 0 ? "Paid off" : Money.whole(owed)) { Text("\(loan.name) at the end") } }
                    // Real balances can't be in the future.
                    if let fund = d.follow?.fund {
                        NavigationLink { CheckinView() } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Update balances")
                                Text("The plan follows \(fund.label), last updated \(Day.label(fund.asOf))").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    } else if "\(y.year)-01-01" <= d.today { Button("Compare with your real balance", systemImage: "plus") { entering = y } }
                }
                Section {
                    ForEach(Array(y.rows.enumerated()), id: \.offset) { i, r in CashRow(r: r, lowest: i == y.lowestRow, low: r.balance < d.settings.cushion).listRowSeparator(.hidden, edges: .top).listRowSeparator(y.endsMonth(i) ? .visible : .hidden, edges: .bottom) }
                } header: { Text("\(String(y.year)) plan") } footer: { Text("The smaller figure is what’s left in \(y.main) after each event.") }
                Section {
                    if let server = session.client?.server, let url = URL(string: "/#/cash", relativeTo: server) { Link("Change the plan in the web app", destination: url.absoluteURL) }
                }
            } else {
                Section { Text("No cash plan yet. Start one on the web app’s Cash plan page, and it will show up here.").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Cash plan")
        .sheet(item: $entering) { EnterBalanceView(y: $0).lockable() }
    }
}

private struct CashCard: View {
    let d: CashPage
    let y: CashPage.Year
    @State private var picked: Date?

    private struct Point: Identifiable { let id: Int; let date: Date; let value: Double }

    /// One for each event, and one that carries the balance to the end of the year.
    private var points: [Point] {
        let dates = y.rows.map { ($0.date, $0.balance) } + [("\(y.year)-12-31", y.end)]
        return dates.enumerated().compactMap { i, p in Day.date(p.0).map { Point(id: i, date: $0, value: p.1.dollars) } }
    }

    var body: some View {
        let points = points, low = y.lowest, cushion = d.settings.cushion, main = Color.main
        let first = Day.date("\(y.year)-01-01")!, last = Day.date("\(y.year)-12-31")!
        let at = picked.map { p in y.rows.last { $0.date <= Day.iso(p) } ?? y.rows[0] }

        Group {
            if let at, let picked {
                Hero(title: "\(y.main) on \(Day.label(max(Day.iso(picked), at.date)))", amount: Money.whole(at.balance))
                Text("After \(at.name)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            } else {
                Hero(title: "Lowest point \(y.ahead == nil ? "in" : "left in") \(String(y.year))", amount: Money.whole(low.cents))
                Text("\(Day.label(low.date))\(low.name.isEmpty ? "" : ["Starting balance", "Initial"].contains(low.name) ? ", at the start" : ", after \(low.name)")").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        Chart {
            if cushion > 0 { RuleMark(y: .value("Cushion", cushion.dollars)).foregroundStyle(.secondary).lineStyle(.init(lineWidth: 1.5, dash: [5, 4])) }
            ForEach(points) { p in
                AreaMark(x: .value("Date", p.date), y: .value("Balance", p.value)).interpolationMethod(.stepEnd)
                    .foregroundStyle(.linearGradient(colors: [main.opacity(0.32), main.opacity(0.02)], startPoint: .top, endPoint: .bottom))
            }
            ForEach(points) { p in LineMark(x: .value("Date", p.date), y: .value("Balance", p.value)).interpolationMethod(.stepEnd).foregroundStyle(main).lineStyle(.init(lineWidth: 2)) }
            if let x = Day.date(low.date) { PointMark(x: .value("Date", x), y: .value("Balance", low.cents.dollars)).foregroundStyle(Color.c2).symbolSize(80) }
            if let picked { RuleMark(x: .value("Date", picked)).foregroundStyle(.secondary.opacity(0.5)).lineStyle(.init(lineWidth: 1)) }
        }
        .chartXScale(domain: first...last)
        .chartXAxis { AxisMarks(values: .stride(by: .month, count: 2)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.month(.abbreviated)) } }
        .scrubbing($picked)
        .moneyAxis()
        .frame(height: 210)
        .accessibilityLabel("Running balance in \(String(y.year)), lowest \(Money.whole(low.cents)) on \(Day.label(low.date))")

        if y.year >= Int(d.today.prefix(4)) ?? 0, cushion > 0 {
            if let u = y.under {
                note(u.note(cushion: cushion), "exclamationmark.triangle.fill", .down)
            } else { note("Stays above your \(Money.whole(cushion)) cushion\(y.ahead == nil ? " all year" : " for the rest of the year").", "checkmark.circle.fill", .up) }
        }
        if let t = y.target {
            let left = t.cents - y.end
            note(left > 0 ? "\(t.name) costs \(Money.whole(t.cents)), which is \(Money.whole(left)) more than \(String(y.year)) ends with." : "\(String(y.year)) ends with enough for \(t.name), with \(Money.whole(-left)) to spare.", "flag.fill", main)
        }
        if let p = d.payoff, let loan = d.settings.loan, p.hasPrefix(String(y.year)) { note("\(loan.name) is paid off on \(Day.label(p)).", "checkmark.circle.fill", .up) }
    }

    private func note(_ text: String, _ image: String, _ color: Color) -> some View {
        Label { Text(text) } icon: { Image(systemName: image).foregroundStyle(color) }.font(.subheadline)
    }
}

private struct CashRow: View {
    let r: CashPage.Row
    let lowest: Bool
    let low: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let spend = Look.shared.color.spend, fill = spend.main.opacity(scheme == .dark ? 0.18 : 0.08)
        HStack(alignment: .firstTextBaseline) {
            // Rows without an icon keep its space, so the names line up.
            Image(systemName: r.symbol ?? "minus").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(r.isOut ? spend.tint : r.isIn ? Color.up : .secondary)
                .frame(width: 28, height: 28)
                .background { Circle().fill(r.isOut ? fill : r.isIn ? Color.moneyIn : Color.secondary.opacity(0.12)) }
                .opacity(r.symbol == nil ? 0 : 1)
                .padding(.trailing, 4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.name)
                Text([Day.label(r.date), r.note].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
                if lowest { Text("Lowest point").font(.caption).fontWeight(.semibold).foregroundStyle(Color.c2) }
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 2) {
                if r.hasAmount {
                    Text(Money.signed(r.cents))
                        .fontWeight(r.isOut ? .semibold : .regular)
                        .foregroundStyle(r.isOut ? spend.tint : r.isIn ? Color.up : .primary)
                        .padding(.horizontal, 7).padding(.vertical, 1)
                        .background { if r.isOut { RoundedRectangle(cornerRadius: 7).fill(fill) } }
                        .padding(.trailing, -7)
                }
                Text(Money.whole(r.balance)).font(.footnote).foregroundStyle(low ? Color.down : .secondary)
            }.monospacedDigit().fixedSize()
        }
        .listRowBackground(r.isCheck || r.isLoanCheck ? Color.realBalance : nil)
        .accessibilityElement(children: .combine)
    }
}

private extension Color {
    // The web app's soft green, behind a real balance and the money in icon.
    static let realBalance = Color(0xE9F7EC, 0x14301A)
    static let moneyIn = realBalance
}

private struct EnterBalanceView: View {
    let y: CashPage.Year
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var date: Date
    @State private var error: String?
    @State private var busy = false
    @FocusState private var focused: Bool
    private let days: ClosedRange<Date>

    init(y: CashPage.Year) {
        self.y = y
        let first = Day.date(y.rows[0].date) ?? .distantPast, last = min(Day.date("\(y.year)-12-31") ?? .now, .now)
        days = first...max(first, last)
        _date = State(initialValue: max(first, last))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("$").foregroundStyle(.secondary)
                        TextField("Real balance", text: $text).keyboardType(.decimalPad).focused($focused)
                        // The number pad has no minus key.
                        Button("Overdrawn", systemImage: "plus.forwardslash.minus") { text = text.hasPrefix("-") ? String(text.dropFirst()) : "-" + text }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                    DatePicker("At the end of", selection: $date, in: days, displayedComponents: .date)
                } footer: { Text("The plan says \(Money.whole(y.planned(on: Day.iso(date), loan: false))). After you save, it continues from your figure.") }
                if let error { Section { Text(error).foregroundStyle(Color.down) } }
            }
            .navigationTitle(y.main)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(busy || text.isEmpty) }
            }
            .onAppear { focused = true }
        }
        .interactiveDismissDisabled(busy)
    }

    private func save() {
        guard let c = Money.cents(text) else { error = "Enter the balance as a number."; return }
        busy = true; error = nil
        let body = NewCheck(date: Day.iso(date), of: "fund", cents: c)
        Task {
            do {
                _ = try await session.run { try await $0.data("POST", "/cash/checks", body: body) }
                session.refresh()
                dismiss()
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}
