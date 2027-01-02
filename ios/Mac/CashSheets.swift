import SwiftUI

/// One event, in the panel beside the plan, with what it would do to the year as it's typed.
struct EventEditor: View {
    let d: CashDesk
    @State var form: EventForm
    let close: () -> Void
    @Environment(Session.self) private var session
    @State private var live: CashTry?
    @State private var error: String?
    @State private var busy = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(form.title) {
                    Picker("Kind", selection: $form.tab) { ForEach(form.tabs(d)) { Text($0.label).tag($0) } }
                    if form.tab == .project {
                        Picker("Project", selection: $form.projectId) {
                            Text("Choose one").tag(Int?.none)
                            ForEach(form.projects(d)) { Text("\($0.name), \(PlanMoney.whole($0.cents))").tag(Int?.some($0.id)) }
                        }
                        SheetNote("Its cost comes from Projects.")
                    } else { TextField(form.tab == .amount ? "What for" : "Name", text: $form.name, prompt: form.namePrompt.isEmpty ? nil : Text(form.namePrompt)).focused($focused).accessibilityLabel(form.tab == .amount ? "What for" : "Name") }
                    if form.tab == .amount { Picker("Direction", selection: $form.isOut) { Text("Money in").tag(false); Text("Money out").tag(true) }.pickerStyle(.segmented).labelsHidden() }
                    if form.tab == .loan { Toggle("Includes interest, like a regular payment", isOn: $form.hasInterest) }
                    DatePicker("Date", selection: $form.date, displayedComponents: .date)
                    if form.tab == .vest {
                        TextField("Shares", text: $form.shares)
                        TextField("Ticker", text: $form.symbol)
                        TextField("Kept after tax, %", text: $form.keep)
                        SheetNote("Uses the latest price until the day it vests.")
                    } else if form.tab != .project { AmountField(label: "Amount", text: $form.amountText, hides: false) }
                    if form.canRepeat { TextField("Months to repeat", text: $form.months); SheetNote("Repeats monthly. 1 adds it once.") }
                }
                if let note = live?.note(form) { Section { Text(note).fixedSize(horizontal: false, vertical: true) } }
                if let error { Section { Text(error).foregroundStyle(Color.down).fixedSize(horizontal: false, vertical: true) } }
                if let e = form.old { Section { ConfirmButton(title: "Delete Event…", question: "Delete \(e.name) on \(Day.short(e.date))?", sure: "Delete Event") { try await session.save(CashChange.delete(e)); close() } } }
            }
            .formStyle(.grouped).disabled(busy)
            Divider()
            HStack { Spacer(); Button("Cancel", action: close).keyboardShortcut(.cancelAction); Button(form.old == nil ? "Add Event" : "Save Event", action: save).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent) }.disabled(busy).padding(12)
        }
        .onAppear { focused = form.old == nil }
        .task(id: form.trial()) {
            guard let b = form.trial() else { live = nil; return }
            do {
                try await Task.sleep(for: .milliseconds(250))
                live = try await session.run { try await $0.send("POST", "/cash/try", body: b) }
            } catch { if !Task.isCancelled { live = nil } }
        }
    }
    private func save() {
        busy = true; error = nil
        Task {
            do { try await session.save(form.request()); close() } catch is CancellationError {} catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

/// Real balances beside what the plan said. It stays open, to enter several.
struct RealBalanceSheet: View {
    let d: CashDesk
    let year: Int
    let go: (DeskPage) -> Void
    let add: (CashDesk.Check) -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date.now
    @State private var ofLoan = false
    @State private var text = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        let on = Day.iso(date), y = d.page.years.first { on.hasPrefix(String($0.year)) } ?? d.page.years.first { $0.year == year }!
        let checks = d.checks(in: y.year), said = y.planned(on: on, loan: ofLoan)
        VStack(alignment: .leading, spacing: 14) {
            Text("Compare with your real balance").font(.title3.weight(.semibold))
            if let off = d.soFar(y.year) { Text([off, d.biggestGap(y.year)].compactMap { $0 }.joined(separator: " ")) }
            if let f = d.follow.fund { from("The balance", f.label, f.since, f.accountId) }
            if let l = d.follow.loan { from("The loan", l.label, l.since, l.accountId) }
            if d.typesBalances {
                HStack {
                    if d.settings.loan != nil {
                        Picker("Balance of", selection: $ofLoan) { if d.follow.fund == nil { Text(y.main).tag(false) }; if d.follow.loan == nil { Text(d.settings.loan!.name).tag(true) } }.labelsHidden().fixedSize()
                    }
                    DatePicker("At the end of", selection: $date, in: (Day.date(d.settings.start?.date ?? "") ?? .distantPast)...max(.now, date), displayedComponents: .date).fixedSize()
                    AmountField(label: "Real balance", text: $text, prompt: said.map { "Plan says \(PlanMoney.whole($0))" } ?? "", showsLabel: false, hides: false)
                    Button("Save Balance", action: save).disabled(text.isEmpty || busy).keyboardShortcut(.defaultAction)
                }
                if let error { Text(error).foregroundStyle(Color.down) }
            }
            ScrollView { if !checks.isEmpty { Rows(columns: columns(y), rows: checks, hasButtons: true) } else { Text("No real balances in \(String(y.year)) yet.").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) } }
            Text("After each one, the running balance continues from the real figure.").font(.callout).foregroundStyle(.secondary)
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20).frame(width: 760, height: 460)
        .onAppear {
            ofLoan = d.follow.fund != nil
            if let end = Day.date("\(year)-12-31"), end < date { date = end }
        }
    }
    private func from(_ what: String, _ label: String, _ since: String, _ account: Int) -> some View {
        HStack(spacing: 4) { Text("\(what) comes from \(label) since \(Day.label(since)). Update it there."); Button("See Account") { dismiss(); go(.account(account)) }.buttonStyle(.link) }
    }
    private func save() {
        busy = true; error = nil
        Task {
            do { try await session.save(CashChange.check(on: date, loan: ofLoan, text)); text = "" } catch is CancellationError {} catch { self.error = error.localizedDescription }
            busy = false
        }
    }
    private func columns(_ y: CashPage.Year) -> [Column<CashDesk.Check>] {
        typealias C = CashDesk.Check
        func of(_ c: C) -> String { c.of == "loan" ? d.settings.loan?.name ?? "Loan" : y.main }
        return [
            Column<C>("Date", width: 64, key: { .text($0.date) }) { Text(Day.short($0.date)) },
            Column<C>("Balance of", key: { .text(of($0)) }) { Text(of($0)) },
            Column<C>("Plan said", width: 86, isNumber: true, key: { .number(Double($0.planned ?? 0)) }) { Text(PlanMoney.whole($0.planned)).monospacedDigit() },
            Column<C>("Real balance", width: 92, isNumber: true, key: { .number(Double($0.cents)) }) { Text(PlanMoney.whole($0.cents)).fontWeight(.semibold).monospacedDigit() },
            Column<C>("Difference", width: 84, isNumber: true, key: { .number(Double($0.gap)) }) { Text(PlanMoney.signed($0.gap)).foregroundStyle($0.isMissing ? Color.down : .primary).monospacedDigit() },
            Column<C>("", width: 200, isNumber: true, key: { .text($0.date) }) { c in
                HStack(spacing: 10) {
                    if c.isMissing { Button("Add What’s Missing") { add(c) } }
                    if c.from != nil, let id = c.accountId { Button("See Account") { dismiss(); go(.account(id)) } } else {
                        ConfirmButton(title: "Delete", question: "Delete the real balance for \(Day.short(c.date))?", sure: "Delete Balance") { try await session.save(CashChange.delete(c)) }
                    }
                }.buttonStyle(.link)
            },
        ]
    }
}

