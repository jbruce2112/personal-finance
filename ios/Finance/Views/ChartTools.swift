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
