import Observation
import SwiftUI

/// The color chosen in Settings, here or in the web app. The server keeps it, and the copy on this phone is there from the first screen.
@MainActor @Observable
final class Look {
    static let shared = Look()
    private(set) var color = UserDefaults.standard.string(forKey: "color").flatMap(AppColor.init(rawValue:)) ?? .blue
    /// Goes up with each choice made here, so an answer the server sent before it is ignored.
    private var choices = 0

    func load(_ session: Session) async {
        let before = choices
        guard let c: ColorChoice = try? await session.run({ try await $0.send("GET", "/settings") }), before == choices, let known = c.known else { return }
        show(known)
    }
    func choose(_ new: AppColor, _ session: Session) async throws {
        let old = color
        choices += 1
        let mine = choices
        show(new)
        do { _ = try await session.run { try await $0.data("PUT", "/settings", body: ColorChoice(color: new.rawValue)) } } catch {
            if mine == choices { show(old) }
            throw error
        }
    }
    private func show(_ c: AppColor) {
        guard c != color else { return }
        color = c
        UserDefaults.standard.set(c.rawValue, forKey: "color")
    }
}

// The web app's shades, from style.css.
extension AppColor {
    /// For lines and bars.
    var main: Color {
        switch self {
        case .blue: Color(0x257DE0, 0x338CED)
        case .teal: Color(0x009494, 0x0F9F9F)
        case .green: Color(0x0B7A33, 0x2BA351)
        case .purple: Color(0x7A55E0, 0x9478F0)
        case .pink: Color(0xC2307C, 0xE0559F)
        }
    }
    /// For money going out. Green and teal would look like money coming in, so there it's blue.
    var spend: AppColor { self == .green || self == .teal ? .blue : self }
    /// For buttons, links and the tab bar. Dark enough to read as text.
    var tint: Color {
        switch self {
        case .blue: Color(0x1B64BE, 0x84B9F3)
        case .teal: Color(0x076B6B, 0x5CC8C6)
        case .green: Color(0x16702F, 0x6FCB87)
        case .purple: Color(0x5F3CC4, 0xB9A6F8)
        case .pink: Color(0xA82768, 0xF19AC4)
        }
    }
}

extension Color {
    /// The chosen color. In a chart or another closure, read it at the top of `body` instead, so the view notices a change.
    @MainActor static var main: Color { Look.shared.color.main }
}

extension View {
    /// Tints everything inside with the chosen color, and picks up a change made in the web app.
    func tinted() -> some View { modifier(Tinted()) }
}

private struct Tinted: ViewModifier {
    @Environment(Session.self) private var session
    private struct Key: Hashable { let signedIn: Bool; let version: Int }
    func body(content: Content) -> some View {
        content
            .tint(Look.shared.color.tint)
            .task(id: Key(signedIn: session.client?.token != nil, version: session.version)) { await Look.shared.load(session) }
    }
}
