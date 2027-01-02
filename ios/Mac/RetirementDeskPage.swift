import SwiftUI

/// When savings reach what retirement needs, worked out again as the figures beside it change.
struct RetirementDeskPage: View {
    @Environment(Session.self) private var session
    @State private var desk: RetirementDesk?
    /// The answer for figures that aren't saved.
    @State private var trial = RetirementTrial()
    /// Why the last save didn't work.
    @State private var error: String?
    @State private var busy = false
    @State private var loaded = false
    @AppStorage("retirementInputs") private var showsInputs = true

    private struct Typed: Hashable {
        let input: RetirementInput?
        static func == (a: Typed, b: Typed) -> Bool { a.input == b.input }
        func hash(into h: inout Hasher) { h.combine(input?.age) }
    }

    var body: some View {
        let changed = desk.map { session.retirement.isChanged(from: $0.input) } ?? false
        MacPage<RetirementDesk, _>(path: "/retirement", onLoad: { desk = $0 }) { d in
            let input = session.retirement.input(over: d.input), look = trial.look ?? d.look
            if let r = look.result {
                if loaded { Banner(symbol: "checkmark.circle.fill") { Text("Retirement figures loaded.") } }
                hero(look, r, input)
                if d.look.track != nil || canTrack(d) { TrackCard(d: d, isChanged: changed, canStart: canTrack(d)) }
                if !r.isEmpty {
                    Card(title: "How much depends on the return") {
                        Text("The same savings and goal, with only the return changed.").foregroundStyle(.secondary)
                        Rows(columns: rateColumns(r, input), rows: r.rates)
                    }
                }
                if let note = look.bridgeNote {
                    Card(title: "Getting to 59½") {
                        Text(note)
                        SplitBar(parts: look.split)
                    }
                }
                Card(title: "Your figures") {
                    HStack {
                        SaveFileButton(title: "Save to a File…", file: .retirement)
                        LoadFileButton(title: "Load a Retirement File…", disabled: changed) { data in
                            try await session.save(RetirementChange.file(data))
                            loaded = true
                        }
                        .help(changed ? "Save or discard your changes first." : "")
                    }
                }
            } else {
                BirthYearCard()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if let d = desk, changed || error != nil { bar(d, changed) } }
        .sidePanel(isShown: showsInputs && desk?.look.result != nil, width: 340) {
            if let d = desk { RetirementInputs(d: d, look: trial.look ?? d.look, input: binding(d)) }
        }
        .toolbar { if desk?.look.result != nil { ToolbarItem { Button("Figures", systemImage: "sidebar.trailing") { showsInputs.toggle() }.help("Show or hide the figures") } } }
        .task(id: Typed(input: changed ? desk.map { session.retirement.input(over: $0.input) } : nil)) { await tryOut() }
    }

    private func binding(_ d: RetirementDesk) -> Binding<RetirementInput> {
        .init(get: { session.retirement.input(over: d.input) }, set: { loaded = false; session.retirement.set($0, over: d.input) })
    }
    private func canTrack(_ d: RetirementDesk) -> Bool {
        guard d.started, let r = d.look.result else { return false }
        return !r.isEmpty && d.input.age > r.age
    }

    /// Asks the server what the typed figures come to, once the typing pauses.
    private func tryOut() async {
        error = nil
        guard let d = desk, session.retirement.isChanged(from: d.input) else { trial = RetirementTrial(); return }
        let input = session.retirement.input(over: d.input)
        var pause = Duration.milliseconds(200)
        while true {
            do {
                try await Task.sleep(for: pause)
                trial.answered(try await session.run { try await $0.send("POST", "/retirement/try", body: RetirementChange.save(input)) })
                return
            } catch is CancellationError { return } catch {
                guard !Task.isCancelled, trial.failed(error, for: input) else { return }
                pause = .seconds(4)
            }
        }
    }

    private func bar(_ d: RetirementDesk, _ changed: Bool) -> some View {
        let input = session.retirement.input(over: d.input)
        return VStack(spacing: 0) {
            Divider()
            HStack {
                if let error = error ?? trial.message(for: input) { Text(error).foregroundStyle(Color.down) } else { Text("You have changes that aren’t saved yet.").foregroundStyle(.secondary) }
                Spacer()
                Button("Discard") { session.retirement = RetirementDraft() }
                Button("Save") { save(d) }.buttonStyle(.borderedProminent).keyboardShortcut("s").disabled(!changed || trial.refuses(input))
            }
            .disabled(busy)
            .padding(.horizontal, 24).padding(.vertical, 12)
        }
        .background(.bar)
    }

    private func save(_ d: RetirementDesk) {
        busy = true
        let body = RetirementChange.save(session.retirement.input(over: d.input))
        Task {
            do {
                _ = try await session.run { try await $0.data("PUT", "/retirement", body: body) }
                // The typed figures go away by themselves once the page has loaded the saved ones.
                session.refresh()
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
            busy = false
        }
    }

    private func hero(_ look: RetirementLook, _ r: RetirementPage.Result, _ d: RetirementInput) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 28) {
                Hero(title: r.isEmpty ? "Start with what you’ll spend" : "At \(rateLabel(d.growth)) a year, you reach your goal", amount: r.isEmpty ? "When can you retire?" : r.headline)
                Spacer()
                stat("Saved today", Money.whole(look.investments))
                if !r.isEmpty {
                    stat("Retirement goal", Money.whole(r.need.goal))
                    if let p = r.progress { stat("Progress", percent(p)) }
                }
            }
            if !r.isEmpty {
                Banner(symbol: r.good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill") { Text(r.verdict) }
                RetirementChart(r: r, rate: rateLabel(d.growth), height: 280)
                if let note = look.goalNote(d) { Text(note).foregroundStyle(.secondary) }
            } else if !showsInputs { Button("Enter Your Figures") { showsInputs = true }.buttonStyle(.borderedProminent) }
            Text("Everything is in today’s money. An estimate, not a forecast: it assumes the same return every year.").font(.callout).foregroundStyle(.secondary)
        }
    }
    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(title).font(.callout).foregroundStyle(.secondary); Text(value).font(.title3.weight(.semibold)).monospacedDigit() }
            .fixedSize().accessibilityElement(children: .combine)
    }

    private func rateColumns(_ r: RetirementPage.Result, _ d: RetirementInput) -> [Column<RetirementPage.Rate>] {
        typealias R = RetirementPage.Rate
        func weight(_ x: R) -> Font.Weight { x.growth == d.growth ? .semibold : .regular }
        return [
            Column<R>("Yearly return", key: { .number($0.growth) }) { Text(rateLabel($0.growth)).fontWeight(weight($0)) },
            Column<R>("Saved at \(r.target)", width: 140, isNumber: true, key: { .number(Double($0.cents)) }) { Text(Money.whole($0.cents)).fontWeight(weight($0)).monospacedDigit() },
            Column<R>("Reach your goal", width: 130, isNumber: true, key: { .number(Double($0.reached ?? 999)) }) { Text(when($0.reached, now: r.age)).fontWeight(weight($0)) },
        ]
    }
}

