import Charts
import SwiftUI

struct PaceChart: View {
    let t: RetirementPage.Track
    var height: CGFloat = 200
    @State private var at: Date?

    var body: some View {
        let lines = t.lines, now = lines[1].points.last, above = t.todayIsAbove, main = Color.main
        Chart {
            ForEach(lines) { l in ForEach(l.points, id: \.date) { p in
                LineMark(x: .value("Date", p.date), y: .value("Amount", p.cents.dollars), series: .value("Line", l.id)).foregroundStyle(l.isExpected ? Color.secondary : main).lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
            } }
            if let now {
                PointMark(x: .value("Date", now.date), y: .value("Amount", now.cents.dollars)).foregroundStyle(main).symbolSize(70)
                    .annotation(position: above ? .top : .bottom, spacing: 4) { Text("Today").font(.caption2).foregroundStyle(.secondary) }
            }
            if let at, let r = t.reading(at) { ReadingMark(x: .value("Date", r.date), lines: r.lines) }
        }
        .pointing($at)
        .moneyAxis()
        .frame(height: height)
        .accessibilityLabel(t.spoken)
        .accessibilityHidden(Privacy.shared.isHidden)
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines) { l in HStack { Capsule().fill(l.isExpected ? Color.secondary : main).frame(width: 18, height: 3); Text(l.id) } }
        }.font(.footnote)
    }
}

struct RetirementChart: View {
    let r: RetirementPage.Result
    let rate: String
    var height: CGFloat = 230
    @State private var at: Double?

    var body: some View {
        let main = Color.main
        Chart {
            RuleMark(y: .value("Goal", r.need.goal.dollars)).foregroundStyle(Color.secondary).lineStyle(.init(lineWidth: 1.5, dash: [5, 4]))
                .annotation(position: .top, alignment: .leading, spacing: 2) { Text("Goal").font(.caption2).foregroundStyle(.secondary) }
            ForEach(r.shown) { p in
                LineMark(x: .value("Age", p.age), y: .value("Amount", p.cents.dollars)).foregroundStyle(main).lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            if let at, let p = r.reading(at) { ReadingMark(x: .value("Age", p.age), lines: ["Age \(p.age), \(p.date.prefix(4))", Money.whole(p.cents)]) }
        }
        .pointing($at)
        .chartXScale(domain: r.ages)
        .chartXAxisLabel("Age")
        .moneyAxis()
        .frame(height: height)
        .accessibilityLabel(r.spoken(rate: rate))
        .accessibilityHidden(Privacy.shared.isHidden)
    }
}

/// A line where the pointer is, with what the chart says there.
struct ReadingMark<X: Plottable>: ChartContent {
    let x: PlottableValue<X>
    let lines: [String]
    var body: some ChartContent {
        RuleMark(x: x).foregroundStyle(.secondary.opacity(0.5)).lineStyle(.init(lineWidth: 1))
            .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                VStack(alignment: .leading, spacing: 1) { ForEach(lines, id: \.self) { Text($0) } }
                    .font(.caption).monospacedDigit().padding(6).background(.background.opacity(0.92), in: .rect(cornerRadius: 6)).overlay { RoundedRectangle(cornerRadius: 6).stroke(.quaternary) }
            }
    }
}

extension View {
    /// Reads the chart where the pointer is. There's no pointer on the iPhone.
    @ViewBuilder func pointing<X: Plottable>(_ x: Binding<X?>) -> some View {
        #if os(macOS)
        scrubbing(x)
        #else
        self
        #endif
    }
}
