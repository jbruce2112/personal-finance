import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Saves a file from the server where the person says.
struct SaveFileButton: View {
    let title: String
    let file: ServerFile
    @Environment(Session.self) private var session
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Button(busy ? "Saving…" : title) {
            busy = true
            Task {
                do { try await FileSaver.save(file, session) } catch is CancellationError {} catch { self.error = error.localizedDescription }
                busy = false
            }
        }
        .disabled(busy)
        .alert("That didn’t work", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {} message: { Text(error ?? "") }
    }
}

@MainActor enum FileSaver {
    /// The file is fetched before asking where it goes, so a save that can't work doesn't ask.
    static func save(_ f: ServerFile, _ session: Session) async throws {
        let data = try await session.file(f), panel = NSSavePanel()
        panel.nameFieldStringValue = f.name()
        guard await panel.begin() == .OK, let url = panel.url else { return }
        try data.write(to: url, options: .atomic)
    }

    /// Reads a file someone chose, which the sandbox allows only in between these two calls.
    nonisolated static func read(_ url: URL) throws -> Data {
        let open = url.startAccessingSecurityScopedResource()
        defer { if open { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url)
    }
}

/// Chooses a JSON file this app or the web app saved, and hands over what's in it.
struct LoadFileButton: View {
    let title: String
    var disabled = false
    let load: (Data) async throws -> Void
    @State private var choosing = false
    @State private var error: String?

    var body: some View {
        Button(title) { choosing = true }
            .disabled(disabled)
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { r in
                Task {
                    do { try await load(FileSaver.read(r.get())) } catch is CancellationError {} catch { self.error = error.localizedDescription }
                }
            }
            .background { Color.clear.alert("That didn’t work", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {} message: { Text(error ?? "") } }
    }
}
