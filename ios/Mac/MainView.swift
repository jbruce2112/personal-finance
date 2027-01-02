import SwiftUI

/// What the menus ask of the main window.
@MainActor @Observable
final class Desk {
    var isAddingAccount = false
    var isChoosingFiles = false
    var error: String?

    /// Saves a file from the server, for a menu item.
    func save(_ file: ServerFile, _ session: Session) {
        Task { do { try await FileSaver.save(file, session) } catch is CancellationError {} catch { self.error = error.localizedDescription } }
    }
}

/// The sidebar, and the page it points at.
struct MainView: View {
    @Environment(Session.self) private var session
    @Environment(Desk.self) private var desk
    @AppStorage("page") private var stored = DeskPage.overview.id
    @State private var loader = Loader<Overview>()

    var body: some View {
        let page = DeskPage(id: stored)
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 320)
        } detail: {
            detail(page)
                .navigationTitle(title(page))
                .toolbar {
                    ToolbarItem { HideAmountsButton() }
                    ToolbarItem { Button("Refresh", systemImage: "arrow.clockwise") { session.refresh() } }
                }
        }
        .sheet(isPresented: .init(get: { desk.isAddingAccount }, set: { desk.isAddingAccount = $0 })) { AccountSheet() }
        // It goes away with the lock, and shouldn't come back by itself.
        .onDisappear { desk.isAddingAccount = false; desk.isChoosingFiles = false }
        .background {
            Color.clear.fileImporter(isPresented: .init(get: { desk.isChoosingFiles }, set: { desk.isChoosingFiles = $0 }), allowedContentTypes: ImportFile.types, allowsMultipleSelection: true) { r in
                guard case .success(let urls) = r, !urls.isEmpty else { return }
                go(.importFiles)
                session.importer.start(urls.map(ImportFile.init(url:)), session)
            }
        }
        .background { Color.clear.alert("That didn’t work", isPresented: .init(get: { desk.error != nil }, set: { if !$0 { desk.error = nil } })) {} message: { Text(desk.error ?? "") } }
        .task(id: session.version) { await loader.load(Overview.path(range: "1y"), session) }
    }

    private var sidebar: some View {
        let o = loader.value
        return List(selection: Binding<DeskPage?>(get: { DeskPage(id: stored) }, set: { if let p = $0 { stored = p.id } })) {
            Section { ForEach(DeskPage.main, id: \.self) { row($0) } }
            Section("Keep up to date") {
                ForEach(DeskPage.jobs, id: \.self) { p in row(p).badge(p == .checkin ? o?.dueCount ?? 0 : 0) }
            }
            if let o {
                ForEach(AccountGroup.allCases) { g in
                    let list = o.accounts(in: g)
                    if !list.isEmpty {
                        Section(g.label) {
                            ForEach(list) { a in
                                Label { Text(a.name) } icon: { Image(systemName: "circle.fill").imageScale(.small).foregroundStyle(g.color) }
                                    .tag(DeskPage.account(a.id))
                            }
                        }
                    }
                }
            }
        }
    }

    private func go(_ p: DeskPage) { stored = p.id }

    private func row(_ p: DeskPage) -> some View { Label(p.title, systemImage: p.symbol).tag(p) }

    private func title(_ page: DeskPage) -> String {
        if case .account(let id) = page { return loader.value?.accounts.first { $0.id == id }?.name ?? page.title }
        return page.title
    }

    @ViewBuilder private func detail(_ page: DeskPage) -> some View {
        switch page {
        case .overview: OverviewPage(go: go)
        case .account(let id): AccountPage(id: id) { go(.overview) }.id(id)
        case .holdings: HoldingsPage(go: go)
        case .retirement: RetirementDeskPage()
        case .cash: CashDeskPage(go: go)
        case .projects: ProjectsDeskPage(go: go)
        case .checkin: CheckinPage(go: go)
        case .changes: ChangesPage(go: go)
        case .importFiles: ImportPage(go: go)
        }
    }
}
