import Foundation
import Observation

/// The color chosen in Settings, here or in the web app. The server keeps it, and the copy on this phone is there from the first screen.
@MainActor @Observable
final class Look {
    static let shared = Look(defaults: .standard)
    private(set) var color: AppColor
    /// Goes up with each choice made here, so an answer the server sent before it is ignored.
    private var choices = 0
    /// The last color the server is known to have, which is where a failed choice goes back to.
    private var confirmed: AppColor
    /// The choices that confirmed color and the latest failure came from.
    private var confirmedChoice = 0
    private var failedChoice = 0
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let stored = defaults.string(forKey: "color").flatMap(AppColor.init(rawValue:)) ?? .blue
        color = stored
        confirmed = stored
    }

    func load(_ session: Session) async {
        let before = choices
        guard let c: ColorChoice = try? await session.run({ try await $0.send("GET", "/settings") }), before == choices, let known = c.known else { return }
        confirmed = known
        show(known)
    }
    func choose(_ new: AppColor, _ session: Session) async throws {
        choices += 1
        let mine = choices
        show(new)
        do { _ = try await session.run { try await $0.data("PUT", "/settings", body: ColorChoice(color: new.rawValue)) } } catch {
            if mine == choices { failedChoice = mine; show(confirmed) }
            throw error
        }
        guard mine > confirmedChoice else { return }
        confirmed = new
        confirmedChoice = mine
        // The choice after this one already failed, so this is what the server has.
        if failedChoice == choices { show(confirmed) }
    }
    private func show(_ c: AppColor) {
        guard c != color else { return }
        color = c
        defaults.set(c.rawValue, forKey: "color")
    }
}
