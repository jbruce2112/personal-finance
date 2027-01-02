import SwiftUI

struct RetirementView: View {
    @Environment(Session.self) private var session

    var body: some View {
        Loaded<RetirementPage, _>(path: "/retirement") { d in
            if let r = d.result, !r.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Hero(title: d.goalTitle, amount: r.headline)
                        Text(r.targetNote).font(.subheadline).foregroundStyle(.secondary)
                        if let p = r.progress, let saved = r.savedNote {
                            Meter(value: p)
                            Text(saved).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Label { Text(r.verdict) } icon: { Image(systemName: r.good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(r.good ? Color.up : Color.down) }.font(.subheadline)
                    RetirementChart(r: r, rate: d.rate)
                } footer: { Text("In today’s money. An estimate, not a forecast: it assumes the same return every year.") }
                .listRowSeparator(.hidden)

                Section {
                    AmountRow(amount: Money.whole(d.investments)) { Text("Saved today") }
                    AmountRow(amount: Money.whole(r.need.goal)) { Text("Retirement goal") }
                    AmountRow(amount: Money.whole(r.atTarget)) { Text(r.atTargetTitle).fontWeight(.semibold) }
                }

                if let t = d.track { pace(t, d) }

                Section("Your goal at other returns") {
                    ForEach(d.otherRates) { x in AmountRow(amount: when(x.reached, now: r.age)) { Text(x.label) } }
                }
                Section { web("Change your figures in the web app") }
            } else {
                Section {
                    Text("Nothing to show yet. Fill in the web app’s Retirement page, and it will show up here.").foregroundStyle(.secondary)
                    web("Open the Retirement page")
                }
            }
        }
        .navigationTitle("Retirement")
        .hideAmountsButton()
    }

    @ViewBuilder private func pace(_ t: RetirementPage.Track, _ d: RetirementPage) -> some View {
        Section {
            let state = t.pace(now: d.investments), behind = state == .behind
            if state == .ended {
                Text(t.verdict(now: d.investments))
            } else if state == .early {
                Label { Text(t.verdict(now: d.investments)) } icon: { Image(systemName: "clock").foregroundStyle(.secondary) }
            } else {
                Label { Text(t.verdict(now: d.investments)) } icon: { Image(systemName: behind ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(behind ? Color.down : Color.up) }
            }
            if let e = t.expected {
                AmountRow(amount: Money.whole(e)) { Text("Expected by now") }
                PaceChart(t: t)
            }
        } header: { Text("Are you on track?") } footer: {
            Text(t.footer)
        }
        .listRowSeparator(.hidden)
    }

    @ViewBuilder private func web(_ title: String) -> some View {
        if let url = session.web("/retirement") { Link(title, destination: url) }
    }
}
