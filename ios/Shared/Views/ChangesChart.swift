import Charts
import SwiftUI

/// Gains stack up from zero and losses down. A dot marks what's left of the two. Picking a bar shows its details.
struct ChangesChart: View {
    let periods: [Period]
    let on: String
    @Binding var picked: String?
    var height: CGFloat = 210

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
            .frame(height: height)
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
