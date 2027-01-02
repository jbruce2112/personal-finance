import SwiftUI

/// What moved net worth, by month or year.
struct ChangesPage: View {
    let go: (DeskPage) -> Void
    @State private var paging = ChangesPaging()
    /// The last choice that could be shown.
    @State private var shownPaging = ChangesPaging()
    @State private var asTable = false
    @State private var showHow = false

    var body: some View {
        MacPage<Changes, _>(path: paging.path, onSettled: { [paging] ok in
            if ok { shownPaging = paging } else { self.paging = shownPaging }
        }) { c in
            if let p = c.shown(paging.picked) {
                HStack {
                    Picker("Group by", selection: $paging.by) { Text("By month").tag("month"); Text("By year").tag("year") }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer()
                    if c.hasChart { Button(asTable ? "Show chart" : "Show as table") { asTable.toggle() }.buttonStyle(.link) }
                    if paging.showsButtons(c) {
                        Button("Earlier") { paging.earlier(than: c) }.disabled(!c.earlier)
                        Button("Later") { paging.later() }.disabled(!paging.canGoLater)
                    }
                }
                if !c.hasChart { Text("Nothing changed in this time beyond the first balance of each account.").foregroundStyle(.secondary).padding(.vertical, 24) }
                else if asTable { Rows(columns: columns(c), rows: c.periods.reversed(), onPick: { paging.picked = $0.id }) }
                else { ChangesChart(periods: c.periods, on: p.id, picked: $paging.picked, height: 260) }
                HStack {
                    Picker(paging.pickerTitle, selection: .init(get: { p.id }, set: { paging.picked = $0 })) { ForEach(c.periods.reversed()) { Text($0.name).tag($0.id) } }.fixedSize()
                    Spacer()
                    Text(p.title(today: Day.iso(.now))).font(.title3.weight(.semibold))
                    Text(Money.signed(p.cents)).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(p.cents < 0 ? Color.down : p.cents > 0 ? .up : .primary)
                }
                if p.parts.isEmpty { Text("Nothing changed. No balances or prices were entered.").foregroundStyle(.secondary) }
                ForEach(p.parts) { PartCard(part: $0, from: p.from, go: go).id(p.id + $0.id) }
                Fold(title: "How this is worked out", isOpen: $showHow) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("A change counts on the day it was entered. If you update an account in March after two months, all of it counts in March.")
                        Text("Shares you add count as money added, at that day’s price. That includes reinvested dividends and what an employer puts in, because a list of holdings doesn’t say where shares came from.")
                        Text("Interest and fees in a bank account count as money added or spent.")
                        Text("Moving money between your accounts cancels out once both are updated.")
                    }
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ContentUnavailableView("There are no balances yet", systemImage: "chart.bar", description: Text("Add an account on the overview first."))
            }
        }
    }

    /// The chart's figures.
    private func columns(_ c: Changes) -> [Column<Period>] {
        [Column<Period>(paging.pickerTitle, key: { .text($0.id) }) { Text($0.name) }]
            + c.periods.legend.map { l in
                let amount = { (p: Period) in p.charted.first { $0.series == l.series }?.cents ?? 0 }
                return Column<Period>(l.series, width: 120, isNumber: true, key: { .number(Double(amount($0))) }) { Text(Money.signed(amount($0))).monospacedDigit() }
            }
            + [Column<Period>("Total", width: 120, isNumber: true, key: { .number(Double($0.moved)) }) { Text(Money.signed($0.moved)).fontWeight(.semibold).monospacedDigit() }]
    }
}

private struct PartCard: View {
    let part: Period.Part
    let from: String
    let go: (DeskPage) -> Void
    @State private var all = false

    var body: some View {
        Card {
            AmountRow(amount: Money.signed(part.cents)) {
                HStack(spacing: 8) { RoundedRectangle(cornerRadius: 3).fill(part.color).frame(width: 10, height: 10).accessibilityHidden(true); Text(part.label) }
            }
            .font(.headline)
            Text(part.meaning).foregroundStyle(.secondary)
            ForEach(Array(part.items.prefix(all ? .max : 6).enumerated()), id: \.offset) { _, x in
                AmountRow(amount: Money.signed(x.cents)) {
                    HStack(spacing: 6) {
                        if let id = x.account { Button(x.label) { go(.account(id)) }.buttonStyle(.link) } else { Text(x.label) }
                        if let note = x.note(from: from) { Text(note).foregroundStyle(.secondary) }
                    }
                }
            }
            if part.items.count > 6 { Button(all ? "Show fewer" : "\(part.items.count - 6) more") { all.toggle() }.buttonStyle(.link) }
        }
    }
}
