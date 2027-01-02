import SwiftUI

/// The icons to pick from in Settings.
struct IconGrid: View {
    let chosen: AppIcon
    let pick: (AppIcon) -> Void
    @ScaledMetric private var width = 88.0

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: width), spacing: 12, alignment: .top)], spacing: 16) {
            ForEach(AppIcon.allCases) { icon in
                let on = icon == chosen
                Button { pick(icon) } label: {
                    VStack(spacing: 8) {
                        Image(icon.image).resizable().frame(width: 60, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 13.5, style: .continuous))
                            .padding(4)
                            .overlay { if on { RoundedRectangle(cornerRadius: 17.5, style: .continuous).strokeBorder(Color.main, lineWidth: 2.5) } }
                        Text(icon.label).font(.caption).fontWeight(on ? .semibold : .regular).foregroundStyle(Color.primary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(icon.label)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 8)
    }
}
