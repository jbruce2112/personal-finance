import SwiftUI

struct HoldingsView: View {
    @Environment(Session.self) private var session
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Loaded<Holdings, _>(path: "/holdings") { h in
            Section {
                Hero(title: "All investments", amount: Money.whole(h.total))
                if let note = h.unlistedNote { Text(note).font(.footnote).foregroundStyle(.secondary) }
                if h.quotes.enabled {
                    Button(action: update) { HStack { Label("Update prices", systemImage: "arrow.clockwise"); if busy { Spacer(); ProgressView() } } }.disabled(busy)
                }
            } footer: {
                if let note = h.quotes.note() { Text(note) }
            }
            if let error { Section { Text(error).foregroundStyle(Color.down) } }
            let byHolding = h.byHolding, byAccount = h.byAccount, accounts = h.shownAccounts
            if byHolding.isWorthDrawing { Section("By holding") { RingCard(ring: byHolding) } }
            if byAccount.isWorthDrawing { Section("By account") { RingCard(ring: byAccount) } }
            if !accounts.isEmpty {
                Section("Accounts") { ForEach(accounts) { a in
                    NavigationLink(value: a.account) {
                        AmountRow(amount: Money.whole(a.cents)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.name)
                                Text(a.note).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                } }
            }
            Section("Every holding") {
                if h.holdings.isEmpty { Text("No holdings yet. Import a positions file in the web app.").foregroundStyle(.secondary) }
                ForEach(h.holdings) { x in row(x, share: h.share(x)) }
            }
        }
        .navigationTitle("Investments")
        .hideAmountsButton()
        .navigationDestination(for: Account.self) { AccountView(account: $0) }
    }

    private func row(_ x: Holdings.Holding, share: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            AmountRow(amount: Money.whole(x.cents)) { Text(x.title).fontWeight(.medium) }
            Meter(value: share)
            VStack(alignment: .leading, spacing: 2) {
                if let name = x.subtitle { Text(name).lineLimit(1) }
                Text(x.line(share: share))
                Text(x.owners).lineLimit(1)
            }.font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func update() {
        busy = true; error = nil
        Task {
            do { _ = try await session.run { try await $0.data("POST", "/prices/refresh", slow: true) }; session.refresh() } catch is CancellationError {} catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}
