import Charts
import SwiftUI

struct RetirementView: View {
    @Environment(Session.self) private var session

    var body: some View {
        Loaded<RetirementPage, _>(path: "/retirement") { d in
            if let r = d.result, !r.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Hero(title: "At \(d.rate) a year, your full goal", amount: r.headline)
                        Text("Basic goal: \(when(r.basicAge, now: r.age).lowercased()). Your target is age \(String(r.target)).").font(.subheadline).foregroundStyle(.secondary)
                        if let p = r.progress {
                            Meter(value: p)
                            Text("\(percent(p)) of the full goal saved").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Label { Text(r.verdict(partialAge: d.input.partialAge)) } icon: { Image(systemName: r.good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(r.good ? Color.up : Color.down) }.font(.subheadline)
                    RetirementChart(r: r, rate: d.rate)
                } footer: { Text("In today’s money. An estimate, not a forecast: it assumes the same return every year.") }
                .listRowSeparator(.hidden)

                Section {
                    AmountRow(amount: Money.whole(d.investments)) { Text("Saved today") }
                    AmountRow(amount: Money.whole(r.need.basic)) { Text("Basic goal") }
                    AmountRow(amount: Money.whole(r.need.full)) { Text("Full goal") }
                    AmountRow(amount: Money.whole(r.atFull)) { Text("Savings at \(String(r.target))").fontWeight(.semibold) }
                }

                Section("Full goal at other returns") {
                    ForEach(r.rates.filter { $0.growth != d.input.growth }) { x in AmountRow(amount: when(x.full, now: r.age)) { Text("\(rateLabel(x.growth)) a year") } }
                    if let p = r.plan { AmountRow(amount: when(p.full, now: r.age, last: p.lastAge)) { Text(p.name) } }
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
    }

    @ViewBuilder private func web(_ title: String) -> some View {
        if let server = session.client?.server, let url = URL(string: "/#/retirement", relativeTo: server) { Link(title, destination: url.absoluteURL) }
    }
}

private struct RetirementChart: View {
    let r: RetirementPage.Result
    let rate: String

    private struct Line: Identifiable { let id: String; let label: String; let color: Color; let points: [RetirementPage.Point] }
    private var lines: [Line] {
        [Line(id: "mine", label: "At \(rate) a year", color: .c1, points: r.shown)] + (r.plan.map { [Line(id: "plan", label: $0.name, color: .c2, points: $0.points)] } ?? [])
    }

    var body: some View {
        let lines = lines
        Chart {
            RuleMark(y: .value("Goal", r.need.basic.dollars)).foregroundStyle(.secondary).lineStyle(.init(lineWidth: 1.5, dash: [5, 4]))
                .annotation(position: .bottom, alignment: .leading, spacing: 2) { Text("Basic goal").font(.caption2).foregroundStyle(.secondary) }
            if r.need.full > r.need.basic {
                RuleMark(y: .value("Goal", r.need.full.dollars)).foregroundStyle(.secondary).lineStyle(.init(lineWidth: 1.5, dash: [5, 4]))
                    .annotation(position: .top, alignment: .leading, spacing: 2) { Text("Full goal").font(.caption2).foregroundStyle(.secondary) }
            }
            ForEach(lines) { l in ForEach(l.points) { p in
                LineMark(x: .value("Age", p.age), y: .value("Amount", p.cents.dollars), series: .value("Line", l.id)).foregroundStyle(l.color).lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
            } }
        }
        .chartXScale(domain: r.age...max(r.age + 1, lines.flatMap(\.points).map(\.age).max() ?? r.age))
        .chartXAxisLabel("Age")
        .moneyAxis()
        .frame(height: 230)
        .accessibilityLabel("Savings by age at \(rate) a year. \(r.headline) for the full goal of \(Money.whole(r.need.full)).")
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines) { l in HStack { Capsule().fill(l.color).frame(width: 18, height: 3); Text(l.label) } }
        }.font(.footnote)
    }
}
