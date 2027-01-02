import Charts
import SwiftUI

struct OverviewView: View {
    @Environment(Session.self) private var session
    @AppStorage("range") private var range = "1y"
    /// The last range that could be shown.
    @State private var shownRange: String?
    @State private var measure = Overview.Measure.net

    var body: some View {
        Loaded<Overview, _>(path: Overview.path(range: range)) { o in
            if o.backupFailed == true {
                Section {
                    Label { Text("The last automatic backup didn’t work.") } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.down) }.font(.subheadline)
                    if let url = session.web("/settings") { Link("See backups in the web app", destination: url) }
                }
            }
            if o.accounts.isEmpty {
                Section { Text("Nothing here yet. Import a file or add an account in the web app, and it will show up here.").foregroundStyle(.secondary) }
            } else {
                if o.updateIsDue { UpdateRow(o: o) }
                Section { NetWorthCard(o: o, range: $range, measure: $measure) }.listRowSeparator(.hidden)
                if let why = o.why {
                    Section(why.heading(measure)) {
                        ForEach(why.parts) { PartRow(part: $0) }
                        NavigationLink("See every month") { ChangesView() }
                    }
                }
                if !o.goals.isEmpty {
                    Section("Goals") { ForEach(o.goals) { g in
                        VStack(alignment: .leading, spacing: 6) {
                            AmountRow(amount: percent(g.share)) { Text(g.name).fontWeight(.medium) }
                            Meter(value: g.share)
                            Text(g.note).font(.footnote).foregroundStyle(.secondary)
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
                // With nothing due it waits down here, for entering a balance early.
                if !o.updateIsDue { UpdateRow(o: o) }
            }
        } onSettled: { [range] ok in
            if ok { shownRange = range } else if let shownRange { self.range = shownRange }
        }
        .navigationTitle("Overview")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { HideAmountsButton() }
            ToolbarItem(placement: .topBarTrailing) { NavigationLink { SettingsView() } label: { Label("Settings", systemImage: "gearshape") } }
        }
        .navigationDestination(for: Account.self) { AccountView(account: $0) }
    }
}

/// The way into Update balances. A server too old to have it gets no row.
private struct UpdateRow: View {
    let o: Overview

    var body: some View {
        if let note = o.dueNote {
            Section { NavigationLink { CheckinView() } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Update balances").fontWeight(o.updateIsDue ? .semibold : .regular)
                        Text(note).font(.footnote).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: o.updateIsDue ? "square.and.pencil" : "checkmark.circle") }
            } }
        }
    }
}

private struct AccountRow: View {
    let a: Account
    var body: some View {
        AmountRow(amount: Money.whole(a.shown)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(a.name)
                Text(a.rowNote())
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

private struct NetWorthCard: View {
    let o: Overview
    @Binding var range: String
    @Binding var measure: Overview.Measure
    @State private var picked: Date?

    /// Worked out here and not in `body`, which runs again for every move of a finger over the chart.
    private let points: [(date: Date, point: Overview.Point)]

    init(o: Overview, range: Binding<String>, measure: Binding<Overview.Measure>) {
        self.o = o
        _range = range
        _measure = measure
        points = o.points(measure.wrappedValue).compactMap { p in Day.date(p.date).map { ($0, p) } }
    }

    private var current: Overview.Point? {
        guard let picked else { return nil }
        return points.nearest(picked, by: { $0.date })?.point
    }

    var body: some View {
        let at = current
        VStack(alignment: .leading, spacing: 10) {
            pick(.net) { Hero(title: Overview.netTitle(at: at), amount: Money.whole(o.amount(.net, at: at)), isPicked: measure == .net) }
            // It compares with today, so it steps aside while another day is picked.
            if let c = o.change(measure) { ChangeLine(name: measure.changeName, owed: measure.isOwed, change: c).opacity(at == nil ? 1 : 0).accessibilityHidden(at != nil) }
            HStack(spacing: 24) {
                pick(.assets) { stat(.assets, at) }
                pick(.debts) { stat(.debts, at) }
            }
        }
        chart
        RangePicker(range: $range)
    }

    private func stat(_ m: Overview.Measure, _ at: Overview.Point?) -> some View {
        VStack(alignment: .leading) { Text(m.label).font(.footnote).pickedLabel(measure == m); Text(Money.whole(o.amount(m, at: at))).fontWeight(.semibold).monospacedDigit() }
            .accessibilityElement(children: .combine)
    }

    /// A figure that puts itself in the chart. The one that's there is underlined, and its label takes the chosen color.
    private func pick<Label: View>(_ m: Overview.Measure, @ViewBuilder label: () -> Label) -> some View {
        let main = Color.main
        return Button { picked = nil; measure = m } label: {
            label().padding(.top, 4).padding(.bottom, 8).contentShape(Rectangle())
                .overlay(alignment: .bottom) { Capsule().fill(measure == m ? main : .clear).frame(height: 3) }
        }
        // Without a style of its own, a tap anywhere in the row would press all three.
        .buttonStyle(.plain)
        .accessibilityAddTraits(measure == m ? .isSelected : [])
        .accessibilityHint(m.hint)
    }

    @ViewBuilder private var chart: some View {
        if let empty = measure.emptyChart(days: points.count) {
            Text(empty).font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 24)
        } else {
            TimeChart(points: points.map { DayAmount(date: $0.date, cents: $0.point.amount(measure)) }, label: measure.label, picked: $picked)
        }
    }
}
