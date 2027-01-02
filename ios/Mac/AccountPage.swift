import SwiftUI

/// One account: what it holds, how it got there, and the ways to change it.
struct AccountPage: View {
    let id: Int
    /// Called after the account is deleted.
    let gone: () -> Void
    @Environment(Session.self) private var session
    /// Nil until one is picked, which leaves the choice to the server.
    @State private var range: String?
    /// How many transactions back from the newest the list starts.
    @State private var offset = 0
    /// The last choice that could be shown.
    @State private var shown: (range: String?, offset: Int) = (nil, 0)
    @State private var allBalances = false
    @State private var sheet: Sheet?

    private enum Sheet: Identifiable {
        case balance(AccountDetail), fix(AccountDetail, AccountDetail.Balance), holdings(AccountDetail), edit(AccountDetail), loan(AccountDetail), area(AccountDetail)
        var id: String {
            switch self {
            case .balance: "balance"
            case .fix(_, let b): "fix \(b.id)"
            case .holdings: "holdings"
            case .edit: "edit"
            case .loan: "loan"
            case .area: "area"
            }
        }
    }

    var body: some View {
        MacPage<AccountDetail, _>(path: AccountDetail.path(id, range: range, offset: offset), onSettled: { [range, offset] ok in
            if ok { shown = (range, offset) } else { (self.range, self.offset) = shown }
        }) { d in
            let a = d.account
            AccountHead(d: d, range: $range)
            HStack {
                Button("Update Balance…") { sheet = .balance(d) }.buttonStyle(.borderedProminent)
                if a.isInvestment { Button("Edit Holdings…") { sheet = .holdings(d) } }
                Button("Edit Account…") { sheet = .edit(d) }
            }
            if a.canMarkClosed { PaidOffCard(account: a) }
            if d.showsPayments { PaymentsCard(d: d) { sheet = .loan(d) } }
            if d.showsHousePrices { HousePricesCard(d: d) { sheet = .area(d) } }
            if d.ring.isWorthDrawing { Card(title: "Breakdown") { RingCard(ring: d.ring).frame(maxWidth: 460).frame(maxWidth: .infinity) } }
            if let ps = d.positions, !ps.isEmpty {
                Titled(title: "Holdings") { Rows(columns: holdingColumns(d), rows: ps) }
            }
            if !d.transactions.isEmpty {
                Titled(title: d.transactionsTitle) {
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
                Titled(title: d.enteredTitle) {
                    Rows(columns: balanceColumns(d), rows: d.balances(all: allBalances), hasButtons: true)
                    if d.hasMoreBalances { Button(d.balancesButton(all: allBalances)) { allBalances.toggle() } }
                }
            }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .balance(let d): BalanceSheet(d)
            case .fix(let d, let b): BalanceSheet(d, old: b)
            case .holdings(let d): HoldingsSheet(d)
            case .edit(let d): AccountSheet(old: d, deleted: gone)
            case .loan(let d): LoanSheet(d)
            case .area(let d): AreaSheet(d)
            }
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

    private func balanceColumns(_ d: AccountDetail) -> [Column<AccountDetail.Balance>] {
        let a = d.account
        return [
            Column<AccountDetail.Balance>("Date", key: { .text($0.date) }) { Text(Day.label($0.date)) },
            Column<AccountDetail.Balance>(a.isDebt ? "Owed" : "Balance", width: 160, isNumber: true, key: { .number(Double(a.asShown($0.cents))) }) { Text(Money.exact(a.asShown($0.cents))).monospacedDigit() },
            Column<AccountDetail.Balance>("", width: 130, isNumber: true, key: { .text($0.date) }) { b in
                HStack(spacing: 12) {
                    Button("Edit") { sheet = .fix(d, b) }.accessibilityLabel("Edit the balance of \(Day.label(b.date))")
                    ConfirmButton(title: "Delete", question: "Delete this balance?", sure: b.deleteTitle) { try await session.save(Change(method: "DELETE", path: b.path)) }.accessibilityLabel("Delete the balance of \(Day.label(b.date))")
                }
                .buttonStyle(.link)
            },
        ]
    }
}

private struct PaidOffCard: View {
    let account: Account
    @Environment(Session.self) private var session
    var body: some View {
        Card(title: "Paid off") {
            Text("You owe nothing here, so the app no longer asks for its balance. Mark it as closed to take it off your list of debts. Its history stays in your charts, and you can reopen it with Edit Account.")
            ConfirmButton(title: "Mark as Closed", question: "Mark \(account.name) as closed?", sure: "Mark as Closed", isDestructive: false) { try await session.save(account.close) }
        }
    }
}

private struct PaymentsCard: View {
    let d: AccountDetail
    let set: () -> Void
    @Environment(Session.self) private var session
    var body: some View {
        Card(title: "Monthly payments") {
            if let note = d.paymentsNote {
                Text(note)
                if let next = d.outlook?.next {
                    AmountRow(amount: Money.exact(next.principal)) { Text(next.principalTitle) }
                    AmountRow(amount: Money.exact(next.interest)) { Text("Interest") }
                    if let payoff = d.outlook?.payoff { AmountRow(amount: Day.month(payoff)) { Text("Paid off") } }
                }
                if d.neverPaysOff { Banner(symbol: "exclamationmark.triangle.fill") { Text("The payment doesn’t cover the interest, so this loan isn’t going down. Check the rate and the payment.") } }
                Text("It’s an estimate. When a statement arrives, enter its balance and the payments carry on from there.").foregroundStyle(.secondary)
                HStack {
                    Button("Change Rate or Payment…", action: set)
                    ConfirmButton(title: "Stop…", question: "Go back to the balance you entered?", sure: "Stop Monthly Payments") { try await session.save(d.account.stop("loan")) }
                }
            } else {
                Text("Let this balance go down by itself each month, from the rate and payment. You can still enter the real balance at any time.")
                Button("Set Up Monthly Payments…", action: set)
            }
        }
    }
}

private struct HousePricesCard: View {
    let d: AccountDetail
    let choose: () -> Void
    @Environment(Session.self) private var session
    var body: some View {
        Card(title: "House prices") {
            if let note = d.followsNote {
                Text(note)
                Text("It follows the area, not your house. After an appraisal, enter its value as the balance and the index carries on from there.").foregroundStyle(.secondary)
                if let problem = d.followsProblem { Banner(symbol: "exclamationmark.triangle.fill") { Text(problem) } }
                HStack {
                    Button("Change Area…", action: choose)
                    ConfirmButton(title: "Stop Following…", question: "Go back to the value you entered?", sure: "Stop Following") { try await session.save(d.account.stop("area")) }
                }
            } else {
                Text("Let this value go up and down with house prices in your metro area. You can still enter your own value at any time.")
                Button("Follow House Prices…", action: choose)
            }
        }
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
