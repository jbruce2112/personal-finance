import Charts
import SwiftUI

struct OverviewView: View {
    @Environment(Session.self) private var session
    @AppStorage("range") private var range = "1y"
    @State private var measure = Overview.Measure.net
    static let ranges = [("1m", "1M"), ("6m", "6M"), ("ytd", "YTD"), ("1y", "1Y"), ("5y", "5Y"), ("all", "All")]

    var body: some View {
        Loaded<Overview, _>(path: "/overview?range=\(range)") { o in
            if o.backupFailed == true {
                Section {
                    Label { Text("The last automatic backup didn’t work.") } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.down) }.font(.subheadline)
                    if let server = session.client?.server, let url = URL(string: "/#/settings", relativeTo: server) { Link("See backups in the web app", destination: url.absoluteURL) }
                }
            }
            if o.accounts.isEmpty {
                Section { Text("Nothing here yet. Import a file or add an account in the web app, and it will show up here.").foregroundStyle(.secondary) }
            } else {
                if let due = o.dueCount {
                    Section { NavigationLink { CheckinView() } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Update balances").fontWeight(due > 0 ? .semibold : .regular)
                                Text(due == 0 ? "Everything is up to date" : "\(due) account\(due == 1 ? " needs" : "s need") an update").font(.footnote).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: due == 0 ? "checkmark.circle" : "square.and.pencil") }
                    } }
                }
                Section { NetWorthCard(o: o, range: $range, measure: $measure) }.listRowSeparator(.hidden)
                if let why = o.why {
                    Section("Why \(measure == .net ? "it" : "net worth") changed in \(why.name)") {
                        ForEach(why.parts) { PartRow(part: $0) }
                        NavigationLink("See every month") { ChangesView() }
                    }
                }
                if !o.goals.isEmpty {
                    Section("Goals") { ForEach(o.goals) { g in
                        VStack(alignment: .leading, spacing: 6) {
                            AmountRow(amount: percent(Double(g.current) / Double(g.cents))) { Text(g.name).fontWeight(.medium) }
                            Meter(value: Double(g.current) / Double(g.cents))
                            Text("\(Money.whole(g.current)) of \(Money.whole(g.cents)) in \(g.basis.label.lowercased())").font(.footnote).foregroundStyle(.secondary)
                        }
                    } }
                }
                ForEach(AccountGroup.allCases) { g in
                    let list = o.accounts(in: g)
                    if !list.isEmpty {
                        Section {
                            ForEach(list) { a in NavigationLink(value: a) { AccountRow(a: a) } }
                        } header: {
                            HStack { Circle().fill(g.color).frame(width: 9, height: 9).accessibilityHidden(true); Text(g.label); Spacer(); Text(Money.whole(o.total(g))).monospacedDigit() }
                        }
                    }
                }
                let closed = o.closedAccounts
                if !closed.isEmpty { Section { DisclosureGroup("Closed accounts") { ForEach(closed) { a in NavigationLink(value: a) { AccountRow(a: a) } } } } }
            }
        }
        .navigationTitle("Overview")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { NavigationLink { SettingsView() } label: { Label("Settings", systemImage: "gearshape") } }
        }
        .navigationDestination(for: Account.self) { AccountView(account: $0) }
    }
}

