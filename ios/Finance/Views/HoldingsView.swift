import SwiftUI

struct HoldingsView: View {
    @Environment(Session.self) private var session
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Loaded<Holdings, _>(path: "/holdings") { h in
            Section {
                Hero(title: "All investments", amount: Money.whole(h.total))
                if h.unlistedCents != 0 { Text("Includes \(Money.whole(h.unlistedCents)) in accounts that only have a total balance.").font(.footnote).foregroundStyle(.secondary) }
                if h.quotes.enabled {
                    Button(action: update) { HStack { Label("Update prices", systemImage: "arrow.clockwise"); if busy { Spacer(); ProgressView() } } }.disabled(busy)
                }
            } footer: {
                if let last = h.quotes.last, h.quotes.enabled {
                    Text(["Updated \(when(last.at)).", last.failed.isEmpty ? "" : "No new price for \(last.failed.map { String($0.key.dropFirst(2)) }.joined(separator: ", "))."].filter { !$0.isEmpty }.joined(separator: " "))
                }
            }
            if let error { Section { Text(error).foregroundStyle(Color.down) } }
            Section {
                if h.holdings.isEmpty { Text("No holdings yet. Import a positions file in the web app.").foregroundStyle(.secondary) }
                ForEach(h.holdings) { x in row(x, share: Double(x.cents) / Double(max(1, h.total))) }
            }
        }
        .navigationTitle("Investments")
    }

    private func row(_ x: Holdings.Holding, share: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            AmountRow(amount: Money.whole(x.cents)) { Text(x.symbol.isEmpty ? x.name : x.symbol).fontWeight(.medium) }
            Meter(value: share)
            VStack(alignment: .leading, spacing: 2) {
                if !x.symbol.isEmpty && !x.name.isEmpty { Text(x.name).lineLimit(1) }
                Text([percent(share), x.key == "CASH" ? nil : "\(quantity(x.quantity)) × \(Money.price(x.price))", x.gain.map { "\($0 < 0 ? "loss" : "gain") \(Money.whole(abs($0)))" }].compactMap { $0 }.joined(separator: " · "))
                Text(x.accounts.map(\.name).joined(separator: ", ")).lineLimit(1)
            }.font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func when(_ iso: String) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: iso)?.formatted(date: .abbreviated, time: .shortened) ?? Day.label(iso)
    }

    private func update() {
        busy = true; error = nil
        Task {
            do { _ = try await session.run { try await $0.data("POST", "/prices/refresh", slow: true) }; session.refresh() } catch is CancellationError {} catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}
