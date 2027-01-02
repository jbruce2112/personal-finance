import SwiftUI
import UniformTypeIdentifiers

extension ImportFile {
    static let types: [UTType] = [.commaSeparatedText, .tabSeparatedText, .plainText] + ["xlsx", "ofx", "qfx", "qif", "csv", "tsv"].compactMap { UTType(filenameExtension: $0) }
    init(url: URL) { self.init(name: url.lastPathComponent) { try FileSaver.read(url) } }
}

/// Files from a bank, card, brokerage or spreadsheet, looked over one at a time before they're saved.
struct ImportPage: View {
    let go: (DeskPage) -> Void
    @Environment(Session.self) private var session
    @Environment(Desk.self) private var desk
    @State private var accounts: [Account] = []
    @State private var isOver = false

    var body: some View {
        let im = session.importer
        MacPage<[PastImport], _>(path: "/imports") { past in
            if !im.done.isEmpty {
                Banner(symbol: "checkmark.circle.fill") {
                    VStack(alignment: .leading, spacing: 2) { ForEach(im.done, id: \.self) { Text($0) } }
                    if im.preview == nil { Button("See Your Net Worth") { go(.overview) }.buttonStyle(.link) }
                }
            }
            if !im.failed.isEmpty {
                Banner(symbol: "exclamationmark.triangle.fill") { VStack(alignment: .leading, spacing: 2) { Text(im.failedTitle).fontWeight(.semibold); ForEach(Array(im.failed.enumerated()), id: \.offset) { Text($0.element) } } }
            }
            if let p = im.preview {
                ImportReview(p: p, accounts: accounts).id(p.id)
            } else {
                chooser(im)
                if !past.isEmpty { Titled(title: "Past imports") { Rows(columns: columns, rows: past, hasButtons: true) } }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in im.start(urls.map(ImportFile.init(url:)), session); return !urls.isEmpty } isTargeted: { isOver = $0 }
        .safeAreaInset(edge: .bottom, spacing: 0) { if let p = im.preview { bar(p, im) } }
        .task(id: session.version) {
            if let o: Overview = try? await session.run({ try await $0.send("GET", Overview.path(range: "1m")) }) { accounts = o.accounts }
        }
    }

    private func chooser(_ im: Importer) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "square.and.arrow.down").font(.largeTitle).foregroundStyle(.tint).accessibilityHidden(true)
            Text(im.isBusy ? "Reading…" : "Drop files here").font(.headline)
            Text("CSV, Excel (.xlsx), OFX, QFX or QIF, from a bank, card, brokerage or your own spreadsheet. You’ll review everything before it’s saved.").foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
            Button("Choose Files…") { desk.isChoosingFiles = true }.buttonStyle(.borderedProminent).disabled(im.isBusy)
        }
        .padding(32).frame(maxWidth: .infinity)
        .background(isOver ? AnyShapeStyle(.tint.opacity(0.12)) : AnyShapeStyle(.quaternary.opacity(0.4)), in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(isOver ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), style: .init(lineWidth: 1.5, dash: [6, 4])) }
    }

    private func bar(_ p: ImportPreview, _ im: Importer) -> some View {
        VStack(spacing: 0) {
            Divider()
            if let e = im.error { Text(e).foregroundStyle(Color.down).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.top, 10) }
            HStack {
                Text(p.footnote).fontWeight(p.asks.isEmpty ? .regular : .semibold).foregroundStyle(p.asks.isEmpty ? .secondary : .primary)
                Spacer()
                if im.isBusy { ProgressView().controlSize(.small) }
                Button(im.queue.isEmpty ? "Cancel" : "Skip This File") { Task { await im.cancel(session) } }.keyboardShortcut(.cancelAction)
                Button(p.importTitle) { Task { await im.commit(session) } }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!p.canImport)
            }
            .disabled(im.isBusy).padding(.horizontal, 24).padding(.vertical, 12)
        }
        .background(.bar)
    }

    private var columns: [Column<PastImport>] {
        typealias P = PastImport
        return [
            Column<P>("File", key: { .text($0.filename) }) { Text($0.filename).lineLimit(1).truncationMode(.middle) },
            Column<P>("Added", key: { .text($0.summary.text) }) { Text($0.summary.text) },
            Column<P>("Date", width: 110, key: { .text($0.committed_at ?? "") }) { Text($0.date) },
            Column<P>("", width: 80, isNumber: true, key: { .text($0.status) }) { h in
                if h.isUndone { Text("Undone").foregroundStyle(.secondary) } else {
                    ConfirmButton(title: "Undo…", question: "Undo the import of \(h.filename)?", sure: "Remove Everything It Added") { try await session.save(h.undo, slow: true) }.buttonStyle(.link).accessibilityLabel("Undo \(h.filename)")
                }
            },
        ]
    }
}

private struct ImportReview: View {
    let p: ImportPreview
    let accounts: [Account]
    @Environment(Session.self) private var session
    @State private var tab: ImportTab.Kind?
    @State private var shown = 100
    @State private var showsSections = false

