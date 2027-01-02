import SwiftUI

/// One part of a change, as a line with its amount.
struct PartRow: View {
    let part: Period.Part
    var body: some View {
        AmountRow(amount: Money.signed(part.cents)) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 3).fill(part.color).frame(width: 10, height: 10).accessibilityHidden(true)
                Text(part.label)
            }
        }
    }
}

struct ChangesView: View {
    @State private var paging = ChangesPaging()
    /// The last choice that could be shown.
    @State private var shownPaging = ChangesPaging()

    var body: some View {
        Loaded<Changes, _>(path: paging.path) { c in
            if let p = c.shown(paging.picked) {
                Section {
                    Picker("Group by", selection: $paging.by) { Text("By month").tag("month"); Text("By year").tag("year") }.pickerStyle(.segmented)
                    if c.hasChart { ChangesChart(periods: c.periods, on: p.id, picked: $paging.picked) }
                    else { Text("Nothing changed in this time beyond the first balance of each account.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 24) }
                    if paging.showsButtons(c) {
                        HStack {
                            Button("Earlier") { paging.earlier(than: c) }.disabled(!c.earlier)
                            Spacer()
                            Button("Later") { paging.later() }.disabled(!paging.canGoLater)
                        }
                        // Two buttons in one row of a list would otherwise both answer a tap anywhere in it.
                        .buttonStyle(.borderless)
                    }
                }
                .listRowSeparator(.hidden)
                Section {
                    Picker(paging.pickerTitle, selection: .init(get: { p.id }, set: { paging.picked = $0 })) { ForEach(c.periods.reversed()) { Text($0.name).tag($0.id) } }
                    AmountRow(amount: Money.signed(p.cents), color: p.cents < 0 ? .down : p.cents > 0 ? .up : .primary) { Text(p.title(today: Day.iso(.now))).fontWeight(.semibold) }
                    if p.parts.isEmpty { Text("Nothing changed. No balances or prices were entered.").foregroundStyle(.secondary) }
                }
                ForEach(p.parts) { part in
                    Section {
                        PartRow(part: part).fontWeight(.medium)
                        ForEach(Array(part.items.enumerated()), id: \.offset) { _, item in
                            AmountRow(amount: Money.signed(item.cents)) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.label)
                                    if let note = item.note(from: p.from) { Text(note).font(.footnote).foregroundStyle(.secondary) }
                                }
                            }
                        }
                    } footer: { Text(part.meaning) }
                }
                Section { } footer: { Text("A change counts on the day it was entered. Shares you add count as money added, including reinvested dividends and what an employer puts in.") }
            } else {
                Section { Text("There are no balances yet.").foregroundStyle(.secondary) }
            }
        } onSettled: { [paging] ok in
            if ok { shownPaging = paging } else { self.paging = shownPaging }
        }
        .navigationTitle("Why it changed")
        .navigationBarTitleDisplayMode(.inline)
        .hideAmountsButton()
    }
}
