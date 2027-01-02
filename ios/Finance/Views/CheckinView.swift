import SwiftUI

/// Every account on one screen, so a month's balances can be typed in one go.
struct CheckinView: View {
    @Environment(Session.self) private var session
    /// In the order shown, for moving from box to box.
    @State private var items: [Checkin.Item] = []
    @State private var result: CheckinResult?
    @State private var error: String?
    @State private var busy = false
    @State private var showRest = false
    @FocusState private var focused: Int?

    private var draft: CheckinDraft {
        get { session.checkin }
        nonmutating set { session.checkin = newValue }
    }

    var body: some View {
        Loaded<Checkin, _>(path: "/checkin") { c in
            let due = c.items(due: true), rest = c.items(due: false)
            if let r = result {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.savedTitle).fontWeight(.medium)
                            Text(r.netNote).font(.footnote).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.up) }
                }
            }
            if !due.isEmpty {
                Section {
                    ForEach(due) { row($0) }
                } header: { Text("Needs an update") } footer: {
                    Text(Checkin.footer(due: due))
                }
            } else if let empty = c.emptyNote(saved: result != nil) {
                Section { Text(empty).foregroundStyle(.secondary) }
            }
            if !rest.isEmpty {
                Section { DisclosureGroup(Checkin.restTitle(rest.count), isExpanded: $showRest) { ForEach(rest) { row($0) } } }
            }
            Section {
                let count = draft.count(c.accounts)
                Button { save(c.accounts) } label: {
                    Text(CheckinDraft.saveTitle(count: count, busy: busy)).fontWeight(.semibold).frame(maxWidth: .infinity)
                }
                .disabled(!CheckinDraft.canSave(count: count, busy: busy))
            } footer: { if let error { Text(error).foregroundStyle(Color.down) } }
        } onLoad: { c in
            // Something typed before going back shouldn't be hidden.
            if items.isEmpty && draft.opensRest(c) { showRest = true }
            items = c.items(due: true) + c.items(due: false)
        }
        .toolbar { ToolbarItemGroup(placement: .keyboard) { keys } }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Update balances")
        .navigationBarTitleDisplayMode(.inline)
        .hideAmountsButton()
        .disabled(busy)
    }

    @ViewBuilder private var keys: some View {
        let bar = Checkin.keys(items, focused: focused, showRest: showRest)
        if let sign = bar.sign, let id = focused {
            Button(sign, systemImage: "plus.forwardslash.minus") { draft.flip(id) }
        }
        Spacer()
        if let next = bar.next { Button("Next") { focused = next } }
        Button("Done") { focused = nil }
    }

    private func row(_ i: Checkin.Item) -> some View {
        CheckinRow(item: i, draft: draft, holdings: i.hasPositions ? session.web(i.holdingsPage) : nil, focused: $focused, isFocused: focused == i.id,
                   text: .init(get: { draft.typed[i.id] ?? "" }, set: { draft.typed[i.id] = $0 }),
                   same: .init(get: { draft.same.contains(i.id) }, set: { draft.setSame(i.id, $0) }))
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

private struct CheckinRow: View {
    let item: Checkin.Item
    let draft: CheckinDraft
    /// Where its holdings can be edited.
    let holdings: URL?
    let focused: FocusState<Int?>.Binding
    let isFocused: Bool
    @Binding var text: String
    @Binding var same: Bool

    var body: some View {
        let a = item.account
        VStack(alignment: .leading, spacing: 8) {
            AmountRow(amount: Money.exact(a.shown)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(a.name)
                    Text(item.asOfNote).font(.footnote).foregroundStyle(.secondary)
                    if let price = item.priceNote { Text(price).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            if item.hasPositions {
                if item.due { Toggle("Same holdings", isOn: $same).font(.subheadline).accessibilityLabel(item.sameLabel) }
                if let holdings { Link("Edit holdings in the web app", destination: holdings).font(.subheadline).buttonStyle(.borderless).accessibilityLabel(item.editLabel) }
            } else {
                HStack {
                    HStack(spacing: 4) {
                        Text("$").foregroundStyle(.secondary).accessibilityHidden(true)
                        TextField(item.placeholder, text: $text)
                            .keyboardType(.decimalPad)
                            .focused(focused, equals: item.id)
                            .accessibilityLabel(item.fieldLabel)
                            .hiddenFigure(text, isFocused: isFocused)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 8))
                    note.font(.footnote).monospacedDigit().frame(minWidth: 84, alignment: .trailing)
                }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var note: some View {
        if let beside = draft.note(item) {
            switch beside {
            case .same: Text(beside.text).foregroundStyle(Color.secondary)
            case .good: Text(beside.text).foregroundStyle(Color.up)
            case .bad, .notNumber: Text(beside.text).foregroundStyle(Color.down)
            case .fill(let was): Button(beside.text) { text = was }.buttonStyle(.borderless).accessibilityLabel(item.noChangeLabel)
            }
        }
    }
}