struct PlanLoanSheet: View {
    let d: CashDesk
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var form: PlanLoanForm
    @State private var live: CashTry?
    init(d: CashDesk) { self.d = d; _form = State(initialValue: PlanLoanForm(d.settings.loan)) }

    var body: some View {
        FormSheet(title: form.isNew ? "Add a Loan" : "Edit Loan", submit: "Save Loan", canSave: form.canSave) { try await session.save(form.request()) } content: {
            Section {
                TextField("Loan", text: $form.name)
                AmountField(label: "Principal", text: $form.cents, hides: false)
                DatePicker("Owed at the end of", selection: $form.date, displayedComponents: .date)
                if let note = d.follow.loan?.termsNote { SheetNote(note) } else {
                    TextField("Yearly rate, %", text: $form.rate)
                    AmountField(label: "Monthly payment", text: $form.payment, hides: false)
                }
                DatePicker("Monthly from", selection: $form.next, displayedComponents: .date)
                SheetNote(d.follow.loan?.terms == nil ? "Payments repeat on this day of the month." : "Only its month counts. The day comes from the account.")
                TextField("Number of that payment", text: $form.number)
                TextField("Call payments", text: $form.paymentName)
                if let note = live?.payoffNote { Text(note) }
            }
        } extra: {
            if !form.isNew { ConfirmButton(title: "Remove Loan…", question: "Remove the loan from the plan?", sure: "Remove Loan") { try await session.save(CashChange.removeLoan); dismiss() } }
        }
        .task(id: form.trial()) {
            guard let b = form.trial() else { live = nil; return }
            do {
                try await Task.sleep(for: .milliseconds(250))
                live = try await session.run { try await $0.send("POST", "/cash/try", body: b) }
            } catch { if !Task.isCancelled { live = nil } }
        }
    }
}

