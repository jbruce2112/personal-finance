import Charts
import SwiftUI

extension Int {
    /// Charts plot dollars, because VoiceOver reads the plotted numbers out.
    var dollars: Double { Double(self) / 100 }
}

extension View {
    func moneyAxis() -> some View {
        chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                AxisGridLine()
                AxisValueLabel { if let d = v.as(Double.self) { Text(Money.compact(d * 100)) } }
            }
        }
    }

    /// Sets the date under a finger that moves sideways. Swipes up and down are left to the page, so it still scrolls.
    func scrubbing(_ date: Binding<Date?>) -> some View {
        chartOverlay { proxy in
            GeometryReader { g in
                Color.clear.contentShape(Rectangle()).gesture(SidewaysDrag { x in
                    guard let x, let plot = proxy.plotFrame else { date.wrappedValue = nil; return }
                    let f = g[plot]
                    date.wrappedValue = proxy.value(atX: min(max(x - f.minX, 0), f.width))
                })
            }
        }
    }
}

struct RangePicker: View {
    @Binding var range: String
    private static let ranges = [("1m", "1M"), ("6m", "6M"), ("ytd", "YTD"), ("1y", "1Y"), ("5y", "5Y"), ("all", "All")]
    var body: some View {
        Picker("Time range", selection: $range) { ForEach(Self.ranges, id: \.0) { Text($0.1).tag($0.0) } }.pickerStyle(.segmented)
    }
}

/// An amount in cents over time. It takes at least two days, oldest first.
struct TimeChart: View {
    let points: [DayAmount]
    let label: String
    @Binding var picked: Date?

    var body: some View {
        let main = Color.main
        Chart {
            ForEach(points, id: \.date) { p in
                AreaMark(x: .value("Date", p.date), y: .value(label, p.cents.dollars)).foregroundStyle(main.opacity(0.1))
                LineMark(x: .value("Date", p.date), y: .value(label, p.cents.dollars)).foregroundStyle(main).lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            if let picked, let p = points.nearest(picked) {
                RuleMark(x: .value("Date", p.date)).foregroundStyle(.secondary.opacity(0.5)).lineStyle(.init(lineWidth: 1))
                PointMark(x: .value("Date", p.date), y: .value(label, p.cents.dollars)).foregroundStyle(main).symbolSize(70)
            }
        }
        .scrubbing($picked)
        .chartXScale(domain: points.first!.date...points.last!.date)
        .moneyAxis()
        .frame(height: 210)
        .accessibilityLabel("\(label) from \(day(points.first!.date)) to \(day(points.last!.date)), now \(Money.whole(points.last!.cents))")
    }

    private func day(_ d: Date) -> String { Day.label(Day.iso(d)) }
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

    private var start: String { name.map { "\($0) " } ?? "" }
    private var line: Text {
        let when = Text(change.when).foregroundStyle(.secondary)
        guard let amount = change.amount else { return Text("\(start)\(name == nil ? "No" : "no") change \(when)") }
        let good = (change.cents < 0) == owed
        return Text("\(start)\(Text(amount).fontWeight(.semibold).foregroundStyle(good ? Color.up : .down)) \(when)")
    }
    private var spoken: String {
        guard let amount = change.amount else { return "\(start)no change \(change.when)" }
        return "\(start)\(change.cents < 0 ? "down" : "up")\(amount.dropFirst()) \(change.when)"
    }
}

private struct SidewaysDrag: UIGestureRecognizerRepresentable {
    /// The finger's position, or nil once it's lifted.
    let onMove: (CGFloat?) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let v = (g as? UIPanGestureRecognizer)?.velocity(in: g.view) else { return false }
            return abs(v.x) > abs(v.y)
        }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.maximumNumberOfTouches = 1
        g.delegate = context.coordinator
        return g
    }
    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        onMove(g.state == .began || g.state == .changed ? context.converter.localLocation.x : nil)
    }
}