private struct AccountRow: View {
    let a: Account
    var body: some View {
        AmountRow(amount: Money.whole(a.shown)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(a.name)
                Text(a.asOf == nil ? "\(a.kindLabel) · no balance yet" : a.isStale() ? "Needs an update · \(Day.label(a.asOf))" : "\(a.kindLabel) · \(Day.label(a.asOf))")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

/// How much the figure in the chart changed over the chosen range.
private struct ChangeLine: View {
    let measure: Overview.Measure
    let change: Overview.Change
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 2) {
                line.font(.subheadline).monospacedDigit().accessibilityLabel(spoken)
                if !change.added.isEmpty {
                    Button { isOpen.toggle() } label: { Image(systemName: "info.circle").foregroundStyle(.secondary).frame(width: 44, height: 32).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("New accounts in this change")
                        .accessibilityValue(isOpen ? "Shown" : "Hidden")
                }
            }
            if isOpen && !change.added.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Includes \(change.added.count == 1 ? "an account" : "\(change.added.count) accounts") with no balance before then:")
                    ForEach(Array(change.added.enumerated()), id: \.offset) { _, a in AmountRow(amount: Money.signed(a.cents), color: .secondary) { Text(a.name) } }
                }
                .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var name: String { measure == .net ? "" : "\(measure.label) " }
    private var line: Text {
        let when = Text(change.when).foregroundStyle(.secondary)
        guard let amount = change.amount else { return Text("\(name)\(measure == .net ? "No" : "no") change \(when)") }
        // Owing less is the good direction.
        let good = (change.cents < 0) == (measure == .debts)
        return Text("\(name)\(Text(amount).fontWeight(.semibold).foregroundStyle(good ? Color.up : .down)) \(when)")
    }
    private var spoken: String {
        guard let amount = change.amount else { return "\(name)no change \(change.when)" }
        return "\(name)\(change.cents < 0 ? "down" : "up")\(amount.dropFirst()) \(change.when)"
    }
}

private struct NetWorthCard: View {
    let o: Overview
    @Binding var range: String
    @Binding var measure: Overview.Measure
    @State private var picked: Date?

    private var points: [(date: Date, point: Overview.Point)] { o.points(measure).compactMap { p in Day.date(p.date).map { ($0, p) } } }
    private var current: Overview.Point? {
        guard let picked else { return nil }
        return points.min { abs($0.date.timeIntervalSince(picked)) < abs($1.date.timeIntervalSince(picked)) }?.point
    }

    var body: some View {
        let at = current
        VStack(alignment: .leading, spacing: 10) {
            pick(.net) { Hero(title: at.map { "Net worth on \(Day.label($0.date))" } ?? "Net worth", amount: Money.whole(at?.net ?? o.net)) }
            // It compares with today, so it steps aside while another day is picked.
            if let c = o.change(measure) { ChangeLine(measure: measure, change: c).opacity(at == nil ? 1 : 0).accessibilityHidden(at != nil) }
            HStack(spacing: 24) {
                pick(.assets) { stat(.assets, at) }
                pick(.debts) { stat(.debts, at) }
            }
        }
        chart
        Picker("Time range", selection: $range) { ForEach(OverviewView.ranges, id: \.0) { Text($0.1).tag($0.0) } }.pickerStyle(.segmented)
    }

    private func stat(_ m: Overview.Measure, _ at: Overview.Point?) -> some View {
        VStack(alignment: .leading) { Text(m.label).font(.footnote).foregroundStyle(.secondary); Text(Money.whole(at?.amount(m) ?? o.amount(m))).fontWeight(.semibold).monospacedDigit() }
            .accessibilityElement(children: .combine)
    }

    /// A figure that puts itself in the chart. The one that's there is underlined.
    private func pick<Label: View>(_ m: Overview.Measure, @ViewBuilder label: () -> Label) -> some View {
        let main = Color.main
        return Button { picked = nil; measure = m } label: {
            label().padding(.vertical, 4).contentShape(Rectangle())
                .overlay(alignment: .bottom) { Capsule().fill(measure == m ? main : .clear).frame(height: 2) }
        }
        // Without a style of its own, a tap anywhere in the row would press all three.
        .buttonStyle(.plain)
        .accessibilityAddTraits(measure == m ? .isSelected : [])
        .accessibilityHint("Shows \(m.label.lowercased()) in the chart")
    }

    @ViewBuilder private var chart: some View {
        let main = Color.main
        if points.isEmpty {
            Text("Nothing to show for \(measure.label.lowercased()) yet.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 24)
        } else if points.count < 2 {
            Text("One day of data in this range so far.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 24)
        } else {
            Chart {
                ForEach(points, id: \.point.id) { p in
                    AreaMark(x: .value("Date", p.date), y: .value(measure.label, p.point.amount(measure).dollars)).foregroundStyle(main.opacity(0.1))
                    LineMark(x: .value("Date", p.date), y: .value(measure.label, p.point.amount(measure).dollars)).foregroundStyle(main).lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                if let c = current, let d = Day.date(c.date) {
                    RuleMark(x: .value("Date", d)).foregroundStyle(.secondary.opacity(0.5)).lineStyle(.init(lineWidth: 1))
                    PointMark(x: .value("Date", d), y: .value(measure.label, c.amount(measure).dollars)).foregroundStyle(main).symbolSize(70)
                }
            }
            .scrubbing($picked)
            .chartXScale(domain: points.first!.date...points.last!.date)
            .moneyAxis()
            .frame(height: 210)
            .accessibilityLabel("\(measure.label) from \(Day.label(points.first?.point.date)) to \(Day.label(points.last?.point.date)), now \(Money.whole(o.amount(measure)))")
        }
    }
}