/// The page works in ages, so it needs this first.
private struct BirthYearCard: View {
    @Environment(Session.self) private var session
    @State private var text = ""
    @State private var error: String?
    var body: some View {
        Card(title: "When can you retire?") {
            Text("This page works in ages, so it needs the year you were born. You can change it in Settings.")
            HStack {
                TextField("Year you were born", text: $text, prompt: Text("1985")).textFieldStyle(.roundedBorder).frame(width: 100).onSubmit(save)
                Button("Continue", action: save).buttonStyle(.borderedProminent).disabled(text.isEmpty)
            }
            if let error { Text(error).foregroundStyle(Color.down) }
        }
    }
    private func save() {
        Task { do { try await session.save(RetirementChange.birthYear(text)) } catch is CancellationError {} catch { self.error = error.localizedDescription } }
    }
}

/// Real balances against the projection as it was on the day tracking started.
private struct TrackCard: View {
    let d: RetirementDesk
    let isChanged: Bool
    let canStart: Bool
    @Environment(Session.self) private var session
    @State private var error: String?

    var body: some View {
        Card(title: "Are you on track?") {
            if let t = d.look.track {
                let pace = t.pace(now: d.look.investments)
                if pace == .ended || pace == .early { Text(t.verdict(now: d.look.investments)) } else {
                    Banner(symbol: pace == .behind ? "exclamationmark.triangle.fill" : "checkmark.circle.fill") { Text(t.verdict(now: d.look.investments)) }
                }
                if let e = t.expected {
                    Text("You have \(Money.whole(d.look.investments)), and expected \(Money.whole(e)) by now.")
                    PaceChart(t: t, height: 240)
                }
                if let terms = d.look.terms { Text(t.basis(terms)).font(.callout).foregroundStyle(.secondary) }
                if let note = t.newAccountsNote { Banner(symbol: "exclamationmark.triangle.fill") { Text(note) } }
                HStack {
                    if canStart && !isChanged { ConfirmButton(title: "Start Again from Today…", question: "Replace the old projection?", sure: "Replace It", isDestructive: false) { try await session.save(RetirementChange.track(true)) } }
                    ConfirmButton(title: "Stop Tracking…", question: "Stop, and delete this projection?", sure: "Stop Tracking") { try await session.save(RetirementChange.track(false)) }
                }
            } else {
                Text("Keep a copy of today’s projection. As your balances change, you’ll see whether you’re ahead of it or behind.")
                HStack {
                    Button("Track This") { start() }.disabled(isChanged)
                    if isChanged { Text("Save your changes first.").foregroundStyle(.secondary) }
                }
            }
            if let error { Text(error).foregroundStyle(Color.down) }
        }
    }
    private func start() {
        error = nil
        Task { do { try await session.save(RetirementChange.track(true)) } catch is CancellationError {} catch { self.error = error.localizedDescription } }
    }
}

