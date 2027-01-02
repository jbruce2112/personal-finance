import SwiftUI

/// A page that loads one thing from the server, keeps it fresh, and says so when it can't.
struct MacPage<T: Decodable, Content: View>: View {
    let path: String
    /// For a page with a choice of what to load: true when what's shown is what was chosen, false when the choice should go back.
    var onSettled: ((Bool) -> Void)? = nil
    /// For a page that needs what it shows outside its content, such as in a bar below it.
    var onLoad: ((T) -> Void)? = nil
    @ViewBuilder let content: (T) -> Content
    @Environment(Session.self) private var session
    @State private var loader = Loader<T>()

    private struct Key: Hashable { let path: String; let version: Int }

    var body: some View {
        // Read here, so the whole page redraws when amounts are hidden or shown.
        let _ = Privacy.shared.isHidden
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if case .behind(let e, let savedAt) = loader.status {
                    Banner(symbol: "wifi.exclamationmark") {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e)
                            if let missed = loader.missedNote { Text(missed) }
                            if let d = savedAt { Text(Saved.note(at: d)).foregroundStyle(.secondary) }
                        }
                    }
                }
                if let v = loader.value { content(v) }
            }
            .padding(24)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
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
        .task(id: Key(path: path, version: session.version)) {
            await loader.load(path, session) { onSettled?($0) }
            if let v = loader.value { onLoad?(v) }
        }
    }
}

/// Something to know before reading the page.
struct Banner<Content: View>: View {
    let symbol: String
    @ViewBuilder let content: Content
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(.tint)
            content
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// A heading that opens what's under it. A DisclosureGroup opens only from its small arrow on the Mac.
struct Fold<Content: View>: View {
    let title: String
    @Binding var isOpen: Bool
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.snappy(duration: 0.2)) { isOpen.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).rotationEffect(.degrees(isOpen ? 90 : 0)).accessibilityHidden(true)
                    Text(title)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "open" : "closed")
            if isOpen { content }
        }
    }
}

/// A title over a table.
struct Titled<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline).padding(.horizontal, 8)
            content
        }
    }
}

struct Card<Content: View>: View {
    var title: String? = nil
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { Text(title).font(.headline) }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }
}

extension View {
    /// A panel on the right of the page, for figures that are changed while looking at it.
    func sidePanel(isShown: Bool, width: CGFloat, @ViewBuilder panel: () -> some View) -> some View {
        HStack(spacing: 0) {
            // No minimum, so a wide page gives way instead of pushing the panel out of the window.
            frame(minWidth: 0, maxWidth: .infinity).clipped()
            if isShown { Divider(); panel().frame(width: width) }
        }
    }
}
