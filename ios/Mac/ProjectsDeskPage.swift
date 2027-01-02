import AppKit
import SwiftUI

/// What each project costs, line by line.
struct ProjectsDeskPage: View {
    let go: (DeskPage) -> Void
    private struct Open: Identifiable { let id = UUID(); let project: Project? }
    @State private var open: Open?

    var body: some View {
        MacPage<ProjectsPage, _>(path: "/projects") { page in
            if page.projects.isEmpty {
                ContentUnavailableView { Label("Break a project into its costs", systemImage: DeskPage.projects.symbol) } description: {
                    Text("List what goes into a project, such as a new deck. Its total can then be a savings target or a cost in your cash plan.")
                } actions: { Button("Add a Project…") { open = Open(project: nil) }.buttonStyle(.borderedProminent) }
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text("To plan for a project, choose it as an event or savings target in the cash plan. It uses the total from here.").foregroundStyle(.secondary)
                    Button("Open the Cash Plan") { go(.cash) }.buttonStyle(.link)
                    Spacer()
                    Button("Add a Project…") { open = Open(project: nil) }.buttonStyle(.borderedProminent)
                }
                ForEach(page.sorted) { p in ProjectCard(p: p) { open = Open(project: p) } }
            }
        }
        .sheet(item: $open) { ProjectSheet($0.project) }
    }
}

private struct ProjectCard: View {
    let p: Project
    let edit: () -> Void
    private struct Line: Identifiable { let id: Int; let item: Project.Item }

    var body: some View {
        Card {
            HStack { Text(p.name).font(.headline); Spacer(); Button("Edit…", action: edit).accessibilityLabel("Edit \(p.name)") }
            HStack { Text(PlanMoney.whole(p.cents)).font(.title2.weight(.semibold)).monospacedDigit(); if p.done { Label("Done", systemImage: "checkmark").foregroundStyle(Color.up) } }
            if let x = p.progress { ProgressView(value: x).accessibilityLabel("Done so far on \(p.name)"); Text(p.progressNote).font(.callout).foregroundStyle(.secondary) }
            if !p.items.isEmpty {
                Rows(columns: [
                    Column<Line>("What", key: { .text($0.item.name) }) { l in HStack(spacing: 6) { if l.item.done, !p.done { Image(systemName: "checkmark").foregroundStyle(Color.up).accessibilityLabel("Done") }; Text(l.item.name) } },
                    Column<Line>("Cost", width: 120, isNumber: true, key: { .number(Double($0.item.cents)) }) { Text(PlanMoney.whole($0.item.cents)).monospacedDigit() },
                ], rows: p.items.enumerated().map { Line(id: $0.offset, item: $0.element) })
            }
            ForEach(p.uses, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary) }
            if p.uses.isEmpty, !p.done { Text("Not in the cash plan yet.").font(.callout).foregroundStyle(.secondary) }
        }
    }
}

/// A project's name and cost, whole or line by line.
struct ProjectSheet: View {
    @State private var form: ProjectForm
    @State private var held: Int?
    @State private var frames: [Int: CGRect] = [:]
    @State private var pasteError = false
    @FocusState private var handle: Int?
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    init(_ p: Project?) { _form = State(initialValue: ProjectForm(p)) }

    var body: some View {
        FormSheet(title: form.title, submit: "Save Project", canSave: form.canSave, width: 560, height: form.lines.isEmpty ? nil : 560) { try await session.save(form.request()) } content: {
            Section { TextField("Project", text: $form.name) }
            Section {
                if form.lines.isEmpty {
                    AmountField(label: "Cost", text: $form.cost, hides: false)
                    Button("Break It Down") { form.addLine() }
                } else {
                    HStack(spacing: 8) { Text("What").padding(.leading, 28); Spacer(); Text("Cost"); Text("Done").frame(width: 34); Color.clear.frame(width: 14, height: 1) }.font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                    VStack(spacing: 8) { ForEach(form.lines) { l in line(l).onGeometryChange(for: CGRect.self) { $0.frame(in: .named("lines")) } action: { frames[l.id] = $0 } } }.coordinateSpace(.named("lines"))
                    HStack { Button("Add a Line") { form.addLine() }; Spacer(); Text("Total"); Text(PlanMoney.whole(form.total)).fontWeight(.semibold).monospacedDigit() }
                }
                Button("Paste Rows from a Spreadsheet") { pasteError = !form.paste(NSPasteboard.general.string(forType: .string) ?? "") }
                if pasteError { Text("Copy rows with a name and a cost in the spreadsheet first.").foregroundStyle(Color.down) }
                if !form.lines.isEmpty { SheetNote("For a discount, start the cost with a minus. To change the order, drag a line by its handle.") }
            }
            Section { Toggle("The whole project is done", isOn: $form.done) }
        } extra: {
            if let p = form.old { ConfirmButton(title: "Delete…", question: "Delete \(p.name)?", sure: p.deleteTitle) { try await session.save(p.delete); dismiss() } }
        }
    }

    private func line(_ l: ProjectForm.Line) -> some View {
        let n = (form.lines.firstIndex { $0.id == l.id } ?? 0) + 1, name = l.name.isEmpty ? "line \(n)" : l.name
        return HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.secondary).frame(width: 20, height: 22).contentShape(.rect)
                .focusable().focused($handle, equals: l.id)
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("lines")).onChanged { drag(l.id, $0.location.y) }.onEnded { _ in held = nil })
                .onKeyPress(.upArrow) { form.move(l.id, to: n - 2); return .handled }
                .onKeyPress(.downArrow) { form.move(l.id, to: n); return .handled }
                .help("Drag to reorder, or use the arrow keys")
                .accessibilityElement().accessibilityLabel("Move \(name), \(n) of \(form.lines.count)").accessibilityAddTraits(.isButton).accessibilityHint("Use the up and down arrow keys")
            TextField("Line \(n)", text: nameOf(l.id), prompt: Text("What")).labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.leading)
            TextField("Cost of \(name)", text: bind(l.id, \.cost, ""), prompt: Text("Cost")).labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).monospacedDigit().frame(width: 100)
            Toggle("\(name) is done", isOn: bind(l.id, \.done, false)).labelsHidden().toggleStyle(.checkbox).help("Done").frame(width: 34)
            Button("Remove \(name)", systemImage: "minus.circle") { form.remove(l.id) }.labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .background(held == l.id ? Color.main.opacity(0.14) : .clear, in: .rect(cornerRadius: 6))
    }
    private func drag(_ id: Int, _ y: CGFloat) {
        held = id
        let ids = form.lines.map(\.id), to = ids.firstIndex { y < (frames[$0]?.maxY ?? 0) } ?? ids.count - 1
        if ids[to] != id { withAnimation(.snappy(duration: 0.15)) { form.move(id, to: to) } }
    }
    private func bind<T>(_ id: Int, _ key: WritableKeyPath<ProjectForm.Line, T>, _ none: T) -> Binding<T> {
        .init(get: { form.lines.first { $0.id == id }?[keyPath: key] ?? none }, set: { v in if let i = form.lines.firstIndex(where: { $0.id == id }) { form.lines[i][keyPath: key] = v } })
    }
    /// Rows from a spreadsheet pasted into the box become lines of their own.
    private func nameOf(_ id: Int) -> Binding<String> {
        let b = bind(id, \.name, "")
        return .init(get: { b.wrappedValue }, set: { v in
            if v.contains("\t") || v.contains(where: \.isNewline), form.paste(NSPasteboard.general.string(forType: .string) ?? v, at: id) { return }
            b.wrappedValue = v
        })
    }
}
