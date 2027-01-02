import Foundation

/// This app's version. The commit is there when the build was given one: "1.0 (abc1234)".
func appVersion(_ info: [String: Any]?) -> String {
    guard let version = info?["CFBundleShortVersionString"] as? String else { return "–" }
    guard let commit = info?["GitCommit"] as? String, !commit.isEmpty else { return version }
    return "\(version) (\(commit.prefix(7)))"
}

struct ServerVersion: Decodable {
    /// Missing on a server from before 1.0.
    let version: String?

    /// Nil when there's nothing to show: the server is older or can't be reached.
    @MainActor static func load(_ session: Session) async -> String? {
        let answer: ServerVersion? = try? await session.run { try await $0.send("GET", "/settings") }
        return answer?.version
    }
}
