import SwiftUI

struct OverviewPage: View {
    /// Goes to another page.
    let go: (DeskPage) -> Void
    @Environment(Session.self) private var session
    @Environment(Desk.self) private var desk
    @AppStorage("range") private var range = "1y"
    /// The last range that could be shown.
    @State private var shownRange: String?
    @State private var measure = Overview.Measure.net

    var body: some View {
        MacPage<Overview, _>(path: Overview.path(range: range), onSettled: { [range] ok in
            if ok { shownRange = range } else if let shownRange { self.range = shownRange }
        }) { o in
            if o.backupFailed == true {
                Banner(symbol: "exclamationmark.triangle.fill") {
                    Text("The last automatic backup didn’t work.")
                    SettingsLink { Text("See backups") }.buttonStyle(.link)
                }
            }
            if o.accounts.isEmpty {
                ContentUnavailableView {
                    Label("See your net worth", systemImage: "chart.line.uptrend.xyaxis")
                } description: {
                    Text("Import a file from your bank or brokerage, or add an account and type its balance.")
                } actions: {
                    Button("Import a File") { go(.importFiles) }.buttonStyle(.borderedProminent)
                    Button("Add an Account…") { desk.isAddingAccount = true }
                }
            } else {
                if let nudge = o.dueNudge {
                    Banner(symbol: "square.and.pencil") {
                        Text("\(Text("Time to update balances.").fontWeight(.semibold)) \(nudge)").frame(maxWidth: .infinity, alignment: .leading)
                        Button("Update balances") { go(.checkin) }.buttonStyle(.borderedProminent)
                    }
                }
                NetWorth(o: o, range: $range, measure: $measure)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 16, alignment: .top)], spacing: 16) {
                    if let why = o.why { WhyCard(title: why.heading(measure), period: why) { go(.changes) } }
                    if !o.owned.isEmpty { OwnedCard(owned: o.owned) }
                    GoalCard(goals: o.goals) { go(.retirement) }
                }
                Accounts(o: o) { go(.account($0.id)) }
            }
        }
    }
}

private struct NetWorth: View {
    let o: Overview
    @Binding var range: String
    @Binding var measure: Overview.Measure
    @State private var picked: Date?
    @State private var asTable = false

    /// Worked out here and not in `body`, which runs again for every move of the pointer over the chart.
    private let points: [(date: Date, point: Overview.Point)]

    init(o: Overview, range: Binding<String>, measure: Binding<Overview.Measure>) {
        self.o = o
        _range = range
        _measure = measure
        points = o.points(measure.wrappedValue).compactMap { p in Day.date(p.date).map { ($0, p) } }
    }

    var body: some View {
        let at = picked.flatMap { d in points.nearest(d, by: { $0.date })?.point }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 28) {
                pick(.net) { Hero(title: Overview.netTitle(at: at), amount: Money.whole(o.amount(.net, at: at)), isPicked: measure == .net) }
                Spacer(minLength: 0)
                pick(.assets) { stat(.assets, at) }
                pick(.debts) { stat(.debts, at) }
                RangePicker(range: $range).labelsHidden().fixedSize()
            }
            // It compares with today, so it steps aside while another day is picked.
            if let c = o.change(measure) { ChangeLine(name: measure.changeName, owed: measure.isOwed, change: c).opacity(at == nil ? 1 : 0).accessibilityHidden(at != nil) }
            if let empty = measure.emptyChart(days: points.count) {
                Text(empty).foregroundStyle(.secondary).padding(.vertical, 24)
            } else {
                if asTable {
                    ScrollView { table }.frame(height: 260)
                } else {
                    TimeChart(points: points.map { DayAmount(date: $0.date, cents: $0.point.amount(measure)) }, label: measure.label, picked: $picked, height: 260)
                }
                Button(asTable ? "Show chart" : "Show as table") { asTable.toggle(); picked = nil }.buttonStyle(.link)
            }
        }
    }

    /// Every day in the chart, newest first, with all three figures.
    private var table: some View {
        let order = [measure] + [Overview.Measure.net, .assets, .debts].filter { $0 != measure }
        let columns = [Column<Overview.Point>("Date", key: { .text($0.date) }) { Text(Day.label($0.date)) }]
            + order.map { m in Column<Overview.Point>(m.label, width: 130, isNumber: true, key: { .number(Double($0.amount(m))) }) { Text(Money.whole($0.amount(m))).monospacedDigit() } }
        return Rows(columns: columns, rows: points.reversed().map(\.point))
    }

    private func stat(_ m: Overview.Measure, _ at: Overview.Point?) -> some View {
        VStack(alignment: .leading) { Text(m.label).pickedLabel(measure == m); Text(Money.whole(o.amount(m, at: at))).font(.title2.weight(.semibold)).monospacedDigit() }
            .accessibilityElement(children: .combine)
    }

    /// A figure that puts itself in the chart. The one that's there is underlined, and its label takes the chosen color.
    private func pick<Label: View>(_ m: Overview.Measure, @ViewBuilder label: () -> Label) -> some View {
        let main = Color.main
        return Button { picked = nil; measure = m } label: {
            label().padding(.bottom, 8).contentShape(Rectangle())
                .overlay(alignment: .bottom) { Capsule().fill(measure == m ? main : .clear).frame(height: 3) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(measure == m ? .isSelected : [])
        .accessibilityHint(m.hint)
        .help(m.hint)
    }
}

private struct WhyCard: View {
    let title: String
    let period: Period
    let seeAll: () -> Void
    var body: some View {
        Card(title: title) {
            ForEach(period.parts) { part in
                AmountRow(amount: Money.signed(part.cents)) {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 3).fill(part.color).frame(width: 10, height: 10).accessibilityHidden(true)
                        Text(part.label)
                    }
                }
            }
            Button("See every month", action: seeAll).buttonStyle(.link)
        }
    }
}