    private func change(_ edit: @escaping (inout ImportChoices) -> Void) { Task { await session.importer.change(session, edit) } }

    var body: some View {
        let tabs = session.importer.tabs
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline) {
                Text("Review \(p.filename)").font(.title2.weight(.semibold)).lineLimit(2)
                Spacer()
                if let left = session.importer.leftNote { Text(left).foregroundStyle(.secondary) }
            }
            if let note = p.previouslyNote { warning(note) }
            if !p.unreadable.isEmpty {
                Banner(symbol: "exclamationmark.triangle.fill") {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(p.unreadableTitle).fontWeight(.semibold)
                        ForEach(Array(p.unreadable.prefix(8).enumerated()), id: \.offset) { _, i in Text("Row \(i.row): \(i.reason). \(Text(i.text).font(.callout.monospaced()).foregroundStyle(.secondary))") }
                        if p.unreadable.count > 8 { Text("and \(p.unreadable.count - 8) more") }
                    }
                }
            }
            ForEach(p.allWarnings, id: \.self) { warning($0) }
            if !p.accounts.isEmpty { Card(title: "Where it goes") { ForEach(p.accounts) { a in TargetRow(a: a, accounts: accounts, change: change); if a.id != p.accounts.last?.id { Divider() } } } }
            if let s = p.plain { Text("How the file was read: \(s.contents).").foregroundStyle(.secondary) } else {
                Card { Fold(title: "How the file was read", isOpen: .init(get: { showsSections || p.opensSections }, set: { showsSections = $0 })) { ForEach(p.sections) { SectionRow(s: $0, many: p.sections.count > 1, change: change) } } }
            }
            if let now = tabs.first(where: { $0.kind == tab }) ?? tabs.first { lines(now, tabs) }
        }
        .disabled(session.importer.isBusy)
    }
    private func warning(_ text: String) -> some View { Banner(symbol: "exclamationmark.triangle.fill") { Text(text).fixedSize(horizontal: false, vertical: true) } }

    private func lines(_ t: ImportTab, _ tabs: [ImportTab]) -> some View {
        Card {
            let pick = Picker("Rows to show", selection: .init(get: { t.kind }, set: { tab = $0; shown = 100 })) { ForEach(tabs) { Text($0.title).tag($0.kind) } }.labelsHidden().fixedSize()
            ViewThatFits(in: .horizontal) { pick.pickerStyle(.segmented); pick.pickerStyle(.menu) }
            if t.kind == .possible { Text("These look like transactions you already have but aren’t an exact match. They’re left out unless you tick them.").foregroundStyle(.secondary) }
            LazyVStack(spacing: 0) {
                ForEach(Array(t.lines.prefix(shown).enumerated()), id: \.element.id) { i, l in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        if l.isNormal != nil { Toggle("Import \(l.row)", isOn: .init(get: { l.isSelected }, set: { on in change { $0.tick(l, on) } })).toggleStyle(.checkbox).labelsHidden() }
                        if !l.date.isEmpty { Text(l.date).frame(width: 92, alignment: .leading) }
                        VStack(alignment: .leading, spacing: 1) { Text(l.title); if let n = l.note { Text(n).font(.caption).foregroundStyle(.secondary) } }.frame(maxWidth: .infinity, alignment: .leading)
                        if !l.detail.isEmpty { Text(l.detail).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 260, alignment: .leading) }
                        if !l.amount.isEmpty { Text(l.amount).monospacedDigit().frame(width: 110, alignment: .trailing) }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .opacity(l.isSelected || l.isNormal == nil ? 1 : 0.55)
                    .background(i % 2 == 1 ? AnyShapeStyle(.quaternary.opacity(0.4)) : AnyShapeStyle(.clear))
                }
            }
            if t.lines.count > shown { Button("Show More") { shown += 500 }.buttonStyle(.link) }
            if t.isTransactions {
                let swaps = p.swaps(accounts)
                ForEach(swaps) { a in
                    let s = a.swap(session.importer.choices)
                    HStack { Button(s.title) { change { $0.sign(s.sign, for: a.hint) } }.buttonStyle(.link); if swaps.count > 1 { Text(a.hint).foregroundStyle(.secondary) } }
                }
            }
        }
    }
}

/// Which account part of a file goes to.
private struct TargetRow: View {
    enum Pick: Hashable { case new, skip, account(Int) }
    let a: ImportPreview.Place
    let accounts: [Account]
    let change: (@escaping (inout ImportChoices) -> Void) -> Void
    @State private var name: String
    @FocusState private var focused: Bool

    init(a: ImportPreview.Place, accounts: [Account], change: @escaping (@escaping (inout ImportChoices) -> Void) -> Void) {
        self.a = a; self.accounts = accounts; self.change = change
        _name = State(initialValue: a.target.create?.name ?? a.hint)
    }

