import SwiftUI

/// The eye at the top, which hides amounts for a screenshot.
struct HideAmountsButton: View {
    var body: some View {
        let hidden = Privacy.shared.isHidden
        Button(hidden ? "Show amounts" : "Hide amounts", systemImage: hidden ? "eye.slash" : "eye") { Privacy.shared.isHidden.toggle() }
    }
}

extension View {
    func hideAmountsButton() -> some View { toolbar { ToolbarItem(placement: .topBarTrailing) { HideAmountsButton() } } }
    /// A text box with a figure in it shows dots while amounts are hidden, until you're in it.
    func hiddenFigure(_ text: String, isFocused: Bool) -> some View { modifier(HiddenFigure(isCovered: Privacy.shared.isHidden && !isFocused && !text.isEmpty)) }
}

private struct HiddenFigure: ViewModifier {
    let isCovered: Bool
    // The same modifiers either way, because swapping the box for another would drop the keyboard.
    func body(content: Content) -> some View {
        content
            .foregroundStyle(isCovered ? AnyShapeStyle(Color.clear) : AnyShapeStyle(.foreground))
            .accessibilityValue(Text("Hidden"), isEnabled: isCovered)
            .overlay(alignment: .leading) {
                if isCovered { Text("•••").allowsHitTesting(false).accessibilityHidden(true) }
            }
    }
}
