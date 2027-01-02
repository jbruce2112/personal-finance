import SwiftUI

/// One account to look at. Changing it is in the web app until a later step.
struct AccountPage: View {
    let id: Int
    @Environment(Session.self) private var session
    /// Nil until one is picked, which leaves the choice to the server.
    @State private var range: String?
    /// How many transactions back from the newest the list starts.
    @State private var offset = 0
    /// The last choice that could be shown.
    @State private var shown: (range: String?, offset: Int) = (nil, 0)
    @State private var allBalances = false

    var body: some View {
        MacPage<AccountDetail, _>(path: AccountDetail.path(id, range: range, offset: offset), onSettled: { [range, offset] ok in
            if ok { shown = (range, offset) } else { (self.range, self.offset) = shown }
        }) { d in
            let a = d.account
            AccountHead(d: d, range: $range)
            HStack {
                Text("To change this account or its balances, use the web app for now.").foregroundStyle(.secondary)
                if let url = session.web(DeskPage.account(id).webPath) { Link("Open in the web app", destination: url) }
            }
            if a.canMarkClosed {
                Card(title: "Paid off") { Text("You owe nothing here, so the app no longer asks for its balance. You can mark it as closed in the web app.") }
            }
            if let next = d.outlook?.next {
                Card(title: "Next payment") {
                    AmountRow(amount: Money.exact(next.principal)) { Text(next.principalTitle) }
                    AmountRow(amount: Money.exact(next.interest)) { Text("Interest") }
                    if let payoff = d.outlook?.payoff { AmountRow(amount: Day.month(payoff)) { Text("Paid off") } }
                    Text("This balance goes down by itself each month, as an estimate. When a statement arrives, enter its balance.").font(.callout).foregroundStyle(.secondary)
                }
            }
            if d.ring.isWorthDrawing { Card(title: "Breakdown") { RingCard(ring: d.ring).frame(maxWidth: 460).frame(maxWidth: .infinity) } }
            if let ps = d.positions, !ps.isEmpty {
                section("Holdings") { Rows(columns: holdingColumns(d), rows: ps) }
            }
            if !d.transactions.isEmpty {
                section(d.transactionsTitle) {
                    if let note = d.transactionsNote { Text(note).foregroundStyle(.secondary).padding(.horizontal, 8) }
                    Rows(columns: Self.transactionColumns, rows: d.transactions)
                    if d.transactionCount > AccountDetail.transactionsAtOnce {
                        HStack {
                            Spacer()
                            Button("Newer") { offset = max(0, offset - AccountDetail.transactionsAtOnce) }.disabled(offset == 0)
                            Button("Older") { offset += AccountDetail.transactionsAtOnce }.disabled(!d.hasOlder(than: offset))
                        }
                    }
                }
            }
            if !d.balances.isEmpty {
                section(d.balancesTitle) {
                    Rows(columns: balanceColumns(a), rows: d.balances(all: allBalances))
                    if d.hasMoreBalances { Button(d.balancesButton(all: allBalances)) { allBalances.toggle() } }
                }
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline).padding(.horizontal, 8)
            content()
        }
    }

    private func holdingColumns(_ d: AccountDetail) -> [Column<AccountDetail.Position>] {
        [
            Column<AccountDetail.Position>("Holding", key: { .text($0.title) }) { p in
                VStack(alignment: .leading) {
                    Text(p.title).fontWeight(.medium)
                    if !p.symbol.isEmpty && !p.name.isEmpty { Text(p.name).font(.caption).foregroundStyle(.secondary) }
                }
            },
            Column<AccountDetail.Position>("Quantity", width: 110, isNumber: true, key: { .number($0.quantity) }) { Text(quantity($0.quantity)).monospacedDigit() },
            Column<AccountDetail.Position>("Price", width: 110, isNumber: true, key: { .number($0.current ?? 0) }) { Text(Money.price($0.current)).monospacedDigit() },
            Column<AccountDetail.Position>("Value", width: 130, isNumber: true, key: { .number(Double($0.cents)) }) { Text(Money.exact($0.cents)).monospacedDigit() },
            Column<AccountDetail.Position>("Share", width: 70, isNumber: true, key: { .number(Double($0.cents)) }) { Text(d.share($0)).monospacedDigit().foregroundStyle(.secondary) },
        ]
    }

    private static var transactionColumns: [Column<AccountDetail.Transaction>] {
        [
            Column<AccountDetail.Transaction>("Date", width: 110, key: { .text($0.date) }) { Text(Day.label($0.date)) },
            Column<AccountDetail.Transaction>("Description", key: { .text($0.title) }) { t in
                VStack(alignment: .leading) {
                    Text(t.title)
                    if !t.details.isEmpty { Text(t.details).font(.caption).foregroundStyle(.secondary) }
                }
            },
            Column<AccountDetail.Transaction>("Amount", width: 130, isNumber: true, key: { .number(Double($0.cents)) }) { Text(Money.exact($0.cents)).monospacedDigit() },
        ]
    }

    private func balanceColumns(_ a: Account) -> [Column<AccountDetail.Balance>] {
        [
            Column<AccountDetail.Balance>("Date", key: { .text($0.date) }) { Text(Day.label($0.date)) },
            Column<AccountDetail.Balance>(a.isDebt ? "Owed" : "Balance", width: 160, isNumber: true, key: { .number(Double(a.asShown($0.cents))) }) { Text(Money.exact(a.asShown($0.cents))).monospacedDigit() },
        ]
    }
}

private struct AccountHead: View {
    let d: AccountDetail
    @Binding var range: String?
    @State private var picked: Date?
    /// Worked out here and not in `body`, which runs again for every move of the pointer over the chart.
    private let points: [DayAmount]

    init(d: AccountDetail, range: Binding<String?>) {
        self.d = d
        _range = range
        points = d.history
    }

    var body: some View {
        let a = d.account, at = picked.flatMap { points.nearest($0) }
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Hero(title: "\(a.name) · \(a.heading(at: at))", amount: Money.exact(at?.cents ?? a.shown))
                    // It compares with today, so it steps aside while another day is picked.
                    if let c = d.chart?.change { ChangeLine(owed: a.isDebt, change: c).opacity(at == nil ? 1 : 0).accessibilityHidden(at != nil) }
                    Text(a.asOfNote).foregroundStyle(.secondary)
                }
                Spacer()
                if let chart = d.chart, points.makesChart {
                    RangePicker(range: .init(get: { range ?? chart.range }, set: { range = $0 })).labelsHidden().fixedSize()
                }
            }
            if d.chart != nil, points.makesChart { TimeChart(points: points, label: a.balanceLabel, picked: $picked, height: 240) }
        }
    }
}
