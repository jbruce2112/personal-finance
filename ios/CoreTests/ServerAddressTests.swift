import XCTest
@testable import FinanceCore

final class ServerAddressTests: XCTestCase {
    func testReachHint() throws {
        for (address, word) in ["192.168.1.20": "home", "nas": "home", "100.101.2.3": "Tailscale", "box.tail1234.ts.net": "Tailscale", "money.example.com": "internet"] {
            XCTAssertTrue(reachHint(try serverURL(address)).contains(word), address)
        }
    }
    func testServerAddress() throws {
        let ok = [
            "192.168.1.20": "http://192.168.1.20:8080", "nas:9000": "http://nas:9000", "http://nas.localdomain:8080/": "http://nas.localdomain:8080",
            "box.tail1234.ts.net": "http://box.tail1234.ts.net:8080", "100.101.2.3:8080": "http://100.101.2.3:8080", "http://10.0.0.2": "http://10.0.0.2",
            "money.example.com": "https://money.example.com", " https://money.example.com/#/plan ": "https://money.example.com", "http://[fd00::1]:8080": "http://[fd00::1]:8080",
        ]
        for (typed, url) in ok { XCTAssertEqual(try serverURL(typed).absoluteString, url, typed) }
        // Nothing public over plain HTTP, however it's written.
        for bad in ["", "http://money.example.com", "http://8.8.8.8", "http://134744072", "http://0x08080808", "http://192.168.1.20.example.com", "http://100.128.0.1", "http://user:pw@nas", "ftp://nas", "http://[2001:db8::1]"] {
            XCTAssertThrowsError(try serverURL(bad), bad)
        }
    }
    func testSavedCopies() {
        let s = Saved(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        XCTAssertNil(s.read("/cash"))
        s.write("/overview?range=1y", Data("a".utf8)); s.write("/overview?range=5y", Data("b".utf8))
        XCTAssertEqual(s.read("/overview?range=1y")?.data, Data("a".utf8))
        s.clear()
        XCTAssertNil(s.read("/overview?range=5y"))
    }

    func testSignInForm() {
        XCTAssertTrue(Credentials.canSend(address: "nas", password: "x", busy: false))
        XCTAssertFalse(Credentials.canSend(address: "nas", password: "x", busy: true))
        XCTAssertFalse(Credentials.canSend(address: "", password: "x", busy: false))
        XCTAssertFalse(Credentials.canSend(address: "nas", password: "", busy: false))
        XCTAssertEqual(Problem(kind: .offline, message: "Can’t reach your server.").signInMessage(on: .phone),
                       "Can’t reach a server at that address. Check that your phone is on your home Wi-Fi, and that Settings > Privacy & Security > Local Network allows Finances.")
        XCTAssertEqual(Problem(kind: .signedOut, message: "That password isn’t right.").signInMessage, "That password isn’t right.")
        XCTAssertEqual(Problem(message: "Something else.").signInMessage, "Something else.")
    }

    func testAddressProblems() {
        func message(_ text: String) -> String? {
            do { _ = try serverURL(text); return nil } catch { return error.localizedDescription }
        }
        XCTAssertEqual(message(""), "Enter the address you use for the web app, such as 192.168.1.20:8080.")
        XCTAssertEqual(message("ftp://nas"), "The address should start with http:// or https://.")
        XCTAssertEqual(message("http://money.example.com"), "money.example.com isn’t on your home network, so it needs https:// to keep your password private.")
    }

    func testReachHintWords() throws {
        XCTAssertEqual(reachHint(try serverURL("nas"), on: .phone), "Check that your phone is on your home Wi-Fi and that the server is on.")
        XCTAssertEqual(reachHint(try serverURL("box.tail1234.ts.net"), on: .phone), "Check that Tailscale is connected on this phone and that the server is on.")
        XCTAssertEqual(reachHint(try serverURL("money.example.com")), "Check your internet connection and that the server is on.")
    }

    func testSavedCopyNote() {
        XCTAssertEqual(Saved.note(at: Date(timeIntervalSince1970: 0)) { _ in "then" }, "Showing figures from then.")
        let at = Date(timeIntervalSince1970: 1_900_000_000)
        XCTAssertEqual(Saved.note(at: at), "Showing figures from \(at.formatted(date: .abbreviated, time: .shortened)).")
    }

    func testSavedCopyKeepsItsTime() throws {
        let s = Saved(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { s.clear() }
        s.write("/cash", Data("x".utf8))
        XCTAssertLessThan(abs(try XCTUnwrap(s.read("/cash")).at.timeIntervalSinceNow), 60)
    }
}
