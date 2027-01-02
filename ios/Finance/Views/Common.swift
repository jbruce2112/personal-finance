import SwiftUI

extension Color {
    init(_ light: UInt32, _ dark: UInt32) {
        self.init(uiColor: UIColor { t in
            let v = t.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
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

/// A list that loads one thing from the server, keeps it fresh, and says so when it can't.
struct Loaded<T: Decodable, Content: View>: View {
    let path: String
    @ViewBuilder let content: (T) -> Content
    /// For a screen that needs the data outside its list, such as in a toolbar.
    var onLoad: ((T) -> Void)? = nil
    /// For a screen with a choice of what to load: true when what's shown is what was chosen, false when the choice should go back.
    var onSettled: ((Bool) -> Void)? = nil
    @Environment(Session.self) private var session
    @State private var loader = Loader<T>()

    private struct Key: Hashable { let path: String; let version: Int }

    var body: some View {
        // Rows are built later, so reading this here makes sure the whole list redraws when amounts are hidden or shown.
        let _ = Privacy.shared.isHidden
        List {
            if case .behind(let e, let savedAt) = loader.status {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e)
                            if let missed = loader.missedNote { Text(missed) }
                            if let d = savedAt { Text(Saved.note(at: d)).foregroundStyle(.secondary) }
                        }.font(.subheadline)
                    } icon: { Image(systemName: "wifi.exclamationmark") }
                }
            }
            if let v = loader.value { content(v) }
        }
        .overlay {
            switch loader.status {
            case .failed(let e):
                ContentUnavailableView { Label("Can’t show this yet", systemImage: "wifi.exclamationmark") } description: {
                    Text(e)
                } actions: { Button("Try again") { session.refresh() } }
            case .loading: ProgressView()
            case .fine, .behind: EmptyView()
            }
        }
        .task(id: Key(path: path, version: session.version)) { await load() }
        .refreshable {
            // SwiftUI may cancel a refresh when the list redraws, so the request runs in a task of its own.
            await Task { await load() }.value
        }
    }

    private func load() async {
        await loader.load(path, session) { onSettled?($0) }
        if let v = loader.value { onLoad?(v) }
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
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline).pickedLabel(isPicked)
            Text(amount).font(.system(.largeTitle, weight: .bold)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// The name over a figure. It takes the chosen color while that figure is picked.
    func pickedLabel(_ isPicked: Bool) -> some View {
        fontWeight(isPicked ? .semibold : .regular).foregroundStyle(isPicked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
    }
    /// Covers this while the app is locked, and in the app switcher. A sheet sits above the rest of the app, so each one needs its own.
    func lockable() -> some View { modifier(Lockable()) }
}

private struct Lockable: ViewModifier {
    @Environment(Lock.self) private var lock
    @Environment(\.scenePhase) private var phase
    func body(content: Content) -> some View {
        let covered = lock.covers(isActive: phase == .active)
        ZStack {
            // Don't disable or hide the content: a sheet takes that over from the view below it, along with its own Unlock button.
            content
            if covered { LockView().accessibilityAddTraits(.isModal) }
        }
    }
}

private struct LockView: View {
    @Environment(Lock.self) private var lock
    @Environment(\.scenePhase) private var phase
    var body: some View {
        ZStack {
            Rectangle().fill(.background).ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary)
                if lock.isLocked {
                    // The tint is the text shade, which is pale in dark mode, so the button gets the one made to be filled.
                    Button { Task { await lock.unlock() } } label: { Text("Unlock").foregroundStyle(.white) }
                        .buttonStyle(.borderedProminent).tint(Look.shared.color.fill)
                }
            }
        }
        .task(id: phase) { await lock.unlockIfNeeded(isActive: phase == .active) }
    }
}
