import XCTest
@testable import FinanceCore

@MainActor final class VersionTests: XCTestCase {
    func testAppVersion() {
        XCTAssertEqual(appVersion(["CFBundleShortVersionString": "1.0", "GitCommit": "abcdef0123"]), "1.0 (abcdef0)")
        XCTAssertEqual(appVersion(["CFBundleShortVersionString": "1.0", "GitCommit": ""]), "1.0")
        XCTAssertEqual(appVersion(["CFBundleShortVersionString": "1.0"]), "1.0")
        XCTAssertEqual(appVersion(nil), "–")
    }

    func testServerVersion() async {
        let answers: [(FakeServer.Answer, String?)] = [
            ({ _ in reply(200, ["version": "1.1 (abcdef0)"]) }, "1.1 (abcdef0)"), ({ _ in reply(200, ["color": "teal"]) }, nil),
            ({ _ in throw URLError(.cannotConnectToHost) }, nil),
        ]
        for (answer, shown) in answers {
            let server = FakeServer(answer), version = await ServerVersion.load(phone(server).session)
            XCTAssertEqual(version, shown)
            XCTAssertEqual(server.log, ["GET /api/settings"])
        }
    }
}