private struct OwnedCard: View {
    let owned: [Overview.Owned]
    var body: some View {
        Card(title: "What you own") {
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(owned) { o in Rectangle().fill(o.group.color).frame(width: max(0, (g.size.width - CGFloat(owned.count - 1) * 2) * o.share)) }
                }
            }
            .frame(height: 10).clipShape(Capsule())
            .accessibilityHidden(true)
            ForEach(owned) { o in
                HStack(spacing: 8) {
                    Circle().fill(o.group.color).frame(width: 9, height: 9).accessibilityHidden(true)
                    Text(o.group.label)
                    Spacer()
                    Text(Money.whole(o.cents)).monospacedDigit()
                    Text(percent(o.share)).monospacedDigit().foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct GoalCard: View {
    let goals: [Overview.Goal]
    let see: () -> Void
    var body: some View {
        Card(title: "Goal") {
            ForEach(goals) { g in
                AmountRow(amount: percent(g.share)) { Text(g.name).fontWeight(.medium) }
                Meter(value: g.share)
                Text(g.fullNote).font(.callout).foregroundStyle(.secondary)
            }
            if goals.isEmpty { Text("Fill in the Retirement page to see how close you are to retiring.").foregroundStyle(.secondary) }
            Button(goals.isEmpty ? "Set a goal" : "See retirement", action: see).buttonStyle(.link)
        }
    }
}

private struct Accounts: View {
    let o: Overview
    let open: (Account) -> Void
    @Environment(Desk.self) private var desk
    @State private var showClosed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text("Accounts").font(.title3.weight(.semibold)).padding(.horizontal, 8); Spacer(); Button("Import Files…") { desk.isChoosingFiles = true }; Button("Add Account…") { desk.isAddingAccount = true } }
            ForEach(AccountGroup.allCases) { g in
                let list = o.accounts(in: g)
                if !list.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Circle().fill(g.color).frame(width: 9, height: 9).accessibilityHidden(true)
                            Text(g.label).font(.headline)
                            Spacer()
                            Text(Money.whole(o.total(g))).font(.headline).monospacedDigit()
                        }
                        .padding(.horizontal, 8)
                        Rows(columns: Self.columns, rows: list, onPick: open)
                    }
                }
            }
            let closed = o.closedAccounts
            if !closed.isEmpty { DisclosureGroup("Closed accounts", isExpanded: $showClosed) { Rows(columns: Self.columns, rows: closed, onPick: open) } }
        }
    }

    private static var columns: [Column<Account>] {
        [
            Column<Account>("Account", key: { .text($0.name) }) { Text($0.name).fontWeight(.medium) },
            Column<Account>("Type", width: 130, key: { .text($0.kindLabel) }) { Text($0.kindLabel).foregroundStyle(.secondary) },
            Column<Account>("As of", width: 100, key: { .text($0.asOf ?? "") }) { Text($0.asOf == nil ? "No balance yet" : Day.label($0.asOf)).foregroundStyle(.secondary) },
            Column<Account>("Status", width: 120, key: { .number($0.isStale() ? 0 : 1) }) { Text($0.isStale() ? "Needs an update" : "").fontWeight(.medium) },
            Column<Account>("Amount", width: 120, isNumber: true, key: { .number(Double($0.shown ?? 0)) }) { Text(Money.whole($0.shown)).monospacedDigit() },
        ]
    }
}
