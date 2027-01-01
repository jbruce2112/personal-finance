import Charts
import SwiftUI

struct RetirementView: View {
    @Environment(Session.self) private var session

    var body: some View {
        Loaded<RetirementPage, _>(path: "/retirement") { d in
            if let r = d.result, !r.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Hero(title: "At \(d.rate) a year, your goal", amount: r.headline)
                        Text("Your target is age \(String(r.target)).").font(.subheadline).foregroundStyle(.secondary)
                        if let p = r.progress {
                            Meter(value: p)
                            Text("\(percent(p)) of your goal saved").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Label { Text(r.verdict) } icon: { Image(systemName: r.good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(r.good ? Color.up : Color.down) }.font(.subheadline)
                    RetirementChart(r: r, rate: d.rate)
                } footer: { Text("In today’s money. An estimate, not a forecast: it assumes the same return every year.") }
                .listRowSeparator(.hidden)

                Section {
                    AmountRow(amount: Money.whole(d.investments)) { Text("Saved today") }
                    AmountRow(amount: Money.whole(r.need.goal)) { Text("Retirement goal") }
                    AmountRow(amount: Money.whole(r.atTarget)) { Text("Savings at \(String(r.target))").fontWeight(.semibold) }
                }

                if let t = d.track { pace(t, d) }

                Section("Your goal at other returns") {
                    ForEach(r.rates.filter { $0.growth != d.input.growth }) { x in AmountRow(amount: when(x.reached, now: r.age)) { Text("\(rateLabel(x.growth)) a year") } }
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

    @ViewBuilder private func pace(_ t: RetirementPage.Track, _ d: RetirementPage) -> some View {
        Section {
            let behind = d.investments < t.expected ?? 0
            if t.expected == nil {
                Text(t.verdict(now: d.investments))
            } else if t.earlyUntil != nil {
                Label { Text(t.verdict(now: d.investments)) } icon: { Image(systemName: "clock").foregroundStyle(.secondary) }
            } else {
                Label { Text(t.verdict(now: d.investments)) } icon: { Image(systemName: behind ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(behind ? Color.down : Color.up) }
            }
            if let e = t.expected {
                AmountRow(amount: Money.whole(e)) { Text("Expected by now") }
                PaceChart(t: t)
            }
        } header: { Text("Are you on track?") } footer: {
            Text("Compared with your projection from \(Day.label(t.date)), in actual dollars, so it includes inflation.\(t.newAccounts > 0 ? " Investment accounts added since then change the comparison." : "")")
        }
        .listRowSeparator(.hidden)
    }

    @ViewBuilder private func web(_ title: String) -> some View {
        if let server = session.client?.server, let url = URL(string: "/#/retirement", relativeTo: server) { Link(title, destination: url.absoluteURL) }
    }
}

private struct PaceChart: View {
    let t: RetirementPage.Track

    private struct Point: Identifiable { let date: Date; let value: Double; var id: Date { date } }
    private struct Line: Identifiable { let id: String; let color: Color; let points: [Point] }

    private func point(_ day: String, _ cents: Int?) -> Point? {
        guard let date = Day.date(day), let cents else { return nil }
        return Point(date: date, value: cents.dollars)
    }
    private var lines: [Line] {
        let expected = t.history.compactMap { point($0.date, $0.expected) } + t.ahead.compactMap { point($0.date, $0.cents) }
        return [Line(id: "Expected", color: .secondary, points: expected), Line(id: "Your investments", color: .main, points: (t.before ?? []).compactMap { point($0.date, $0.cents) } + t.history.compactMap { point($0.date, $0.cents) })]
    }

    var body: some View {
        let lines = lines, now = lines[1].points.last
        // On the side of the dot away from the projection, so the line doesn't cross the word.
        let above = (now?.value ?? 0) > (lines[0].points.first { $0.date == now?.date }?.value ?? .infinity)
        Chart {
            ForEach(lines) { l in ForEach(l.points) { p in
                LineMark(x: .value("Date", p.date), y: .value("Amount", p.value), series: .value("Line", l.id)).foregroundStyle(l.color).lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
            } }
            if let now {
                PointMark(x: .value("Date", now.date), y: .value("Amount", now.value)).foregroundStyle(Color.main).symbolSize(70)
                    .annotation(position: above ? .top : .bottom, spacing: 4) { Text("Today").font(.caption2).foregroundStyle(.secondary) }
            }
        }
        .moneyAxis()
        .frame(height: 200)
        .accessibilityLabel("Your investments since \(Day.label(t.before?.first?.date ?? t.date)), beside what you expected")
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines) { l in HStack { Capsule().fill(l.color).frame(width: 18, height: 3); Text(l.id) } }
        }.font(.footnote)
    }
}

private struct RetirementChart: View {
    let r: RetirementPage.Result
    let rate: String

    var body: some View {
        let main = Color.main
        Chart {
            RuleMark(y: .value("Goal", r.need.goal.dollars)).foregroundStyle(.secondary).lineStyle(.init(lineWidth: 1.5, dash: [5, 4]))
                .annotation(position: .top, alignment: .leading, spacing: 2) { Text("Goal").font(.caption2).foregroundStyle(.secondary) }
            ForEach(r.shown) { p in
                LineMark(x: .value("Age", p.age), y: .value("Amount", p.cents.dollars)).foregroundStyle(main).lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
        .chartXScale(domain: r.age...max(r.age + 1, r.shown.last?.age ?? r.age))
        .chartXAxisLabel("Age")
        .moneyAxis()
        .frame(height: 230)
        .accessibilityLabel("Savings by age at \(rate) a year. \(r.headline) for the goal of \(Money.whole(r.need.goal)).")
    }
}
