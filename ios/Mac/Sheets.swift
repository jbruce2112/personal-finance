import SwiftUI

/// A sheet with boxes to fill in. It closes once `save` has worked, and says what went wrong when it hasn't.
struct FormSheet<Content: View, Extra: View>: View {
    let title: String
    var submit = "Save"
    var canSave = true
    var width: CGFloat = 460
    /// For a sheet that can hold more than fits. Without it, the sheet is as tall as what's in it.
    var height: CGFloat? = nil
    let save: () async throws -> Void
    @ViewBuilder let content: Content
    /// Beside the buttons, such as for deleting.
    @ViewBuilder let extra: Extra
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.title3.weight(.semibold)).padding([.horizontal, .top], 20)
            Form { content }.formStyle(.grouped).fixedSize(horizontal: false, vertical: height == nil).disabled(busy)
            if let error { Text(error).foregroundStyle(Color.down).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20).padding(.bottom, 10) }
            Divider()
            HStack {
                extra
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(busy ? "Working…" : submit, action: send).keyboardShortcut(.defaultAction).disabled(!canSave)
            }
            .disabled(busy)
            .padding(16)
        }
        .frame(width: width, height: height)
        .interactiveDismissDisabled(busy)
    }

    private func send() {
        busy = true; error = nil
        Task {
            do { try await save(); dismiss() } catch is CancellationError {} catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

extension FormSheet where Extra == EmptyView {
    init(title: String, submit: String = "Save", canSave: Bool = true, width: CGFloat = 460, height: CGFloat? = nil, save: @escaping () async throws -> Void, @ViewBuilder content: () -> Content) {
        self.init(title: title, submit: submit, canSave: canSave, width: width, height: height, save: save, content: content) { EmptyView() }
    }
}

/// A button that asks first, and says so when the change didn't work.
struct ConfirmButton: View {
    let title: String
    let question: String
    let sure: String
    var note: String? = nil
    var isDestructive = true
    let action: () async throws -> Void
    @State private var asking = false
    @State private var error: String?

    var body: some View {
        Button(title, role: isDestructive ? .destructive : nil) { asking = true }
            .confirmationDialog(question, isPresented: $asking) {
                Button(sure, role: isDestructive ? .destructive : nil) {
                    Task { do { try await action() } catch is CancellationError {} catch { self.error = error.localizedDescription } }
                }
            } message: { if let note { Text(note) } }
            .alert("That didn’t work", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {} message: { Text(error ?? "") }
    }
}

/// A box for dollars. It shows dots while amounts are hidden, until you're in it.
struct AmountField: View {
    let label: String
    @Binding var text: String
    var prompt = ""
    /// Off where the label is beside it already, as in a table.
    var showsLabel = true
    /// What's counted, when that isn't dollars.
    var unit = "$"
    @FocusState private var focused: Bool

    var body: some View {
        if showsLabel { LabeledContent(label) { box } } else { box }
    }
    private var box: some View {
        HStack(spacing: 4) {
            if !unit.isEmpty { Text(unit).foregroundStyle(.secondary).accessibilityHidden(true) }
            TextField(label, text: $text, prompt: Text(prompt))
                .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.leading).monospacedDigit()
                .focused($focused)
                .hiddenFigure(text, isFocused: focused)
        }
        .frame(maxWidth: showsLabel ? 190 : .infinity)
    }
}

/// What to know before saving, in the last part of a sheet.
struct SheetNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

struct KindPicker: View {
    var label = "Type"
    @Binding var kind: String
    var body: some View {
        Picker(label, selection: $kind) {
            ForEach(Account.kindGroups, id: \.label) { g in
                Section(g.label) { ForEach(g.kinds, id: \.self) { Text(Account.kinds[$0] ?? $0).tag($0) } }
            }
        }
    }
}