/// One total as a bar, with its parts named below.
struct SplitBar: View {
    let parts: [(label: String, cents: Int)]
    private static let colors: [Color] = [.c1, .c2, .c3]
    var body: some View {
        let total = Double(max(1, parts.reduce(0) { $0 + $1.cents }))
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                HStack(spacing: 2) { ForEach(parts.indices, id: \.self) { i in Self.colors[i % 3].frame(width: max(2, (g.size.width - 2) * Double(parts[i].cents) / total)) } }
            }
            .frame(height: 10).clipShape(.capsule).accessibilityHidden(true)
            ForEach(parts.indices, id: \.self) { i in
                AmountRow(amount: "\(Money.whole(parts[i].cents))  \(percent(Double(parts[i].cents) / total))") {
                    HStack(spacing: 8) { Circle().fill(Self.colors[i % 3]).frame(width: 9, height: 9); Text(parts[i].label) }
                }
            }
        }
    }
}

/// Everything the projection rests on.
private struct RetirementInputs: View {
    let d: RetirementDesk
    let look: RetirementLook
    @Binding var input: RetirementInput
    @AppStorage("retirementPay") private var showsPay = false

    var body: some View {
        Form {
            Section("Retire at") {
                NumberField(label: "Retirement age", box: .count(18, 100), value: .init(get: { Double(input.age) }, set: { if let n = $0 { input.age = Int(n) } }))
                if let r = look.result { SheetNote(input.ageNote(now: r.age)) }
            }
            Section {
                LinesEditor(lines: $input.spend, add: "Add a Monthly Cost")
                if input.hasLoan { Toggle(isOn: $input.payoff) { Text("Pay off the house when I retire"); Text("Drops the loan payment and adds what you still owe to the one-time costs") } }
            } header: { header("Monthly spending", input.monthly) }
            Section {
                LinesEditor(lines: $input.costs, add: "Add a One-Time Cost")
                if input.payoff {
                    NumberField(label: "Owed on the house then", box: .dollars(blank: true), value: $input.owed, prompt: Money.whole(look.mortgage))
                    SheetNote(input.owedNote(mortgage: look.mortgage))
                }
            } header: { header("One-time costs", input.oneTime(mortgage: look.mortgage)) }
            Section("Saving each year, until you retire") {
                money("Saved each year", \.saving)
                Fold(title: "Work it out from my pay", isOpen: $showsPay) { pay }
            }
            Section("Assumptions") {
                rate("Growth a year, %", \.growth, -50, 500)
                rate("Tax on withdrawals, %", \.tax, 0, 95)
                rate("Withdrawal rate, %", \.withdrawal, 0.1, 50)
                rate("Inflation, %", \.inflation, -5, 50)
            }
        }
        .formStyle(.grouped)
    }

