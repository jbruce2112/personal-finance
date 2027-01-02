import SwiftUI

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

extension View {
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

extension View {
    func hideAmountsButton() -> some View { toolbar { ToolbarItem(placement: .topBarTrailing) { HideAmountsButton() } } }

    /// The buttons at the top of every tab. A page that always shows its amounts gets the gear alone.
    func tabButtons(hidesAmounts: Bool = true) -> some View {
        toolbar {
            if hidesAmounts { ToolbarItem(placement: .topBarTrailing) { HideAmountsButton() } }
            ToolbarItem(placement: .topBarTrailing) { NavigationLink { SettingsView() } label: { Label("Settings", systemImage: "gearshape") } }
        }
    }
}
