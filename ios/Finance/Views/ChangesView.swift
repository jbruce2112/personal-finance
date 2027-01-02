import Charts
import SwiftUI

extension Period.Part {
    var color: Color {
        switch kind {
        case .added: .c3
        case .debt: .c2
        case .market: .c1
        case .unknown: .secondary
        case .tracked, nil: Color(.systemGray4)
        }
    }
}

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

/// Gains stack up from zero and losses down. A dot marks what's left of the two. Tapping a bar shows its details.
private struct ChangesChart: View {
    let periods: [Period]
    let on: String
    @Binding var picked: String?

    var body: some View {
        let parts = periods.legend
        VStack(alignment: .leading, spacing: 8) {
            Chart {
                ForEach(periods) { p in
                    ForEach(p.charted) { part in
                        BarMark(x: .value("Period", p.id), y: .value(part.series, part.cents.dollars), width: .ratio(0.62))
                            .foregroundStyle(part.color)
                            .opacity(p.id == on ? 1 : 0.55)
                    }
                    if !p.charted.isEmpty {
                        PointMark(x: .value("Period", p.id), y: .value("All of it together", p.moved.dollars)).foregroundStyle(Color.primary).symbolSize(30)
                    }
                }
                RuleMark(y: .value("Zero", 0)).foregroundStyle(.secondary.opacity(0.5)).lineStyle(.init(lineWidth: 1))
            }
            .chartXScale(domain: periods.map(\.id))
            .chartXAxis {
                AxisMarks { v in
                    if let id = v.as(String.self), periods.namesAxis(at: v.index) { AxisValueLabel { Text(Period.short(id)) } }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { g in
                    Color.clear.contentShape(Rectangle()).onTapGesture { at in
                        guard let plot = proxy.plotFrame, let id = proxy.value(atX: at.x - g[plot].minX, as: String.self) else { return }
                        picked = id
                    }
                }
            }
            .moneyAxis()
            .frame(height: 210)
            .accessibilityHidden(Privacy.shared.isHidden)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { legend(parts) }
                VStack(alignment: .leading, spacing: 4) { legend(parts) }
            }
            .font(.caption)
        }
    }

    @ViewBuilder private func legend(_ parts: [Period.Part]) -> some View {
        ForEach(parts, id: \.series) { part in
            HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(part.color).frame(width: 10, height: 10); Text(part.series) }
        }
        HStack(spacing: 5) { Circle().fill(Color.primary).frame(width: 7, height: 7); Text("All of it together") }
    }
}