struct PlanSettingsSheet: View {
    @State var form: PlanSettingsForm
    let d: CashDesk
    @Environment(Session.self) private var session

    var body: some View {
        FormSheet(title: "Plan Settings", submit: "Save Settings", canSave: form.canSave, width: 500, height: 640) { try await session.save(form.request()) } content: {
            Section {
                DatePicker("The plan starts on", selection: $form.date, displayedComponents: .date)
                AmountField(label: "Balance that day", text: $form.start, hides: false)
            }
            Section("From your accounts") {
                Picker("Balance", selection: $form.fund) {
                    Text("None, I type it here").tag(PlanLink?.none)
                    ForEach(d.follow.funds) { f in Text(f.label + (f.cents.map { ", \(PlanMoney.whole($0))" } ?? "")).tag(PlanLink?.some(f.id)) }
                }
                SheetNote(form.fundNote)
                if d.settings.loan != nil {
                    Picker("Loan", selection: $form.owed) { Text("None, I type it here").tag(PlanLink?.none); ForEach(d.follow.loans) { Text($0.label).tag(PlanLink?.some($0.id)) } }
                    if form.owed != nil { SheetNote("Its balance comes from the account. So do its rate and payment, if monthly payments are set up there.") }
                }
            }
            Section("The plan") {
                AmountField(label: "Cushion", text: $form.cushion, hides: false)
                SheetNote("You get a warning when the balance goes below this.")
            }
            Section("Only for \(String(form.year))") {
                TextField("Name of the fund", text: $form.main)
                TextField("Second fund", text: $form.side, prompt: Text("Optional"))
                Picker("Saving for", selection: $form.goal) {
                    Text("Nothing in particular").tag(PlanSettingsForm.Goal.none)
                    ForEach(form.choices) { Text("\($0.name), \(PlanMoney.whole($0.cents))").tag(PlanSettingsForm.Goal.project($0.id)) }
                    Text("Something else").tag(PlanSettingsForm.Goal.other)
                }
                if let note = form.goalNote { SheetNote(note) }
                if form.goal == .other { TextField("What it is", text: $form.goalName); AmountField(label: "What it costs", text: $form.goalCost, hides: false) }
            }
        }
    }
}

struct PlanPriceSheet: View {
    let symbol: String
    @Environment(Session.self) private var session
    @State private var text = ""
    var body: some View {
        FormSheet(title: "Price of \(symbol)", submit: "Save Price", canSave: !text.isEmpty) { try await session.save(CashChange.price(symbol, text)) } content: {
            AmountField(label: "Price today", text: $text, hides: false)
            SheetNote("If daily prices are on in Settings, this updates by itself.")
        }
    }
}
