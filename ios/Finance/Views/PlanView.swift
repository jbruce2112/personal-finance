import Charts
import SwiftUI

struct PlanView: View {
    @Environment(Session.self) private var session
    @State private var picked: Int?
    @State private var other: Int?
    @State private var basis = Basis.investments
    @State private var real = false

    var body: some View {
        Loaded<PlanPage, _>(path: "/plan") { d in
            if let s = d.scenario(picked), let last = s.result.rows.last {
                Section {
                    if d.scenarios.count > 1 {
                        Picker("Plan", selection: .init(get: { s.id }, set: { picked = $0; if other == $0 { other = nil } })) { ForEach(d.scenarios) { Text($0.name).tag($0.id) } }
                    } else { Text(s.name).fontWeight(.medium) }
                    PlanCard(d: d, s: s, last: last, other: d.scenarios.first { $0.id == other && $0.id != s.id }, basis: basis, real: real)
                    Picker("Measure", selection: $basis) { ForEach(Basis.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
                    Toggle("In today’s money", isOn: $real)
                    if d.scenarios.count > 1 {
                        Picker("Compare with", selection: $other) {
                            Text("Nothing").tag(Int?.none)
                            ForEach(d.scenarios.filter { $0.id != s.id }) { Text($0.name).tag(Int?.some($0.id)) }
                        }
                    }
                } footer: { Text("An estimate, not a forecast. It assumes the same growth every year, and real years vary a lot.") }
                .listRowSeparator(.hidden)

                if !d.goals.isEmpty { Section("Goals") { ForEach(d.goals) { goal($0, d, s) } } }
                if let t = d.track { track(t, d) }
                Section {
                    NavigationLink("Year by year") { YearsView(d: d, s: s, real: $real) }
                    if let server = session.client?.server, let url = URL(string: "/#/plan", relativeTo: server) { Link("Change plans in the web app", destination: url.absoluteURL) }
                }
            } else {
                Section { Text("No plans yet. Make one in the web app’s Plan page, and it will show up here.").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Plan")
    }

    private func goal(_ g: PlanPage.Goal, _ d: PlanPage, _ s: PlanPage.Scenario) -> some View {
        let have = d.now[g.basis], share = Double(have) / Double(g.cents)
        return VStack(alignment: .leading, spacing: 6) {
            AmountRow(amount: percent(share)) { Text(g.name).fontWeight(.medium) }
            Meter(value: share)
            Text("\(Money.whole(have)) of \(Money.whole(g.cents)) in \(g.basis.label.lowercased())\(g.inflate != 0 ? ", in today’s money" : "")\(g.year.map { ", by \(String($0))" } ?? "")").font(.footnote).foregroundStyle(.secondary)
            if let r = s.result.goals.first(where: { $0.id == g.id }) {
                let x = GoalStatus(g, r, endYear: s.plan.endYear)
                Label { Text("\(Text(x.label).fontWeight(.semibold).foregroundStyle(x.good ? Color.up : Color.down)) \(x.detail)") } icon: { Image(systemName: x.good ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(x.good ? Color.up : Color.down) }.font(.subheadline)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func track(_ t: PlanPage.Track, _ d: PlanPage) -> some View {
        Section {
            if t.date == d.now.date && t.newAccounts == 0 {
                Text("Started today. Check back after your next balance update.").foregroundStyle(.secondary)
            } else if let p = t.planned {
                ForEach(Basis.allCases) { b in
                    let diff = d.now[b] - p[b]
                    VStack(alignment: .leading, spacing: 2) {
                        AmountRow(amount: diff == 0 ? "As planned" : "\(Money.whole(abs(diff))) \(diff < 0 ? "behind" : "ahead")", color: diff < 0 ? .down : .up) { Text(b.label) }
                        Text("\(Money.whole(d.now[b])) now, \(Money.whole(p[b])) planned").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } else { Text("That plan has ended.").foregroundStyle(.secondary) }
        } header: { Text("Progress against \(t.name)") } footer: {
            Text("Compared with the plan as it was on \(Day.label(t.date)).\(t.newAccounts > 0 ? " Accounts added since then change the comparison." : "")")
        }
    }
}

private struct PlanCard: View {
    let d: PlanPage
    let s: PlanPage.Scenario
    let last: PlanPage.Row
    let other: PlanPage.Scenario?
    let basis: Basis
    let real: Bool
    @State private var picked: Date?

    private struct Point: Identifiable { let date: Date; let value: Double; var id: Date { date } }
    private struct Line: Identifiable { let id: String; let color: Color; let points: [Point] }

    private func points(_ rows: [PlanPage.Row], _ value: (PlanPage.Row) -> Int) -> [Point] { rows.compactMap { r in Day.date(r.date).map { Point(date: $0, value: value(r).dollars) } } }
    /// Names are for people and could repeat, so the lines are told apart by these ids.
    private var lines: [Line] {
        var out = [Line(id: "past", color: .primary, points: d.history.compactMap { h in Day.date(h.date).map { Point(date: $0, value: h[basis].dollars) } }),
                   Line(id: "plan", color: .c1, points: points(s.result.rows) { $0.value(basis, real: real) })]
        if let other { out.append(Line(id: "other", color: .c2, points: points(other.result.rows) { $0.value(basis, real: real) })) }
        return out
    }
    private func label(_ id: String) -> String { id == "past" ? "So far" : id == "plan" ? s.name : other?.name ?? "" }

    /// The year-end nearest the finger.
    private var row: PlanPage.Row? {
        guard let picked else { return nil }
        let rows = [s, other].compactMap { $0?.result.rows }.max { $0.count < $1.count } ?? []
        return rows.min { abs(Day.date($0.date)!.timeIntervalSince(picked)) < abs(Day.date($1.date)!.timeIntervalSince(picked)) }
    }

    var body: some View {
        let lines = lines, at = row, mine = at.map { r in s.result.rows.first { $0.date == r.date } } ?? last, year = at?.year ?? last.year
        let top = lines.flatMap(\.points).map(\.value).max() ?? 0
        // A goal far above the lines would flatten them.
        let goals = d.goals.filter { $0.basis == basis }.map { g in Line(id: "goal\(g.id)", color: .secondary, points: points(s.result.rows) { d.target(g, in: $0, real: real) }.filter { $0.value <= top * 1.6 }) }.filter { $0.points.count > 1 }

        VStack(alignment: .leading, spacing: 8) {
            Hero(title: "\(basis.label) at the end of \(String(year))\(d.age(in: year).map { ", age \($0)" } ?? "")", amount: mine.map { Money.whole($0.value(basis, real: real)) } ?? "–")
            if let other, let r = other.result.rows.first(where: { $0.date == (at ?? last).date }) { Text("\(Money.whole(r.value(basis, real: real))) with \(other.name)").font(.subheadline).foregroundStyle(.secondary) }
            else if let mine { Text("\(percent(s.plan.withdrawal, digits: (s.plan.withdrawal * 1000).rounded().truncatingRemainder(dividingBy: 10) == 0 ? 0 : 1)) of investments is \(Money.whole(mine.income(real: real) / 12)) a month").font(.subheadline).foregroundStyle(.secondary) }
        }
        if let y = s.result.runsOut { Label("The money runs out in \(String(y)).", systemImage: "exclamationmark.triangle").foregroundStyle(Color.down) }
        Chart {
            ForEach(goals) { l in ForEach(l.points) { p in
                LineMark(x: .value("Date", p.date), y: .value("Goal", p.value), series: .value("Line", l.id)).foregroundStyle(.secondary).lineStyle(.init(lineWidth: 1.5, dash: [5, 4]))
            } }
            ForEach(lines) { l in ForEach(l.points) { p in
                LineMark(x: .value("Date", p.date), y: .value("Amount", p.value), series: .value("Line", l.id)).foregroundStyle(l.color).lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
            } }
            if let at, let x = Day.date(at.date) {
                RuleMark(x: .value("Date", x)).foregroundStyle(.secondary.opacity(0.5)).lineStyle(.init(lineWidth: 1))
                ForEach(lines) { l in if let p = l.points.first(where: { $0.date == x }) { PointMark(x: .value("Date", x), y: .value("Amount", p.value)).foregroundStyle(l.color).symbolSize(60) } }
            }
        }
        .scrubbing($picked)
        .moneyAxis()
        .frame(height: 230)
        .accessibilityLabel("\(s.name) reaches \(Money.whole(last.value(basis, real: real))) by the end of \(String(last.year))")
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines) { l in key(label(l.id), l.color) }
            if !goals.isEmpty { key(goals.count > 1 ? "Goals" : "Goal", .secondary, dash: [4, 3]) }
        }.font(.footnote)
    }

    private func key(_ text: String, _ color: Color, dash: [CGFloat] = []) -> some View {
        HStack { Path { $0.move(to: .init(x: 0, y: 1.5)); $0.addLine(to: .init(x: 18, y: 1.5)) }.stroke(color, style: .init(lineWidth: 2.5, dash: dash)).frame(width: 18, height: 3); Text(text) }
    }
}

private struct YearsView: View {
    let d: PlanPage
    let s: PlanPage.Scenario
    @Binding var real: Bool
    var body: some View {
        List {
            Section { Toggle("In today’s money", isOn: $real) }
            ForEach(s.result.rows) { r in
                Section(r.date == d.now.date ? "Today" : "End of \(String(r.year))\(d.age(in: r.year).map { ", age \($0)" } ?? "")") {
                    AmountRow(amount: Money.whole(r.value(.investments, real: real))) { Text("Investments") }
                    AmountRow(amount: Money.whole(r.value(.net, real: real))) { Text("Net worth") }
                }
            }
        }
        .listSectionSpacing(.compact)
        .navigationTitle(s.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
