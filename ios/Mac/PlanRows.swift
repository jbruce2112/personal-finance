import AppKit
import SwiftUI

/// A year's events in order. Each can be opened, and dragged to another month by its handle or with the arrow keys.
struct PlanRows: View {
    let d: CashDesk
    let y: CashPage.Year
    let moved: CashDeskPage.Moved?
    let open: (CashDesk.Event) -> Void
    let openLoan: () -> Void
    let move: (CashDesk.Event, String) -> Void
    let undo: (CashDeskPage.Moved) -> Void

    private struct Held: Equatable { let row: Int; var gap: Int }
    @State private var held: Held?
    /// Each row's place, from the top of the list.
    @State private var frames: [Int: CGRect] = [:]
    /// The top of the list and the pointer, both from the top of the window.
    @State private var top: CGFloat = 0
    @State private var pointer: CGFloat?
    @State private var width: CGFloat = 900
    @State private var scroller = Scroller()
    @FocusState private var focused: Int?
    @Environment(\.colorScheme) private var scheme

    /// What there's room for. The balance always shows.
    private var isWide: Bool { width > 640 }
    private var hasLoan: Bool { width > 480 }
    private var target: String? { held.flatMap { y.dropDate($0.row, gap: $0.gap, today: d.page.today) } }

    var body: some View {
        VStack(spacing: 0) {
            cells(AnyView(Text("Date").padding(.leading, 20)), AnyView(Text("Event")), "Amount", y.main, y.side, "Total money in", loan)
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.vertical, 6)
            Divider()
            ForEach(Array(y.rows.enumerated()), id: \.offset) { i, r in
                row(i, r)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("plan")) } action: { frames[i] = $0 }
                if y.endsMonth(i) { Divider() }
            }
        }
        .coordinateSpace(.named("plan"))
        .overlay(alignment: .topLeading) { dropLine }
        .background { ScrollerFinder(scroller: scroller) }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { top = $0.minY; width = $0.width; follow() }
        .task(id: pointer != nil) {
            // Near the top or bottom of the window, the page scrolls along.
            while !Task.isCancelled, let p = pointer { scroller.nudge(p); try? await Task.sleep(for: .milliseconds(20)) }
        }
    }

    private var loan: String? { (y.loanStart ?? 0) == 0 ? nil : d.settings.loan?.name }

    private func cells(_ date: AnyView, _ name: AnyView, _ amount: String, _ balance: String, _ side: String?, _ saved: String, _ loan: String?, low: Bool = false, bold: Bool = false, pill: Color? = nil, tint: Color = .primary) -> some View {
        HStack(spacing: hasLoan ? 12 : 8) {
            date.frame(width: 80, alignment: .leading)
            name.frame(maxWidth: .infinity, alignment: .leading)
            Text(amount).foregroundStyle(tint).padding(.horizontal, 7).padding(.vertical, 1).background { if let pill { RoundedRectangle(cornerRadius: 7).fill(pill) } }.frame(width: 90, alignment: .trailing)
            Text(balance).fontWeight(bold ? .bold : nil).foregroundStyle(low ? AnyShapeStyle(Color.down) : AnyShapeStyle(.foreground)).frame(width: 88, alignment: .trailing)
            if let side, hasLoan { Text(side).frame(width: 88, alignment: .trailing) }
            if isWide { Text(saved).frame(width: 96, alignment: .trailing) }
            if let loan, hasLoan { Text(loan).frame(width: 84, alignment: .trailing) }
        }
        .monospacedDigit().lineLimit(1).padding(.horizontal, 8)
    }

    private func row(_ i: Int, _ r: CashPage.Row) -> some View {
        let e = d.event(r), isLowest = i == y.lowestRow, isReal = r.isCheck || r.isLoanCheck, spend = Look.shared.color.spend
        let name = VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Text(r.name)
                if isLowest { Text("Lowest point").font(.caption.weight(.semibold)).foregroundStyle(Color.c2) }
            }
            if let note = d.note(r, in: y) { Text(note).font(.caption).foregroundStyle(.secondary).help(note) }
        }
        let line = cells(AnyView(Text(Day.short(r.date)).padding(.leading, 20)), AnyView(HStack(spacing: 8) { if hasLoan { CashIcon(r: r) }; name }), r.hasAmount ? PlanMoney.signed(r.cents) : "", PlanMoney.whole(r.balance), y.side.map { _ in PlanMoney.whole(r.side) }, PlanMoney.whole(r.saved), loan.map { _ in PlanMoney.whole(r.loan) },
                         low: d.page.isLow(r), bold: isLowest, pill: r.isOut ? spend.main.opacity(scheme == .dark ? 0.18 : 0.08) : nil, tint: r.isOut ? spend.tint : r.isIn ? .up : .primary)
            .padding(.vertical, 5).contentShape(.rect)
        return VStack(spacing: 0) {
            Group {
                if let e { Button { open(e) } label: { line }.buttonStyle(.plain).help("Edit this event") }
                else if r.kind == "scheduled" { Button(action: openLoan) { line }.buttonStyle(.plain).help("Edit the loan") }
                else { line.accessibilityElement(children: .combine) }
            }
            .overlay(alignment: .leading) { if let e { handle(i, r, e).padding(.leading, 4) } }
            if let e, let m = moved, m.id == e.id, m.to == r.date {
                HStack(spacing: 4) { Text("Moved from \(Day.short(m.from))."); Button("Undo") { undo(m) }.buttonStyle(.link); Spacer() }.font(.caption).padding(.leading, 140).padding(.bottom, 5)
            }
        }
        .background(isReal ? Color.realBalance : held?.row == i ? Color.main.opacity(0.14) : .clear)
        .opacity(r.date < d.page.today ? 0.6 : 1)
    }

    private func handle(_ i: Int, _ r: CashPage.Row, _ e: CashDesk.Event) -> some View {
        Image(systemName: "line.3.horizontal").font(.caption).foregroundStyle(.secondary)
            .frame(width: 20, height: 28).contentShape(.rect)
            .focusable().focused($focused, equals: i)
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { pointer = $0.location.y; if held?.row != i { held = Held(row: i, gap: i) }; follow() }
                .onEnded { _ in drop(e) })
            .onKeyPress(.upArrow) { step(i, -1) }
            .onKeyPress(.downArrow) { step(i, 1) }
            .onKeyPress(.return) { key { drop(e) } }
            .onKeyPress(.space) { key { drop(e) } }
            .onKeyPress(.escape) { key { stop() } }
            .onChange(of: focused) { if focused != i, held?.row == i, pointer == nil { stop() } }
            .help("Drag to another date, or use the arrow keys and Return")
            .accessibilityElement().accessibilityLabel("Move \(r.name), \(Day.short(r.date))").accessibilityAddTraits(.isButton)
            .accessibilityHint("Use the up and down arrow keys, then Return")
    }

    @ViewBuilder private var dropLine: some View {
        if let h = held, let to = target, y.rows.indices.contains(h.row) {
            let r = y.rows[h.row], at = frames[h.gap]?.minY ?? frames[y.rows.count - 1]?.maxY ?? 0
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.main).frame(height: 2)
                Text("\(to == r.date ? "Stays on" : "\(r.name) to") \(Day.short(to))").font(.caption.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 3).background(Color.main, in: .capsule).offset(x: 30, y: -10)
            }
            .offset(y: at - 1).allowsHitTesting(false)
        }
    }

    /// Takes the line to where the pointer is.
    private func follow() {
        guard let p = pointer, let h = held else { return }
        let at = p - top, gap = frames.filter { $0.key < y.rows.count && $0.value.midY < at }.count
        if gap != h.gap { held = Held(row: h.row, gap: gap) }
    }
    private func step(_ i: Int, _ by: Int) -> KeyPress.Result {
        guard pointer == nil else { return .ignored }
        held = Held(row: i, gap: y.step(i, from: held?.row == i ? held?.gap : nil, by: by))
        if let t = target { AccessibilityNotification.Announcement("To \(Day.short(t))").post() }
        return .handled
    }
    private func key(_ run: () -> Void) -> KeyPress.Result { if held == nil { return .ignored }; run(); return .handled }
    private func drop(_ e: CashDesk.Event) {
        let to = target
        stop()
        if let to, to != e.date { move(e, to) }
    }
    private func stop() { held = nil; pointer = nil }
}

/// Scrolls the page a view is on.
@MainActor final class Scroller {
    weak var view: NSView?
    /// One small step, when the pointer is near the top or bottom. It's measured from the top of the window.
    func nudge(_ pointer: CGFloat) {
        guard let s = view?.enclosingScrollView, let all = s.window?.contentView, let page = s.documentView else { return }
        let r = s.convert(s.bounds, to: nil), first = all.bounds.height - r.maxY + s.contentInsets.top, last = all.bounds.height - r.minY
        let by: CGFloat = pointer < first + 40 ? -10 : pointer > last - 40 ? 10 : 0
        guard by != 0 else { return }
        var at = s.contentView.bounds.origin
        at.y = min(max(at.y + by, -s.contentInsets.top), max(-s.contentInsets.top, page.frame.height - s.contentView.bounds.height))
        s.contentView.scroll(to: at)
        s.reflectScrolledClipView(s.contentView)
    }
}
struct ScrollerFinder: NSViewRepresentable {
    let scroller: Scroller
    func makeNSView(context: Context) -> NSView { let v = NSView(); scroller.view = v; return v }
    func updateNSView(_ v: NSView, context: Context) { scroller.view = v }
}
