import SwiftUI

/// Every account on one page, so a month's balances can be typed in one go.
struct CheckinPage: View {
    let go: (DeskPage) -> Void
    @Environment(Session.self) private var session
    @State private var checkin: Checkin?
    @State private var result: CheckinResult?
    @State private var error: String?
    @State private var busy = false
    @State private var showRest = false
    @State private var editing: Editing?
    @FocusState private var focused: Int?

    private struct Editing: Identifiable { let detail: AccountDetail; var id: Int { detail.account.id } }
    /// It's kept with the sign-in, so what's typed is still there after a visit to another page.
    private var draft: CheckinDraft {
        get { session.checkin }
        nonmutating set { session.checkin = newValue }
    }

    var body: some View {
        MacPage<Checkin, _>(path: "/checkin", onLoad: { c in
            // Something typed before going elsewhere shouldn't be hidden.
            if checkin == nil && draft.opensRest(c) { showRest = true }
            checkin = c
        }) { c in
            let due = c.items(due: true), rest = c.items(due: false)
            if let r = result {
                Banner(symbol: "checkmark.circle.fill") {
                    VStack(alignment: .leading, spacing: 2) { Text(r.savedTitle).fontWeight(.medium); Text(r.netNote).foregroundStyle(.secondary) }
                    Spacer()
                    Button("See the Overview") { go(.overview) }
                }
            }
            if !due.isEmpty {
                Text(Checkin.footer(due: due)).foregroundStyle(.secondary)
                groups(due)
            } else if let empty = c.emptyNote(saved: result != nil) { Text(empty).foregroundStyle(.secondary) }
            if !rest.isEmpty {
                DisclosureGroup(Checkin.restTitle(rest.count), isExpanded: $showRest) { VStack(alignment: .leading, spacing: 20) { groups(rest) }.padding(.top, 8) }
            }
        }
        .disabled(busy)
        .safeAreaInset(edge: .bottom, spacing: 0) { if let c = checkin, !c.accounts.isEmpty { bar(c.accounts) } }
        .sheet(item: $editing) { e in HoldingsSheet(e.detail) { draft.setSame(e.id, false) } }
    }

    private func bar(_ items: [Checkin.Item]) -> some View {
        let count = draft.count(items)
        return VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                if let error { Text(error).foregroundStyle(Color.down) } else { Text(draft.totalNote(items)).monospacedDigit().foregroundStyle(.secondary) }
                Spacer()
                // Return goes to the next box, so saving half a list by accident isn't easy.
                Button(CheckinDraft.saveTitle(count: count, busy: busy)) { save(items) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                    .disabled(!CheckinDraft.canSave(count: count, busy: busy))
                    .help("Save (⌘Return)")
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
        }
        .background(.bar)
    }

    @ViewBuilder private func groups(_ items: [Checkin.Item]) -> some View {
        ForEach(AccountGroup.allCases) { g in
            let list = items.filter { $0.account.group == g.rawValue }
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) { Circle().fill(g.color).frame(width: 9, height: 9).accessibilityHidden(true); Text(g.label).font(.headline) }
                    ForEach(list) { i in
                        Divider()
                        row(i)
                    }
                }
            }
        }
    }

    private func row(_ i: Checkin.Item) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(i.account.name).fontWeight(.medium)
                Text(i.asOfNote).font(.callout).foregroundStyle(.secondary)
                if let price = i.priceNote {
                    HStack(spacing: 6) { Text(price).foregroundStyle(.secondary); Button("Update prices") { go(.holdings) }.buttonStyle(.link) }.font(.callout)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Money.exact(i.account.shown)).monospacedDigit()
            Group {
                if i.hasPositions {
                    HStack {
                        if i.due { Toggle("Same holdings", isOn: .init(get: { draft.same.contains(i.id) }, set: { result = nil; draft.setSame(i.id, $0) })).accessibilityLabel(i.sameLabel) }
                        Spacer()
                        Button("Edit Holdings…") { edit(i.id) }.accessibilityLabel("Edit holdings in \(i.account.name)")
                    }
                } else {
                    HStack {
                        HStack(spacing: 4) {
                            Text("$").foregroundStyle(.secondary).accessibilityHidden(true)
                            TextField(i.placeholder, text: .init(get: { draft.typed[i.id] ?? "" }, set: { result = nil; draft.typed[i.id] = $0 }))
                                .textFieldStyle(.roundedBorder).monospacedDigit()
                                .focused($focused, equals: i.id)
                                .onSubmit(next)
                                .accessibilityLabel(i.fieldLabel)
                                .hiddenFigure(draft.typed[i.id] ?? "", isFocused: focused == i.id)
                        }
                        .frame(width: 150)
                        note(i).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
            .frame(width: 270)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func note(_ i: Checkin.Item) -> some View {
        if let beside = draft.note(i) {
            switch beside {
            case .same: Text(beside.text).foregroundStyle(Color.secondary)
            case .good: Text(beside.text).monospacedDigit().foregroundStyle(Color.up)
            case .bad, .notNumber: Text(beside.text).monospacedDigit().foregroundStyle(Color.down)
            case .fill(let was): Button(beside.text) { result = nil; draft.typed[i.id] = was }.buttonStyle(.link).accessibilityLabel(i.noChangeLabel)
            }
        }
    }

    private func next() {
        guard let c = checkin else { return }
        if let to = Checkin.keys(c.items(due: true) + c.items(due: false), focused: focused, showRest: showRest).next { focused = to }
    }

    private func edit(_ id: Int) {
        error = nil
        Task {
            do { editing = Editing(detail: try await session.run { try await $0.send("GET", "/accounts/\(id)") }) } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }

    private func save(_ items: [Checkin.Item]) {
        focused = nil; error = nil
        let body: CheckinRequest, sent = draft
        do { body = try draft.request(items) } catch { self.error = error.localizedDescription; return }
        busy = true
        Task {
            do {
                let r: CheckinResult = try await session.run { try await $0.send("POST", "/checkin", body: body) }
                result = r
                // Unless something else was typed after leaving and coming back.
                draft.clear(ifStill: sent)
                session.refresh()
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}