    private func header(_ title: String, _ cents: Double) -> some View {
        HStack { Text(title); Spacer(); Text(Money.whole(Int(cents.rounded()))).monospacedDigit() }
    }
    private func money(_ label: String, _ key: WritableKeyPath<RetirementInput, Double>) -> some View { NumberField(label: label, box: .dollars(), value: $input[dynamicMember: key].some) }
    private func rate(_ label: String, _ key: WritableKeyPath<RetirementInput, Double>, _ min: Double, _ max: Double) -> some View {
        NumberField(label: label, box: .percent(min, max), value: $input[dynamicMember: key].some)
    }

    @ViewBuilder private var pay: some View {
        money("Salary", \.pay.salary)
        rate("Bonus, %", \.pay.bonus, 0, 1000)
        rate("401k, %", \.pay.plan, 0, 100)
        rate("401k from bonus, %", \.pay.planBonus, 0, 100)
        money("HSA", \.pay.hsa)
        money("IRA", \.pay.ira)
        money("Other investments", \.pay.other)
        rate("Goal, % of gross income", \.pay.goal, 0, 100)
        if let note = look.savedNote { Text(note).fixedSize(horizontal: false, vertical: true) }
        if let saved = look.savingFromPay(input) { Button("Use \(Money.whole(saved)) a Year") { input.saving = Double(saved) } }
        if let note = look.limitsNote { SheetNote(note) }
    }
}

/// Named amounts that add up, such as monthly spending.
private struct LinesEditor: View {
    @Binding var lines: [RetirementInput.Line]
    let add: String

    var body: some View {
        ForEach(lines.indices, id: \.self) { i in
            let name = lines[i].name.isEmpty ? "this line" : lines[i].name
            HStack(spacing: 6) {
                TextField("Name", text: line(i).name, prompt: Text("What for")).labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.leading)
                NumberField(label: "Amount for \(name)", box: .dollars(), value: line(i).cents.some, showsLabel: false).frame(width: 90)
                Button("Remove \(name)", systemImage: "minus.circle") { lines.remove(at: i) }.labelStyle(.iconOnly).buttonStyle(.borderless).opacity(lines[i].loan == true ? 0 : 1).disabled(lines[i].loan == true)
            }
        }
        Button(add, systemImage: "plus") { lines.append(.init()) }.buttonStyle(.borderless).disabled(lines.count >= RetirementInput.mostLines)
    }
    /// A box can still be on screen for a moment after its line is gone.
    private func line(_ i: Int) -> Binding<RetirementInput.Line> {
        .init(get: { lines.indices.contains(i) ? lines[i] : .init() }, set: { if lines.indices.contains(i) { lines[i] = $0 } })
    }
}
