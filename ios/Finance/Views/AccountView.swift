import SwiftUI

struct AccountView: View {
    let account: Account
    @Environment(Session.self) private var session
    /// Nil until one is picked, which leaves the choice to the server.
    @State private var range: String?
    @State private var adding = false
    @State private var closing = false
    @State private var deleting: AccountDetail.Balance?
    @State private var error: String?

    var body: some View {
        Loaded<AccountDetail, _>(path: "/accounts/\(account.id)\(range.map { "?range=\($0)" } ?? "")") { d in
            let a = d.account, sign = a.isDebt ? -1 : 1
            Section {
                AccountCard(d: d, range: $range)
                Button("Update balance", systemImage: "plus") { adding = true }
            }
            if a.paidOff == true && !a.closed {
                Section { Button("Mark as closed", systemImage: "checkmark.circle", action: close).disabled(closing) } header: { Text("Paid off") } footer: {
                    Text("You owe nothing here, so the app no longer asks for its balance. Closing it takes it off your list of debts. Its history stays in your charts, and you can reopen it in the web app.")
                }
            }
            if let next = d.outlook?.next {
                Section {
                    AmountRow(amount: Money.exact(next.principal)) { Text("Off the loan on \(Day.label(next.date))") }
                    AmountRow(amount: Money.exact(next.interest)) { Text("Interest") }
                    if let payoff = d.outlook?.payoff { AmountRow(amount: Day.month(payoff)) { Text("Paid off") } }
                } header: { Text("Next payment") } footer: { Text("This balance goes down by itself each month, as an estimate. When a statement arrives, enter its balance. The rate and payment are set in the web app.") }
            }
            if let ps = d.positions, !ps.isEmpty {
                Section("Holdings") { ForEach(ps) { p in
                    AmountRow(amount: Money.whole(p.cents)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.symbol.isEmpty ? p.name : p.symbol)
                            if p.key != "CASH" { Text("\(quantity(p.quantity)) × \(Money.price(p.current))").font(.footnote).foregroundStyle(.secondary) }
                        }
                    }
                } }
            }
            if !d.balances.isEmpty {
                Section {
                    ForEach(d.balances.prefix(12)) { b in
                        AmountRow(amount: Money.exact(b.cents * sign)) { Text(Day.label(b.date)) }
                            .swipeActions { Button("Delete") { deleting = b }.tint(.red) }
                    }
                } header: { Text("Balance history") } footer: { if d.balances.count > 12 { Text("The latest 12. The web app has the rest.") } }
            }
            if !d.transactions.isEmpty {
                Section {
                    ForEach(d.transactions) { t in
                        AmountRow(amount: Money.exact(t.cents)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.payee.isEmpty ? "No description" : t.payee).lineLimit(2)
                                Text([Day.label(t.date), t.category].filter { !$0.isEmpty }.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text("Transactions") } footer: { if d.transactionCount > d.transactions.count { Text("The latest \(d.transactions.count) of \(d.transactionCount.formatted()). The web app has the rest.") } }
            }
        }
        .navigationTitle(account.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $adding) { AddBalanceView(account: account).lockable() }
        .confirmationDialog("Delete this balance?", isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { b in
            Button("Delete the balance from \(Day.label(b.date))", role: .destructive) {
                Task { do { _ = try await session.run { try await $0.data("DELETE", "/balances/\(b.id)") }; session.refresh() } catch is CancellationError {} catch { self.error = error.localizedDescription } }
            }
        }
        .alert("That didn’t work", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {} message: { Text(error ?? "") }
    }

    private func close() {
        closing = true
        Task {
            do { _ = try await session.run { try await $0.data("PATCH", "/accounts/\(account.id)", body: CloseAccount()) }; session.refresh() } catch is CancellationError {} catch { self.error = error.localizedDescription }
            closing = false
        }
    }
}

private struct AccountCard: View {
    let d: AccountDetail
    @Binding var range: String?
    @State private var picked: Date?

    var body: some View {
        let a = d.account, points = d.history, label = a.isDebt ? "Owed" : "Balance", at = picked.flatMap { points.nearest($0) }
        VStack(alignment: .leading, spacing: 6) {
            Hero(title: title(at), amount: Money.exact(at?.cents ?? a.shown))
            // It compares with today, so it steps aside while another day is picked.
            if let c = d.chart?.change { ChangeLine(owed: a.isDebt, change: c).opacity(at == nil ? 1 : 0).accessibilityHidden(at != nil) }
            Text(a.asOf == nil ? "No balance yet" : "As of \(Day.label(a.asOf))").foregroundStyle(.secondary)
        }
        if let chart = d.chart, points.count > 1 {
            TimeChart(points: points, label: label, picked: $picked).listRowSeparator(.hidden)
            RangePicker(range: .init(get: { range ?? chart.range }, set: { range = $0 }))
        }
    }

    private func title(_ at: DayAmount?) -> String {
        let debt = d.account.isDebt
        if let at { return "\(debt ? "Owed" : "Balance") on \(Day.label(Day.iso(at.date)))" }
        return (debt ? "Amount you owe" : d.account.kindLabel) + (d.account.closed ? " · closed" : "")
    }
}

private struct AddBalanceView: View {
    let account: Account
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var date = Date.now
    @State private var error: String?
    @State private var busy = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("$").foregroundStyle(.secondary)
                        TextField(account.isDebt ? "Amount you owe" : "Balance", text: $text).keyboardType(.decimalPad).focused($focused)
                        if account.group == AccountGroup.cash.rawValue {
                            // The number pad has no minus key.
                            Button("Overdrawn", systemImage: "plus.forwardslash.minus") { text = text.hasPrefix("-") ? String(text.dropFirst()) : "-" + text }.labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                    }
                    DatePicker("At the end of", selection: $date, in: ...Date.now, displayedComponents: .date)
                } footer: {
                    if account.group == AccountGroup.investments.rawValue { Text("If this account lists its holdings, a newer balance replaces their value until you update the holdings.") }
                }
                if let error { Section { Text(error).foregroundStyle(Color.down) } }
            }
            .navigationTitle(account.name)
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
        let body = NewBalance(cents: account.isDebt ? -c : c, date: Day.iso(date))
        Task {
            do {
                _ = try await session.run { try await $0.data("POST", "/accounts/\(account.id)/balances", body: body) }
                session.refresh()
                dismiss()
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}
