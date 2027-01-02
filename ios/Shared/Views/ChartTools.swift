import Charts
import SwiftUI

extension Int {
    /// Charts plot dollars, because VoiceOver reads the plotted numbers out.
    var dollars: Double { Double(self) / 100 }
}

extension View {
    /// The cash plan's axis is always shown.
    func moneyAxis(alwaysShown: Bool = false) -> some View {
        // Read here, not only inside the axis, so the labels redraw when it changes.
        let hidden = !alwaysShown && Privacy.shared.isHidden
        return chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                AxisGridLine()
                AxisValueLabel { if let d = v.as(Double.self) { Text(hidden ? Money.compact(d * 100) : PlanMoney.compact(d * 100)) } }
            }
        }
    }
}

struct RangePicker: View {
    @Binding var range: String
    var body: some View {
        Picker("Time range", selection: $range) { ForEach(Overview.ranges, id: \.0) { Text($0.1).tag($0.0) } }.pickerStyle(.segmented)
    }
}

/// An amount in cents over time. It takes at least two days, oldest first.
struct TimeChart: View {
    let points: [DayAmount]
    let label: String
    @Binding var picked: Date?
    var height: CGFloat = 210

    var body: some View {
        let main = Color.main
        Chart {
            ForEach(points, id: \.date) { p in
                AreaMark(x: .value("Date", p.date), y: .value(label, p.cents.dollars)).foregroundStyle(main.opacity(0.1))
                LineMark(x: .value("Date", p.date), y: .value(label, p.cents.dollars)).foregroundStyle(main).lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            if let picked, let p = points.nearest(picked) {
                RuleMark(x: .value("Date", p.date)).foregroundStyle(.secondary.opacity(0.5)).lineStyle(.init(lineWidth: 1))
                    #if os(macOS)
                    // The pointer doesn't cover the figure, as a finger would, so it's said where the pointer is too.
                    .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        VStack(alignment: .leading) {
                            Text(Day.label(Day.iso(p.date))).foregroundStyle(.secondary)
                            Text(Money.whole(p.cents)).fontWeight(.semibold).monospacedDigit()
                        }
                        .font(.caption).padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    }
                    #endif
                PointMark(x: .value("Date", p.date), y: .value(label, p.cents.dollars)).foregroundStyle(main).symbolSize(70)
            }
        }
        .scrubbing($picked)
        .chartXScale(domain: points.first!.date...points.last!.date)
        .moneyAxis()
        .frame(height: height)
        .accessibilityLabel(points.spoken(label))
        // VoiceOver reads the plotted numbers out.
        .accessibilityHidden(Privacy.shared.isHidden)
    }
}

/// How much the figure in the chart changed over the chosen range.
struct ChangeLine: View {
    /// What changed, when it isn't the figure right above.
    var name: String? = nil
    /// Owing less is the good direction.
    let owed: Bool
    let change: Overview.Change
    @State private var isOpen = false

    var body: some View {
        let words = change.words(name: name, owed: owed)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 2) {
                // Always as tall as it needs, or it's cut to one line while the list is open and the "i" jumps.
                line(words).font(.subheadline).monospacedDigit().fixedSize(horizontal: false, vertical: true).accessibilityLabel(words.spoken)
                if !change.added.isEmpty {
                    Button { withAnimation { isOpen.toggle() } } label: { Image(systemName: "info.circle").foregroundStyle(.secondary).frame(width: 44, height: 32).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("New accounts in this change")
                        .accessibilityValue(Overview.Change.listState(isOpen: isOpen))
                }
            }
            if isOpen && !change.added.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(change.addedNote)
                    ForEach(Array(change.added.enumerated()), id: \.offset) { _, a in AmountRow(amount: Money.signed(a.cents), color: .secondary) { Text(a.name) } }
                }
                .font(.footnote).foregroundStyle(.secondary)
                .transition(.opacity)
            }
        }
    }

    private func line(_ words: Overview.Change.Words) -> Text {
        let when = Text(change.unbrokenWhen).foregroundStyle(.secondary)
        guard let amount = words.amount else { return Text("\(words.lead)\(when)") }
        return Text("\(words.lead)\(Text(amount).fontWeight(.semibold).foregroundStyle(words.isGood ? Color.up : .down)) \(when)")
    }
}
