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
                            Text("Saved \(r.saved) account\(r.saved == 1 ? "" : "s")").fontWeight(.medium)
                            Text("Net worth \(Money.whole(r.net))" + (r.net == r.before ? "" : ", \(r.net > r.before ? "up" : "down") \(Money.whole(abs(r.net - r.before)))")).font(.footnote).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.up) }
                }
            }
            if !due.isEmpty {
                Section {
                    ForEach(due) { row($0) }
                } header: { Text("Needs an update") } footer: {
                    Text("Enter what each account holds today. For debts, enter what you owe. Leave out any you don’t have yet." + (due.contains(where: \.hasPositions) ? " If you bought or sold something, edit the holdings first." : ""))
                }
            } else if result == nil {
                Section { Text(c.accounts.isEmpty ? "There are no accounts to update yet." : "Everything is up to date. You can still change a balance below.").foregroundStyle(.secondary) }
            }
            if !rest.isEmpty {
                Section { DisclosureGroup("Up to date (\(rest.count))", isExpanded: $showRest) { ForEach(rest) { row($0) } } }
            }
            Section {
                let count = c.accounts.filter(draft.isFilled).count
                Button { save(c.accounts) } label: {
                    Text(busy ? "Saving…" : count == 0 ? "Save" : "Save \(count) account\(count == 1 ? "" : "s")").fontWeight(.semibold).frame(maxWidth: .infinity)
                }
                .disabled(busy || count == 0)
            } footer: { if let error { Text(error).foregroundStyle(Color.down) } }
        } onLoad: { c in
            // Something typed before going back shouldn't be hidden.
            if items.isEmpty && (c.items(due: true).isEmpty || c.items(due: false).contains(where: draft.isFilled)) { showRest = true }
            items = c.items(due: true) + c.items(due: false)
        }
        .toolbar { ToolbarItemGroup(placement: .keyboard) { keys } }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Update balances")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
    }

    @ViewBuilder private var keys: some View {
        let boxes = items.filter { !$0.hasPositions && ($0.due || showRest) }
        let at = boxes.firstIndex { $0.id == focused }
        if let at, boxes[at].account.canBeNegative {
            // The number pad has no minus key.
            Button(boxes[at].account.isDebt ? "In credit" : "Overdrawn", systemImage: "plus.forwardslash.minus") { flip(boxes[at].id) }
        }
        Spacer()
        if let at, at + 1 < boxes.count { Button("Next") { focused = boxes[at + 1].id } }
        Button("Done") { focused = nil }
    }

    private func row(_ i: Checkin.Item) -> some View {
        CheckinRow(item: i, draft: draft, holdings: i.hasPositions ? session.web("/holdings/\(i.id)") : nil, focused: $focused,
                   text: .init(get: { draft.typed[i.id] ?? "" }, set: { draft.typed[i.id] = $0 }),
                   same: .init(get: { draft.same.contains(i.id) }, set: { if $0 { draft.same.insert(i.id) } else { draft.same.remove(i.id) } }))
    }

    private func flip(_ id: Int) {
        draft.typed[id] = Money.flipped(draft.typed[id] ?? "")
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
                if draft == sent { draft = CheckinDraft() }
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
    @Binding var text: String
    @Binding var same: Bool

    var body: some View {
        let a = item.account
        VStack(alignment: .leading, spacing: 8) {
            AmountRow(amount: Money.exact(a.shown)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(a.name)
                    Text(a.asOf == nil ? "\(a.kindLabel) · no balance yet" : "\(a.isDebt ? "Owed" : item.hasPositions ? "Holdings from" : "As of") \(Day.label(a.asOf))").font(.footnote).foregroundStyle(.secondary)
                    if let d = item.oldPrice { Text("Uses a price from \(Day.label(d))").font(.footnote).foregroundStyle(.secondary) }
                }
            }
            if item.hasPositions {
                if item.due { Toggle("Same holdings", isOn: $same).font(.subheadline).accessibilityLabel("Same holdings in \(a.name)") }
                if let holdings { Link("Edit holdings in the web app", destination: holdings).font(.subheadline).buttonStyle(.borderless).accessibilityLabel("Edit holdings in \(a.name) in the web app") }
            } else {
                HStack {
                    HStack(spacing: 4) {
                        Text("$").foregroundStyle(.secondary).accessibilityHidden(true)
                        TextField(a.isDebt ? "Owed now" : "Balance now", text: $text)
                            .keyboardType(.decimalPad)
                            .focused(focused, equals: item.id)
                            .accessibilityLabel(a.isDebt ? "Owed on \(a.name)" : "Balance of \(a.name)")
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
        let a = item.account
        if draft.isFilled(item) {
            if let d = draft.change(item) {
                // More debt is bad news, more of anything else is good.
                Text(d == 0 ? "No change" : Money.signed(d)).foregroundStyle(d == 0 ? Color.secondary : (d > 0) == a.isDebt ? Color.down : Color.up)
            } else if Money.cents(draft.text(item)) == nil { Text("Not a number").foregroundStyle(Color.down) }
        } else if item.due, let was = a.shown {
            Button("No change") { text = Money.typed(was) }.buttonStyle(.borderless).accessibilityLabel("No change in \(a.name)")
        }
    }
}
