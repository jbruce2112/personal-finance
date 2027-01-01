import SwiftUI

struct AccountView: View {
    let account: Account
    @Environment(Session.self) private var session
    /// Nil until one is picked, which leaves the choice to the server.
    @State private var range: String?
    @State private var adding = false
    @State private var closing = false
    @State private var editing: AccountDetail.Balance?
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
                        Button { editing = b } label: {
                            HStack {
                                AmountRow(amount: Money.exact(b.cents * sign)) { Text(Day.label(b.date)).foregroundStyle(Color.primary) }
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                            }
                        }
                        .accessibilityHint("Edits or deletes this balance")
                        .swipeActions { Button("Delete") { deleting = b }.tint(.red) }
                    }
                } header: { Text("Balance history") } footer: { Text("Tap a balance to edit or delete it." + (d.balances.count > 12 ? " These are the latest 12. The web app has the rest." : "")) }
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
        .sheet(isPresented: $adding) { BalanceView(account: account, old: nil).lockable() }
        .sheet(item: $editing) { BalanceView(account: account, old: $0).lockable() }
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
    /// Worked out here and not in `body`, which runs again for every move of a finger over the chart.
    private let points: [DayAmount]

    init(d: AccountDetail, range: Binding<String?>) {
        self.d = d
        _range = range
        points = d.history
    }

    var body: some View {
        let a = d.account, label = a.isDebt ? "Owed" : "Balance", at = picked.flatMap { points.nearest($0) }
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

/// Adds a balance, or edits or deletes an old one.
private struct BalanceView: View {
    let account: Account
    let old: AccountDetail.Balance?
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var date: Date
    @State private var error: String?
    @State private var busy = false
    @State private var deleting = false
    @FocusState private var focused: Bool

    init(account: Account, old: AccountDetail.Balance?) {
        self.account = account
        self.old = old
        _text = State(initialValue: old.map { Money.typed(account.isDebt ? -$0.cents : $0.cents) } ?? "")
        _date = State(initialValue: old.flatMap { Day.date($0.date) } ?? .now)
    }

    /// Nothing is different from the balance being edited.
    private var isSame: Bool { old.map { $0.cents == cents && $0.date == Day.iso(date) } ?? false }
    /// As the server keeps it. Nil when what's typed isn't an amount.
    private var cents: Int? { Money.cents(text).map { account.isDebt ? -$0 : $0 } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("$").foregroundStyle(.secondary)
                        TextField(account.isDebt ? "Amount you owe" : "Balance", text: $text).keyboardType(.decimalPad).focused($focused)
                        if account.canBeNegative {
                            // The number pad has no minus key.
                            Button(account.isDebt ? "In credit" : "Overdrawn", systemImage: "plus.forwardslash.minus") { text = Money.flipped(text) }.labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                    }
                    DatePicker("At the end of", selection: $date, in: ...Date.now, displayedComponents: .date)
                } footer: {
                    if old != nil { Text("Your net worth from that day on is worked out again.") } else if account.group == AccountGroup.investments.rawValue { Text("If this account lists its holdings, a newer balance replaces their value until you update the holdings.") }
                }
                if let error { Section { Text(error).foregroundStyle(Color.down) } }
                if let old {
                    Section {
                        Button("Delete balance", role: .destructive) { deleting = true }.disabled(busy)
                            .confirmationDialog("Delete this balance?", isPresented: $deleting, titleVisibility: .visible) {
                                Button("Delete the balance from \(Day.label(old.date))", role: .destructive) { send("DELETE", "/balances/\(old.id)") }
                            }
                    }
                }
            }
            .navigationTitle(account.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(busy || text.isEmpty || isSame) }
            }
            // The keyboard would cover the delete button.
            .onAppear { focused = old == nil }
        }
        .interactiveDismissDisabled(busy)
    }

    private func save() {
        guard let cents else { error = "Enter the balance as a number."; return }
        let body = NewBalance(cents: cents, date: Day.iso(date))
        if let old { send("PUT", "/balances/\(old.id)", body) } else { send("POST", "/accounts/\(account.id)/balances", body) }
    }

    private func send(_ method: String, _ path: String, _ body: (any Encodable)? = nil) {
        busy = true; error = nil
        Task {
            do {
                _ = try await session.run { try await $0.data(method, path, body: body) }
                session.refresh()
                dismiss()
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}
