import Charts
import SwiftUI

extension View {
    /// Sets the date (or the age) under the pointer, and clears it when the pointer leaves.
    func scrubbing<X: Plottable>(_ date: Binding<X?>) -> some View {
        chartOverlay { proxy in
            GeometryReader { g in
                Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                    guard case .active(let at) = phase, let plot = proxy.plotFrame else { date.wrappedValue = nil; return }
                    let f = g[plot]
                    date.wrappedValue = proxy.value(atX: min(max(at.x - f.minX, 0), f.width))
                }
            }
        }
    }
}
