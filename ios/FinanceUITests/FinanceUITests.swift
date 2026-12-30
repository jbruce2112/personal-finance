import XCTest

/// Walks through the app against a server filled by seed.mjs, and keeps a picture of each screen.
final class FinanceUITests: XCTestCase {
    private let app = XCUIApplication()

    @MainActor func testWalkthrough() throws {
        // A run is slow and costs money, so let one show everything that's broken.
        continueAfterFailure = true
        XCUIDevice.shared.appearance = .light
        app.launch()

        let address = app.textFields["Server address"]
        XCTAssertTrue(address.waitForExistence(timeout: 30))
        address.tap(); address.typeText("localhost:8080")
        let password = app.secureTextFields["Password"]
        password.tap(); password.typeText("made-up-password")
        picture("1 Sign in")
        app.buttons["Sign in"].tap()

        skipSavingPassword(wait: 15)

        XCTAssertTrue(text("Assets").waitForExistence(timeout: 20))
        sleep(1)
        picture("2 Overview")
        app.swipeUp()
        picture("3 Accounts")
        let card = text("Travel card")
        // Rows load as they scroll in, and one behind the tab bar can't be tapped.
        for _ in 0..<6 where !card.exists || card.frame.maxY > app.tabBars.firstMatch.frame.minY {
            // On a slow machine the password sheet can come this late, and it takes the swipes.
            skipSavingPassword(wait: 1)
            app.swipeUp(velocity: .slow)
        }
        card.tap()
        XCTAssertTrue(text("Balance history").waitForExistence(timeout: 10))
        app.buttons["Add a balance"].tap()
        let amount = app.textFields["Amount you owe"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        amount.tap(); amount.typeText("432.10")
        picture("4 Add a balance")
        app.buttons["Save"].tap()
        XCTAssertTrue(text("$432.10").waitForExistence(timeout: 10))
        picture("5 Account")

        app.tabBars.buttons["Plan"].tap()
        XCTAssertTrue(text("Steady saving").waitForExistence(timeout: 10))
        sleep(1)
        picture("6 Plan")
        app.swipeUp()
        picture("7 Goals")
        app.tabBars.buttons["Retirement"].tap()
        XCTAssertTrue(text("your full goal").waitForExistence(timeout: 10))
        sleep(1)
        picture("7r Retirement")
        for _ in 0..<4 where !text("Full goal at other returns").exists { app.swipeUp() }
        XCTAssertTrue(text("15% a year").exists)
        picture("7s Retirement figures")
        app.tabBars.buttons["Cash"].tap()
        XCTAssertTrue(text("Lowest point").waitForExistence(timeout: 10))
        sleep(1)
        picture("7a Cash plan")
        // Late in the year the app opens on the next one, where no real balance can be entered yet.
        let year = String(Calendar.current.component(.year, from: .now))
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Year'")).firstMatch.tap()
        let this = app.buttons[year].firstMatch
        XCTAssertTrue(this.waitForExistence(timeout: 5))
        this.tap()
        let enter = app.buttons["Enter a real balance"]
        for _ in 0..<6 where !enter.exists || enter.frame.maxY > app.tabBars.firstMatch.frame.minY { app.swipeUp(velocity: .slow) }
        enter.tap()
        let real = app.textFields["Real balance"]
        XCTAssertTrue(real.waitForExistence(timeout: 5))
        real.tap(); real.typeText("9876")
        picture("7b Real balance")
        app.buttons["Save"].tap()
        XCTAssertTrue(real.waitForNonExistence(timeout: 10))
        for _ in 0..<12 where !text("Plan said").exists { app.swipeUp() }
        XCTAssertTrue(text("$9,876").exists)
        picture("7c Cash events")

        app.tabBars.buttons["More"].tap()
        XCTAssertTrue(app.buttons["Holdings"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Holdings"].firstMatch.tap()
        XCTAssertTrue(text("VTI").waitForExistence(timeout: 10))
        picture("8 Holdings")

        XCUIDevice.shared.appearance = .dark
        app.tabBars.buttons["Overview"].tap()
        sleep(1)
        picture("9 Dark")

        // The lock covers a form that was left open, too.
        app.terminate()
        app.launchArguments = ["-lock", "YES", "-startUnlocked"]
        app.launch()
        XCTAssertTrue(text("Assets").waitForExistence(timeout: 20))
        for _ in 0..<6 where !card.exists || card.frame.maxY > app.tabBars.firstMatch.frame.minY { app.swipeUp(velocity: .slow) }
        card.tap()
        XCTAssertTrue(app.buttons["Add a balance"].waitForExistence(timeout: 10))
        app.buttons["Add a balance"].tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        // The rest of the app has an Unlock button too, under the form, so look for one that can be tapped.
        let unlocks = app.buttons.matching(identifier: "Unlock")
        XCTAssertTrue(unlocks.firstMatch.waitForExistence(timeout: 10))
        var tappable = false
        for _ in 0..<5 where !tappable { sleep(1); tappable = unlocks.allElementsBoundByIndex.contains { $0.isHittable } }
        picture("9a Locked form")
        for b in unlocks.allElementsBoundByIndex + [amount] where b.exists { print("Locked form:", b.label, b.frame, b.isHittable) }
        XCTAssertTrue(tappable)
        XCTAssertFalse(amount.isHittable)

        // The sign-in is kept across launches.
        app.terminate(); app.launchArguments = []; app.launch()
        XCTAssertTrue(text("Assets").waitForExistence(timeout: 20))
        app.tabBars.buttons["More"].tap()
        XCTAssertTrue(app.buttons["Settings"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Settings"].firstMatch.tap()
        app.buttons["Sign out"].firstMatch.tap()
        let confirm = app.buttons["Sign out and clear"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(address.waitForExistence(timeout: 10))
    }

    /// iOS offers to save the password, on a sheet that covers the app.
    @MainActor private func skipSavingPassword(wait: TimeInterval) {
        let notNow = app.buttons["Not Now"]
        guard notNow.waitForExistence(timeout: wait) else { return }
        // A tap while the sheet is still sliding in does nothing.
        for _ in 0..<5 where notNow.exists { sleep(1); notNow.tap(); _ = notNow.waitForNonExistence(timeout: 3) }
        XCTAssertFalse(notNow.exists)
    }

    /// Says what was on screen when a step failed.
    @MainActor override func tearDown() async throws {
        if let run = testRun, run.failureCount > 0 { print(app.debugDescription) }
    }

    /// Rows read as one label for VoiceOver, so look for the words inside it.
    @MainActor private func text(_ s: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", s)).firstMatch
    }
    @MainActor private func picture(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
