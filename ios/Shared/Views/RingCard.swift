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
                SectorMark(angle: .value("Amount", s.cents.dollars), innerRadius: .ratio(Self.hole), angularInset: ring.gap(s))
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
            if let note = ring.belowNote {
                Text(note)
                    .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private func pick(_ key: String?) { picked = Ring.pick(key, from: picked) }

    private func middle(_ cur: Ring.Slice?) -> some View {
        let middle = ring.middle(cur)
        return VStack(spacing: 2) {
            Text(middle.label).font(.footnote).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
            Text(Money.whole(middle.cents)).font(.headline).monospacedDigit().lineLimit(1)
            if let share = middle.share { Text(share).font(.footnote).monospacedDigit().foregroundStyle(.secondary) }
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
