import Charts
import SwiftUI

/// The balance through a year, which changes only on the day of an event.
struct CashChart: View {
    let y: CashPage.Year
    let cushion: Int
    /// The same year at today's stock price, behind the one shown.
    var ghost: CashPage.Year? = nil
    @Binding var picked: Date?
    var height: CGFloat = 210
    /// How many months apart the names under it are.
    var every = 2

    private struct Point: Identifiable { let id: Int; let date: Date; let value: Double }
    private func points(_ y: CashPage.Year) -> [Point] { y.balances.enumerated().map { Point(id: $0.offset, date: $0.element.date, value: $0.element.cents.dollars) } }

    var body: some View {
        let points = points(y), low = y.lowest, main = Color.main
        let first = Day.date("\(y.year)-01-01")!, last = Day.date("\(y.year)-12-31")!
        Chart {
            if cushion > 0 { RuleMark(y: .value("Cushion", cushion.dollars)).foregroundStyle(Color.secondary).lineStyle(.init(lineWidth: 1.5, dash: [5, 4])) }
            if let ghost {
                ForEach(self.points(ghost)) { p in LineMark(x: .value("Date", p.date), y: .value("Balance", p.value), series: .value("Line", "Today’s price")).interpolationMethod(.stepEnd).foregroundStyle(Color.secondary.opacity(0.5)).lineStyle(.init(lineWidth: 2)) }
            }
            ForEach(points) { p in
                // From zero, because areas for two events on one day would otherwise stand on each other.
                AreaMark(x: .value("Date", p.date), yStart: .value("Zero", 0), yEnd: .value("Balance", p.value)).interpolationMethod(.stepEnd)
                    .foregroundStyle(.linearGradient(colors: [main.opacity(0.32), main.opacity(0.02)], startPoint: .top, endPoint: .bottom))
            }
            ForEach(points) { p in LineMark(x: .value("Date", p.date), y: .value("Balance", p.value), series: .value("Line", "Balance")).interpolationMethod(.stepEnd).foregroundStyle(main).lineStyle(.init(lineWidth: 2)) }
            if let x = Day.date(low.date) { PointMark(x: .value("Date", x), y: .value("Balance", low.cents.dollars)).foregroundStyle(Color.c2).symbolSize(80) }
            if let picked { RuleMark(x: .value("Date", picked)).foregroundStyle(.secondary.opacity(0.5)).lineStyle(.init(lineWidth: 1)) }
        }
        .chartXScale(domain: first...last)
        .chartXAxis { AxisMarks(values: .stride(by: .month, count: every)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.month(.abbreviated)) } }
        .scrubbing($picked)
        .moneyAxis(alwaysShown: true)
        .frame(height: height)
        .accessibilityLabel(y.spoken)
    }
}

/// A sentence under the chart, with its sign.
struct CashNoteLabel: View {
    let note: CashPage.Note
    init(_ note: CashPage.Note) { self.note = note }
    var body: some View {
        let image = note.kind == .bad ? "exclamationmark.triangle.fill" : note.kind == .good ? "checkmark.circle.fill" : "flag.fill"
        let color: Color = note.kind == .bad ? .down : note.kind == .good ? .up : .main
        Label { Text(note.text) } icon: { Image(systemName: image).foregroundStyle(color) }.font(.subheadline)
    }
}

/// What kind of event a row is. Rows without an icon keep its space, so the names line up.
struct CashIcon: View {
    let r: CashPage.Row
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let spend = Look.shared.color.spend
        Image(systemName: r.symbol ?? "minus").font(.system(size: 12, weight: .semibold))
            .foregroundStyle(r.isOut ? spend.tint : r.isIn ? Color.up : .secondary)
            .frame(width: 28, height: 28)
            .background { Circle().fill(r.isOut ? spend.main.opacity(scheme == .dark ? 0.18 : 0.08) : r.isIn ? Color.realBalance : Color.secondary.opacity(0.12)) }
            .opacity(r.symbol == nil ? 0 : 1)
            .accessibilityHidden(true)
    }
}

extension Color {
    /// The web app's soft green, behind a real balance and the money in icon.
    static let realBalance = Color(0xE9F7EC, 0x14301A)
}
