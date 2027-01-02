import SwiftUI

extension Color {
    init(_ light: UInt32, _ dark: UInt32) {
        #if os(macOS)
        self.init(nsColor: NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
        #else
        self.init(uiColor: UIColor { t in
            let v = t.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
        #endif
    }
    // The web app's colors.
    static let c1 = Color(0x257DE0, 0x338CED)
    static let c2 = Color(0xF47230, 0xE76624)
    static let c3 = Color(0x00B894, 0x00A888)
    /// For ring charts, in this order. Neighbors were checked for color blindness, including where the last slice meets the first.
    static let ring = [
        c1, c2, c3, Color(0xF2A600, 0xD28E05), Color(0xEE7FAC, 0xE24D8B), Color(0x6A4CE2, 0x9887EF), Color(0x008A17, 0x0AAC23),
        Color(0x991451, 0x8C4971), Color(0x71CC24, 0x6D6603), Color(0xB030AA, 0xA522D2),
    ]
    static let up = Color(0x006C10, 0x4FCE63)
    static let down = Color(0xB3262A, 0xF08A8A)
}

extension AccountGroup {
    var color: Color {
        switch self {
        case .investments: .c1
        case .property: .c2
        case .cash: .c3
        case .debt: .secondary
        }
    }
}

extension Period.Part {
    var color: Color {
        switch kind {
        case .added: .c3
        case .debt: .c2
        case .market: .c1
        case .unknown: .secondary
        case .tracked, nil: Color(0xD1D1D6, 0x48484A)
        }
    }
}

/// A label with an amount on the right. Stacks when the text is large.
struct AmountRow<Label: View>: View {
    let amount: String
    var color: Color = .primary
    @ViewBuilder let label: Label

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) { label; Spacer(minLength: 12); value }
            VStack(alignment: .leading, spacing: 2) { label; value }
        }
        .accessibilityElement(children: .combine)
    }
    private var value: some View { Text(amount).monospacedDigit().foregroundStyle(color).fixedSize() }
}

struct Meter: View {
    let value: Double
    var body: some View {
        let main = Color.main
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(main.opacity(0.25))
                Capsule().fill(main).frame(width: g.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

struct Hero: View {
    let title: String
    let amount: String
    /// It's one of several figures to pick from, and the one that's picked.
    var isPicked = false
    #if os(macOS)
    private static let big = Font.system(size: 34, weight: .bold)
    #else
    private static let big = Font.system(.largeTitle, weight: .bold)
    #endif
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline).pickedLabel(isPicked)
            Text(amount).font(Self.big).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// The name over a figure. It takes the chosen color while that figure is picked.
    func pickedLabel(_ isPicked: Bool) -> some View {
        fontWeight(isPicked ? .semibold : .regular).foregroundStyle(isPicked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
    }
}
