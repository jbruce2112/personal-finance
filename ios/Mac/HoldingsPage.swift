import SwiftUI

/// Every holding over all investment accounts, and what each account has.
struct HoldingsPage: View {
    let go: (DeskPage) -> Void
    @Environment(Session.self) private var session
    @Environment(Desk.self) private var desk
    @State private var busy = false
    @State private var error: String?
    @State private var sheet: Sheet?

    private enum Sheet: Identifiable {
        case add([Holdings.Choice], isPartial: Bool), amounts(Holdings.Holding), price(Holdings.Holding)
        var id: String {
            switch self {
            case .add: "add"
            case .amounts(let h): "amounts \(h.key)"
            case .price(let h): "price \(h.key)"
            }
        }
    }

    var body: some View {
        MacPage<Holdings, _>(path: "/holdings") { h in
            let places = h.addTo ?? [], rings = [(title: "By holding", ring: h.byHolding), (title: "By account", ring: h.byAccount)].filter(\.ring.isWorthDrawing)
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Hero(title: "All investments", amount: Money.whole(h.total))
                    if h.quotes.enabled, let last = h.quotes.updatedNote() { Text(last).foregroundStyle(.secondary) }
                }
                Spacer()
                if h.quotes.enabled { Button(busy ? "Updating…" : "Update Prices", action: update).disabled(busy) } else { SettingsLink { Text("Turn On Automatic Prices…") } }
                if !places.isEmpty { Button("Add a Holding…") { sheet = .add(places, isPartial: h.unlistedCents != 0) } }
            }
            if let error { Banner(symbol: "exclamationmark.triangle.fill") { Text(error) } }
            let failed = h.quotes.failures(isHidden: Privacy.shared.isHidden)
            if !failed.isEmpty {
                Banner(symbol: "exclamationmark.triangle.fill") {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Some prices weren’t updated").fontWeight(.medium)
                        ForEach(failed, id: \.self) { Text($0).foregroundStyle(.secondary) }
                    }
                }
            }
            if h.holdings.isEmpty {
                HStack {
                    Text("No holdings yet. Import a positions file, or \(places.isEmpty ? "add an investment account first" : "add one by hand").").foregroundStyle(.secondary)
                    Button("Import a File") { go(.importFiles) }
                    if places.isEmpty { Button("Add an Account…") { desk.isAddingAccount = true } }
                }
            }
            if !rings.isEmpty {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(rings, id: \.title) { r in Card(title: r.title) { RingCard(ring: r.ring) }.frame(maxWidth: 520) }
                }
            }
            if !h.shownAccounts.isEmpty {
                Titled(title: "Accounts") { Rows(columns: accountColumns, rows: h.shownAccounts, onPick: { go(.account($0.id)) }) }
            }
            if !h.holdings.isEmpty {
                Titled(title: "Every holding") { Rows(columns: columns(h), rows: h.holdings, hasButtons: true) }
            }
            if let note = h.unlistedNote { Text(note).foregroundStyle(.secondary).padding(.horizontal, 8) }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .add(let places, let isPartial): AddHoldingSheet(places: places, isPartial: isPartial)
            case .amounts(let h): AmountsSheet(h)
            case .price(let h): PriceSheet(h)
            }
        }
    }

    private var accountColumns: [Column<Holdings.Place>] {
        [
            Column<Holdings.Place>("Account", key: { .text($0.name) }) { Text($0.name).fontWeight(.medium) },
            Column<Holdings.Place>("Type", width: 150, key: { .text($0.account.kindLabel) }) { Text($0.account.kindLabel).foregroundStyle(.secondary) },
            Column<Holdings.Place>("Holdings", width: 130, isNumber: true, key: { .number(Double($0.count ?? 0)) }) { Text($0.count.map(String.init) ?? "total balance only").foregroundStyle(.secondary) },
            Column<Holdings.Place>("As of", width: 110, key: { .text($0.asOf ?? "") }) { Text($0.asOf.map(Day.label) ?? "").foregroundStyle(.secondary) },
            Column<Holdings.Place>("Value", width: 120, isNumber: true, key: { .number(Double($0.cents)) }) { Text(Money.whole($0.cents)).monospacedDigit() },
        ]
    }

    private func columns(_ all: Holdings) -> [Column<Holdings.Holding>] {
        typealias H = Holdings.Holding
        return [
            Column<H>("Holding", key: { .text($0.title) }) { h in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) { Text(h.title).fontWeight(.medium); if let name = h.subtitle { Text(name).foregroundStyle(.secondary).lineLimit(1) } }
                    HStack(spacing: 8) { ForEach(h.spots) { s in Button(s.name) { go(.account(s.id)) }.buttonStyle(.link).lineLimit(1) } }.font(.callout)
                }
            },
            Column<H>("Quantity", width: 90, isNumber: true, key: { .number($0.isCash ? 0 : $0.quantity) }) { Text($0.isCash ? "" : quantity($0.quantity)).monospacedDigit() },
            Column<H>("Price", width: 130, isNumber: true, key: { .number($0.isCash ? 0 : $0.price ?? 0) }) { h in
                if !h.isCash {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(h.price.map(Money.price) ?? "–").monospacedDigit()
                        Text([h.priceDate.map(Day.label), h.priceNote].compactMap { $0 }.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                    }
                }
            },
            Column<H>("Gain or loss", width: 90, isNumber: true, key: { .number(Double($0.gain ?? 0)) }) { h in
                if let gain = h.gain { Text(Money.signed(gain)).monospacedDigit().foregroundStyle(gain < 0 ? Color.down : .up) }
            },
            Column<H>("Share", width: 60, isNumber: true, key: { .number(all.share($0)) }) { Text(percent(all.share($0))).monospacedDigit().foregroundStyle(.secondary) },
            Column<H>("Value", width: 100, isNumber: true, key: { .number(Double($0.cents)) }) { Text(Money.whole($0.cents)).fontWeight(.medium).monospacedDigit() },
            Column<H>("", width: 90, isNumber: true, key: { .text($0.key) }) { h in
                HStack(spacing: 10) {
                    Button("Edit") { sheet = .amounts(h) }.accessibilityLabel("Edit \(h.title)")
                    if !h.isCash { Button("Price") { sheet = .price(h) }.accessibilityLabel("Change price source of \(h.title)") }
                }
                .buttonStyle(.link)
            },
        ]
    }

    private func update() {
        busy = true; error = nil
        Task {
            do { try await session.save(Change(method: "POST", path: "/prices/refresh", body: [:]), slow: true) } catch is CancellationError {} catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

private struct AmountsSheet: View {
    @State private var form: AmountsForm
    @Environment(Session.self) private var session
    init(_ h: Holdings.Holding) { _form = State(initialValue: AmountsForm(h)) }

    var body: some View {
        FormSheet(title: "Edit \(form.holding.title)") { if let c = try form.request() { try await session.save(c) } } content: {
            ForEach($form.rows) { $r in
                LabeledContent {
                    HStack {
                        AmountField(label: form.label(r), text: $r.text, showsLabel: false, unit: form.holding.isCash ? "$" : "").frame(width: 130)
                        Button("Remove") { r.text = "0" }.buttonStyle(.link).disabled(r.isGone).accessibilityLabel("Remove from \(r.name)")
                    }
                } label: {
                    Text(form.label(r))
                    if r.isGone { Text("Will be removed from this account.") }
                }
            }
            SheetNote(form.note)
        }
    }
}

private struct AddHoldingSheet: View {
    let places: [Holdings.Choice]
    /// Some accounts have only a total balance, and aren't offered.
    let isPartial: Bool
    @State private var form: NewHoldingForm
    @Environment(Session.self) private var session

    init(places: [Holdings.Choice], isPartial: Bool) {
        self.places = places
        self.isPartial = isPartial
        _form = State(initialValue: NewHoldingForm(account: places[0].id))
    }

    var body: some View {
        FormSheet(title: "Add a holding", submit: "Add Holding", canSave: form.canSave) { try await session.saveThenPrice(form.request()) } content: {
            Picker("Account", selection: $form.account) { ForEach(places) { Text($0.name).tag($0.id) } }
            if isPartial { SheetNote("Accounts that only have a total balance aren’t here. Open one to list everything it holds.") }
            TextField("Ticker", text: $form.symbol, prompt: Text("Blank if it has none"))
            TextField("Name", text: $form.name)
            AmountField(label: "Quantity", text: $form.quantity, unit: "")
            AmountField(label: "Price", text: $form.price, prompt: "Latest known")
            SheetNote("For cash, put “Cash” as the name and the dollars as the quantity.")
        }
    }
}

private struct PriceSheet: View {
    @State private var form: PriceForm
    @Environment(Session.self) private var session
    init(_ h: Holdings.Holding) { _form = State(initialValue: PriceForm(h)) }

    var body: some View {
        FormSheet(title: "Price of \(form.holding.title)", canSave: form.canSave, width: 500) { try await session.saveThenPrice(form.request()) } content: {
            Picker("Where the price comes from", selection: $form.mode) { ForEach(PriceForm.Mode.allCases) { Text($0.label).tag($0) } }
            if form.mode != .hand { TextField(form.tickerLabel, text: $form.symbol) }
            if form.mode != .ticker { AmountField(label: form.mode == .index ? "Known price" : "Price today", text: $form.price) }
            if form.mode == .index { DatePicker("On this date", selection: $form.date, in: ...Date.now, displayedComponents: .date) }
            if let note = form.note { SheetNote(note) }
        }
    }
}
