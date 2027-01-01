import Charts
import SwiftUI

extension Ring.Slice {
    var tone: Color { color.map { Color.ring[$0 - 1] } ?? Color(0x666666, 0x9C9C9C) }
}

/// A ring chart with its names and amounts below. Tapping either one shows that share in the middle.
struct RingCard: View {
    let ring: Ring
    @State private var picked: String?
    private static let size = 208.0, hole = 0.67

    var body: some View {
        let cur = ring.slices.first { $0.key == picked }
        VStack(spacing: 14) {
            Chart(ring.slices) { s in
                // The gap shrinks with the slice, so a tiny one still shows.
                SectorMark(angle: .value("Amount", s.cents.dollars), innerRadius: .ratio(Self.hole), angularInset: ring.slices.count > 1 ? min(1, ring.share(s) * 120) : 0)
                    .foregroundStyle(s.tone)
                    .opacity(cur == nil || cur == s ? 1 : 0.35)
            }
            .chartLegend(.hidden)
            .frame(width: Self.size, height: Self.size)
            .overlay { middle(cur) }
            .contentShape(Rectangle())
            .onTapGesture { p in
                let half = Self.size / 2
                let s = ring.slice(x: p.x - half, y: p.y - half, inner: half * Self.hole, outer: half)
                pick(s?.key)
            }
            // The list below says the same.
            .accessibilityHidden(true)
            VStack(spacing: 0) { ForEach(ring.slices) { s in legend(s, isOn: cur == s) } }
            if !ring.below.isEmpty {
                Text("Leaves out \(ring.below.map { "\($0.label) (\(Money.whole($0.cents)))" }.joined(separator: ", ")), because a share can’t be below zero.")
                    .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    /// Picking the same one again goes back to the total.
    private func pick(_ key: String?) { picked = key == picked ? nil : key }

    private func middle(_ cur: Ring.Slice?) -> some View {
        VStack(spacing: 2) {
            Text(cur?.label ?? "Total").font(.footnote).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
            Text(Money.whole(cur?.cents ?? ring.total)).font(.headline).monospacedDigit().lineLimit(1)
            if let cur { Text(percent(ring.share(cur))).font(.footnote).monospacedDigit().foregroundStyle(.secondary) }
        }
        .minimumScaleFactor(0.5)
        .frame(width: Self.size * Self.hole * 0.8, height: Self.size * Self.hole * 0.7)
    }

    private func legend(_ s: Ring.Slice, isOn: Bool) -> some View {
        Button { pick(s.key) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(s.tone).frame(width: 10, height: 10)
                Text(s.label).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(percent(ring.share(s))).foregroundStyle(.secondary).fixedSize()
                Text(Money.whole(s.cents)).fixedSize()
            }
            .font(.subheadline).monospacedDigit().fontWeight(isOn ? .semibold : .regular)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
