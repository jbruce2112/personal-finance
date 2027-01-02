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
                    AmountRow(amount: PlanMoney.whole(y.start)) { Text("Starts at") }
                    AmountRow(amount: PlanMoney.whole(y.end)) { Text("Ends at") }
                    AmountRow(amount: PlanMoney.whole(y.saved)) { Text("Total money in") }
                    if let side = y.side { AmountRow(amount: PlanMoney.whole(y.sideEnd)) { Text(side) } }
                    if let line = d.loanLine(y) { AmountRow(amount: line.amount) { Text(line.title) } }
                    switch d.offer(y) {
                    case .update(let follows)?:
                        NavigationLink { CheckinView() } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Update balances")
                                Text(follows).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    case .compare?: Button("Compare with your real balance", systemImage: "plus") { entering = y }
                    case nil: EmptyView()
                    }
                }
                Section {
                    ForEach(Array(y.rows.enumerated()), id: \.offset) { i, r in CashRow(r: r, lowest: i == y.lowestRow, low: d.isLow(r)).listRowSeparator(.hidden, edges: .top).listRowSeparator(y.endsMonth(i) ? .visible : .hidden, edges: .bottom) }
                } header: { Text(y.planTitle) } footer: { Text(y.rowsFooter) }
                Section {
                    if let url = session.web("/cash") { Link("Change the plan in the web app", destination: url) }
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

    private var points: [Point] { y.balances.enumerated().map { Point(id: $0.offset, date: $0.element.date, value: $0.element.cents.dollars) } }

    var body: some View {
        let points = points, low = y.lowest, cushion = d.settings.cushion, main = Color.main
        let first = Day.date("\(y.year)-01-01")!, last = Day.date("\(y.year)-12-31")!
        let headline = y.headline(picked: picked)

        Group {
            Hero(title: headline.title, amount: PlanMoney.whole(headline.cents))
            Text(headline.note).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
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
        .moneyAxis(alwaysShown: true)
        .frame(height: 210)
        .accessibilityLabel(y.spoken)

        ForEach(Array(d.notes(y).enumerated()), id: \.offset) { _, n in note(n, main) }
    }

    private func note(_ n: CashPage.Note, _ main: Color) -> some View {
        let image = n.kind == .bad ? "exclamationmark.triangle.fill" : n.kind == .good ? "checkmark.circle.fill" : "flag.fill"
        let color: Color = n.kind == .bad ? .down : n.kind == .good ? .up : main
        return Label { Text(n.text) } icon: { Image(systemName: image).foregroundStyle(color) }.font(.subheadline)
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
                Text(r.subtitle).font(.footnote).foregroundStyle(.secondary)
                if lowest { Text("Lowest point").font(.caption).fontWeight(.semibold).foregroundStyle(Color.c2) }
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 2) {
                if r.hasAmount {
                    Text(PlanMoney.signed(r.cents))
                        .fontWeight(r.isOut ? .semibold : .regular)
                        .foregroundStyle(r.isOut ? spend.tint : r.isIn ? Color.up : .primary)
                        .padding(.horizontal, 7).padding(.vertical, 1)
                        .background { if r.isOut { RoundedRectangle(cornerRadius: 7).fill(fill) } }
                        .padding(.trailing, -7)
                }
                Text(PlanMoney.whole(r.balance)).font(.footnote).foregroundStyle(low ? Color.down : .secondary)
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
    @State private var form: CheckForm
    @State private var error: String?
    @State private var busy = false
    @FocusState private var focused: Bool

    init(y: CashPage.Year) {
        self.y = y
        _form = State(initialValue: CheckForm(year: y))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("$").foregroundStyle(.secondary)
                        TextField("Real balance", text: $form.text).keyboardType(.decimalPad).focused($focused)
                        // The number pad has no minus key.
                        Button("Overdrawn", systemImage: "plus.forwardslash.minus") { form.flip() }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                    DatePicker("At the end of", selection: $form.date, in: form.days, displayedComponents: .date)
                } footer: { Text(form.footer) }
                if let error { Section { Text(error).foregroundStyle(Color.down) } }
            }
            .navigationTitle(y.main)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(busy || !form.canSave) }
            }
            .onAppear { focused = true }
        }
        .interactiveDismissDisabled(busy)
    }

    private func save() {
        let body: NewCheck
        do { body = try form.request() } catch { self.error = error.localizedDescription; return }
        busy = true; error = nil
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
