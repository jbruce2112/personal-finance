import SwiftUI

/// Adds an account, or changes, closes or deletes one.
struct AccountSheet: View {
    @State private var form: AccountForm
    /// Called after the account is gone.
    var deleted: () -> Void = {}
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss

    init(old: AccountDetail? = nil, deleted: @escaping () -> Void = {}) {
        _form = State(initialValue: AccountForm(old: old))
        self.deleted = deleted
    }

    var body: some View {
        let old = form.old
        FormSheet(title: old == nil ? "Add an account" : "Edit account", submit: old == nil ? "Add Account" : "Save", canSave: form.canSave) { try await session.save(form.request()) } content: {
            TextField("Name", text: $form.name)
            KindPicker(kind: $form.kind)
            if let note = form.kindNote { SheetNote(note) }
            if old == nil {
                AmountField(label: form.balanceLabel, text: $form.balance)
                DatePicker("As of", selection: $form.date, in: ...Date.now, displayedComponents: .date)
            } else {
                Toggle(isOn: $form.closed) { Text("Closed"); Text("Its history still counts, so add a final balance of 0.") }
            }
        } extra: {
            if let old {
                ConfirmButton(title: "Delete Account…", question: "Delete \(old.account.name) and all its history?", sure: "Delete Account", note: "This can’t be undone. To keep its history, mark it as closed instead.") {
                    try await session.save(old.account.delete)
                    dismiss()
                    deleted()
                }
            }
        }
    }
}

/// Adds a balance, or changes an old one.
struct BalanceSheet: View {
    let detail: AccountDetail
    @State private var form: BalanceForm
    @Environment(Session.self) private var session

    init(_ d: AccountDetail, old: AccountDetail.Balance? = nil) {
        detail = d
        _form = State(initialValue: BalanceForm(account: d.account, old: old))
    }

    var body: some View {
        FormSheet(title: form.old == nil ? "Update balance" : "Edit balance", submit: "Save Balance", canSave: form.canSave) {
            let r = try form.request()
            try await session.save(Change(method: r.method, path: r.path, body: ["cents": .int(r.body.cents), "date": .text(r.body.date)]))
        } content: {
            AmountField(label: form.fieldLabel, text: $form.text)
            DatePicker("At the end of", selection: $form.date, in: ...Date.now, displayedComponents: .date)
            SheetNote(form.old == nil ? detail.newBalanceNote : form.footer ?? "")
        }
    }
}

/// The whole list an account holds.
struct HoldingsSheet: View {
    @State private var form: HoldingsForm
    /// Called after the list is saved.
    var saved: () -> Void = {}
    @Environment(Session.self) private var session

    init(_ d: AccountDetail, saved: @escaping () -> Void = {}) {
        _form = State(initialValue: HoldingsForm(d))
        self.saved = saved
    }

    var body: some View {
        FormSheet(title: "Holdings in \(form.account.name)", submit: "Save Holdings", width: 720, height: 520) {
            try await session.save(form.request())
            saved()
        } content: {
            Section {
                if let note = form.note { Text(note) }
                SheetNote("Leave the price blank to keep the latest known one. For cash, put “Cash” as the name and the dollars as the quantity.")
            }
            Section {
                Grid(horizontalSpacing: 8, verticalSpacing: 6) {
                    GridRow {
                        Text("Ticker").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Name").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Quantity").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Price").frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(width: 20, height: 1)
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(Array(form.rows.enumerated()), id: \.element.id) { i, r in
                        GridRow {
                            box("Ticker, row \(i + 1)", \.symbol, r).frame(width: 90)
                            box("Name, row \(i + 1)", \.name, r)
                            AmountField(label: "Quantity, row \(i + 1)", text: text(\.quantity, r), showsLabel: false, unit: "").frame(width: 120)
                            AmountField(label: "Price, row \(i + 1)", text: text(\.price, r), prompt: r.priceHint, showsLabel: false, unit: "").frame(width: 120)
                            Button("Remove row \(i + 1)", systemImage: "minus.circle") { form.remove(r.id) }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).opacity(i == form.rows.count - 1 ? 0 : 1).disabled(i == form.rows.count - 1)
                        }
                    }
                }
            }
        }
    }

    private func text(_ key: WritableKeyPath<HoldingsForm.Row, String>, _ r: HoldingsForm.Row) -> Binding<String> {
        .init(get: { form[r.id]?[keyPath: key] ?? "" }, set: { form.set(key, $0, of: r.id) })
    }
    private func box(_ label: String, _ key: WritableKeyPath<HoldingsForm.Row, String>, _ r: HoldingsForm.Row) -> some View {
        TextField(label, text: text(key, r)).labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.leading)
    }
}

/// The rate and payment of a loan that pays itself down.
struct LoanSheet: View {
    @State private var form: LoanForm
    @Environment(Session.self) private var session
    init(_ d: AccountDetail) { _form = State(initialValue: LoanForm(d)) }

    var body: some View {
        FormSheet(title: "Monthly payments", canSave: !form.rate.isEmpty && !form.payment.isEmpty) { try await session.save(form.request()) } content: {
            TextField("Yearly rate, %", text: $form.rate)
            AmountField(label: "Monthly payment", text: $form.payment)
            Picker("Day of the month", selection: $form.day) { ForEach(1...31, id: \.self) { Text(String($0)).tag($0) } }
            SheetNote("For the payment, enter only what goes to the loan itself. Leave out property tax and insurance if they’re part of your bill, and include any extra you pay every month.")
            SheetNote(form.note)
        }
    }
}

/// Picks the metro area whose house prices a home follows.
struct AreaSheet: View {
    let detail: AccountDetail
    @Environment(Session.self) private var session
    @State private var areas: HouseAreas?
    @State private var failed: String?
    @State private var search = ""
    @State private var picked: String?

    init(_ d: AccountDetail) {
        detail = d
        _picked = State(initialValue: d.follows?.code)
    }

    var body: some View {
        FormSheet(title: "Follow house prices", canSave: picked != nil, height: 480) {
            if let picked { try await session.save(HouseAreas.follow(picked, detail.account)) }
        } content: {
            Section {
                if let areas, !areas.areas.isEmpty {
                    TextField("Metro area", text: $search, prompt: Text("Type a city"))
                    List(areas.matching(search), selection: $picked) { Text($0.name).tag($0.code) }.frame(height: 190)
                    SheetNote("Listed by its largest city. Big metros are split into parts, so check for a nearby city too.")
                } else if areas != nil {
                    Button("Get the List of Areas") { load("POST", "/house-areas/refresh") }
                } else if failed == nil { ProgressView().frame(maxWidth: .infinity) }
                if let failed {
                    Text(failed).foregroundStyle(Color.down)
                    if areas == nil { Button("Try again") { load("GET", "/house-areas") } }
                }
            } footer: {
                SheetNote("The server downloads the Federal Housing Finance Agency’s index for every metro area from fhfa.gov, and looks for new figures once a week. They come out every quarter. Your address, your area and this value stay on your server.")
            }
        }
        .onAppear { load("GET", "/house-areas") }
    }

    private func load(_ method: String, _ path: String) {
        let had = areas
        failed = nil; areas = nil
        Task {
            do {
                let data = try await session.run { try await $0.data(method, path, slow: method == "POST") }
                areas = try Client.decode(data)
            } catch is CancellationError {} catch { failed = error.localizedDescription; areas = had }
        }
    }
}
