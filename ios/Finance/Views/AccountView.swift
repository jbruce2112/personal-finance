import SwiftUI

struct AccountView: View {
    let account: Account
    @Environment(Session.self) private var session
    /// Nil until one is picked, which leaves the choice to the server.
    @State private var range: String?
    /// The last range that could be shown.
    @State private var shownRange: String?
    @State private var adding = false
    @State private var closing = false
    @State private var editing: AccountDetail.Balance?
    @State private var deleting: AccountDetail.Balance?
    @State private var error: String?

    var body: some View {
        Loaded<AccountDetail, _>(path: AccountDetail.path(account.id, range: range)) { d in
            let a = d.account
            Section {
                AccountCard(d: d, range: $range)
                Button("Update balance", systemImage: "plus") { adding = true }
            }
            if a.canMarkClosed {
                Section { Button("Mark as closed", systemImage: "checkmark.circle", action: close).disabled(closing) } header: { Text("Paid off") } footer: {
                    Text("You owe nothing here, so the app no longer asks for its balance. Closing it takes it off your list of debts. Its history stays in your charts, and you can reopen it in the web app.")
                }
            }
            if let next = d.outlook?.next {
                Section {
                    AmountRow(amount: Money.exact(next.principal)) { Text(next.principalTitle) }
                    AmountRow(amount: Money.exact(next.interest)) { Text("Interest") }
                    if let payoff = d.outlook?.payoff { AmountRow(amount: Day.month(payoff)) { Text("Paid off") } }
                } header: { Text("Next payment") } footer: { Text("This balance goes down by itself each month, as an estimate. When a statement arrives, enter its balance. The rate and payment are set in the web app.") }
            }
            if let ps = d.positions, !ps.isEmpty {
                Section("Holdings") { ForEach(ps) { p in
                    AmountRow(amount: Money.whole(p.cents)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.title)
                            if let note = p.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                        }
                    }
                } }
            }
            if !d.balances.isEmpty {
                Section {
                    ForEach(d.recentBalances) { b in
                        Button { editing = b } label: {
                            HStack {
                                AmountRow(amount: Money.exact(a.asShown(b.cents))) { Text(Day.label(b.date)).foregroundStyle(Color.primary) }
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                            }
                        }
                        .accessibilityHint("Edits or deletes this balance")
                        .swipeActions { Button("Delete") { deleting = b }.tint(.red) }
                    }
                } header: { Text("Balance history") } footer: { Text(d.balancesFooter) }
            }
            if !d.transactions.isEmpty {
                Section {
                    ForEach(d.transactions) { t in
                        AmountRow(amount: Money.exact(t.cents)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.title).lineLimit(2)
                                Text(t.note).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text("Transactions") } footer: { if let footer = d.transactionsFooter { Text(footer) } }
            }
        } onSettled: { [range] ok in
            if ok { shownRange = range } else { self.range = shownRange }
        }
        .navigationTitle(account.name)
        .navigationBarTitleDisplayMode(.inline)
        .hideAmountsButton()
        .sheet(isPresented: $adding) { BalanceView(account: account, old: nil).lockable() }
        .sheet(item: $editing) { BalanceView(account: account, old: $0).lockable() }
        .confirmationDialog("Delete this balance?", isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { b in
            Button(b.deleteTitle, role: .destructive) {
                Task { do { _ = try await session.run { try await $0.data("DELETE", b.path) }; session.refresh() } catch is CancellationError {} catch { self.error = error.localizedDescription } }
            }
        }
        .alert("That didn’t work", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {} message: { Text(error ?? "") }
    }

    private func close() {
        closing = true
        Task {
            do { _ = try await session.run { try await $0.data("PATCH", account.path, body: CloseAccount()) }; session.refresh() } catch is CancellationError {} catch { self.error = error.localizedDescription }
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
        let a = d.account, at = picked.flatMap { points.nearest($0) }
        VStack(alignment: .leading, spacing: 6) {
            Hero(title: a.heading(at: at), amount: Money.exact(at?.cents ?? a.shown))
            // It compares with today, so it steps aside while another day is picked.
            if let c = d.chart?.change { ChangeLine(owed: a.isDebt, change: c).opacity(at == nil ? 1 : 0).accessibilityHidden(at != nil) }
            Text(a.asOfNote).foregroundStyle(.secondary)
        }
        if let chart = d.chart, points.makesChart {
            TimeChart(points: points, label: a.balanceLabel, picked: $picked).listRowSeparator(.hidden)
            RangePicker(range: .init(get: { range ?? chart.range }, set: { range = $0 }))
        }
    }
}

/// Adds a balance, or edits or deletes an old one.
private struct BalanceView: View {
    let account: Account
    let old: AccountDetail.Balance?
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var form: BalanceForm
    @State private var error: String?
    @State private var busy = false
    @State private var deleting = false
    @FocusState private var focused: Bool

    init(account: Account, old: AccountDetail.Balance?) {
        self.account = account
        self.old = old
        _form = State(initialValue: BalanceForm(account: account, old: old))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("$").foregroundStyle(.secondary)
                        TextField(form.fieldLabel, text: $form.text).keyboardType(.decimalPad).focused($focused).hiddenFigure(form.text, isFocused: focused)
                        if let sign = account.signLabel {
                            Button(sign, systemImage: "plus.forwardslash.minus") { form.flip() }.labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                    }
                    DatePicker("At the end of", selection: $form.date, in: ...Date.now, displayedComponents: .date)
                } footer: {
                    if let footer = form.footer { Text(footer) }
                }
                if let error { Section { Text(error).foregroundStyle(Color.down) } }
                if let old {
                    Section {
                        Button("Delete balance", role: .destructive) { deleting = true }.disabled(busy)
                            .confirmationDialog("Delete this balance?", isPresented: $deleting, titleVisibility: .visible) {
                                Button(old.deleteTitle, role: .destructive) { send("DELETE", old.path) }
                            }
                    }
                }
            }
            .navigationTitle(account.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(busy || !form.canSave) }
            }
            // The keyboard would cover the delete button.
            .onAppear { focused = old == nil }
        }
        .interactiveDismissDisabled(busy)
    }

    private func save() {
        do {
            let r = try form.request()
            send(r.method, r.path, r.body)
        } catch { self.error = error.localizedDescription }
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