    var body: some View {
        let kind = a.kind(accounts) ?? "checking", hint = a.hint, pick: Pick = a.target.accountId.map { .account($0) } ?? (a.isSkipped ? .skip : .new)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 1) { Text(hint).fontWeight(.semibold); Text(a.note).font(.callout).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading)
                Picker("Account for \(hint)", selection: .init(get: { pick }, set: { (v: Pick) in
                    switch v {
                    case .new: change { $0.create(name, kind: kind, for: hint) }
                    case .skip: change { $0.skip(hint) }
                    case .account(let id): change { $0.use(id, for: hint) }
                    }
                })) {
                    Text("New account").tag(Pick.new)
                    Text("Don’t import").tag(Pick.skip)
                    if !accounts.isEmpty { Section("Existing") { ForEach(accounts) { Text("\($0.name) (\(Account.kinds[$0.kind] ?? $0.kind))").tag(Pick.account($0.id)) } } }
                }.labelsHidden().fixedSize()
            }
            if pick == .new {
                HStack {
                    TextField("New account name", text: $name).textFieldStyle(.roundedBorder).frame(maxWidth: 260).focused($focused).onSubmit(rename).onChange(of: focused) { if !focused { rename() } }
                    KindPicker(label: "Account type", kind: .init(get: { kind }, set: { k in change { $0.create(name, kind: k, for: hint) } })).fixedSize()
                }
            }
            if !a.similar.isEmpty {
                Banner(symbol: "questionmark.circle.fill") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(Text(a.question).fontWeight(.semibold)) A second account for the same money would count it twice.")
                        HStack {
                            ForEach(a.similar) { x in Button(a.similar.count == 1 ? "Yes, Use \(x.name)" : x.name) { change { $0.use(x.id, for: hint) } } }
                            Button("No, It’s New") { change { $0.create(name, kind: kind, for: hint) } }
                        }
                    }
                }
            }
            ForEach(a.warnings, id: \.self) { w in Banner(symbol: "exclamationmark.triangle.fill") { Text(w) } }
            if a.credit, !a.isSkipped { Toggle("I’m in credit: the bank owes me this balance", isOn: .init(get: { a.sign == "normal" }, set: { on in change { $0.sign(on ? "normal" : "auto", for: hint) } })).toggleStyle(.checkbox) }
            if let r = a.signReason, !a.isSkipped { Text(r).font(.callout).foregroundStyle(.secondary) }
            if let n = a.owesNote { Text(n).font(.callout).foregroundStyle(.secondary) }
        }
    }
    private func rename() {
        guard let now = a.target.create, !name.allSatisfy(\.isWhitespace), name != now.name else { return }
        change { $0.create(name, kind: now.kind, for: a.hint) }
    }
}

/// How one part of a file was read, and what can be changed about it.
private struct SectionRow: View {
    let s: ImportPreview.Section
    let many: Bool
    let change: (@escaping (inout ImportChoices) -> Void) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                if many { Toggle(isOn: .init(get: { !s.skipped }, set: { on in change { $0.setSkip(!on, s) } })) { Text(s.name).fontWeight(.semibold) }.toggleStyle(.checkbox) }
                if !s.skipped {
                    if s.editable { Picker("Contains", selection: .init(get: { s.kind }, set: { k in change { $0.setKind(k, s) } })) { ForEach(ImportPreview.Section.kinds, id: \.0) { Text($0.1).tag($0.0) } }.fixedSize() }
                    if s.asksDateOrder { Picker("Dates", selection: .init(get: { s.dateOrder ?? "mdy" }, set: { o in change { $0.setDateOrder(o, s) } })) { Text("Month first").tag("mdy"); Text("Day first").tag("dmy") }.fixedSize() }
                    if let d = s.positionsDate.flatMap(Day.date) { DatePicker("As of", selection: .init(get: { d }, set: { n in change { $0.setDate(n, s) } }), in: ...max(.now, d), displayedComponents: .date).fixedSize() }
                }
            }
            if !s.skipped {
                if !s.editable { Text("\(s.contents).").foregroundStyle(.secondary) }
                if s.remembered { Text("Using the column choices you made last time.").foregroundStyle(.secondary) }
                if s.editable {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 16, alignment: .leading)], alignment: .leading, spacing: 8) {
                        ForEach(s.fields, id: \.id) { f in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.label).font(.caption).foregroundStyle(.secondary)
                                Picker(f.label, selection: .init(get: { s.mapping[f.id] }, set: { c in change { $0.setColumn(f.id, c, s) } })) {
                                    Text("None").tag(Int?.none)
                                    ForEach(Array(s.headers.enumerated()), id: \.offset) { Text($0.element.isEmpty ? "Column \($0.offset + 1)" : $0.element).tag(Int?.some($0.offset)) }
                                }.labelsHidden()
                            }
                        }
                    }
                    ScrollView(.horizontal) {
                        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 5) {
                            GridRow { ForEach(Array(s.headers.enumerated()), id: \.offset) { Text($0.element).fontWeight(.semibold) } }
                            ForEach(Array(s.sample.enumerated()), id: \.offset) { _, r in GridRow { ForEach(s.headers.indices, id: \.self) { Text($0 < r.count ? r[$0] : "").foregroundStyle(.secondary) } } }
                        }
                        .font(.callout).lineLimit(1).padding(.bottom, 8)
                    }
                }
            }
        }
    }
}
