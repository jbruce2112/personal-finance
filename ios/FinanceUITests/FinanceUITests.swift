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
        type("localhost:8080", into: address)
        let password = app.secureTextFields["Password"]
        type("made-up-password", into: password)
        picture("1 Sign in")
        app.buttons["Sign in"].tap()

        skipSavingPassword(wait: 15)

        XCTAssertTrue(text("Assets").waitForExistence(timeout: 20))
        sleep(1)
        XCTAssertTrue(text("in the past year").exists)
        let about = app.buttons["New accounts in this change"]
        // On a slow machine the password sheet can come this late, and it takes the tap.
        for _ in 0..<3 where !text("with no balance before then").exists {
            skipSavingPassword(wait: 2)
            about.tap()
            _ = text("with no balance before then").waitForExistence(timeout: 5)
        }
        XCTAssertTrue(text("with no balance before then").exists)
        picture("2 Overview")
        // Closed again, because it names an account that's looked for further down.
        about.tap()
        XCTAssertTrue(text("with no balance before then").waitForNonExistence(timeout: 5))
        skipSavingPassword(wait: 1)
        let debts = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Debts'")).firstMatch
        XCTAssertFalse(debts.isSelected)
        debts.tap()
        XCTAssertTrue(debts.isSelected)
        picture("2 Overview, debts")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Net worth'")).firstMatch.tap()
        XCTAssertFalse(debts.isSelected)
        text("Update balances").tap()
        let savings = app.textFields["Balance of Emergency savings"]
        XCTAssertTrue(savings.waitForExistence(timeout: 10))
        type("24000", into: savings)
        app.buttons["Next"].tap()
        let checking = app.textFields["Balance of Everyday checking"]
        checking.typeText("5900.25")
        picture("2a Update balances")
        app.buttons["Done"].tap()
        // Going back keeps what was typed.
        app.navigationBars.buttons["Overview"].tap()
        XCTAssertTrue(text("Assets").waitForExistence(timeout: 10))
        text("Update balances").tap()
        XCTAssertTrue(savings.waitForExistence(timeout: 10))
        XCTAssertEqual(savings.value as? String, "24000")
        XCTAssertEqual(checking.value as? String, "5900.25")
        let save = app.buttons["Save 2 accounts"]
        for _ in 0..<4 where !save.exists || save.frame.maxY > app.tabBars.firstMatch.frame.minY { app.swipeUp(velocity: .slow) }
        save.tap()
        for _ in 0..<4 where !text("Saved 2 accounts").waitForExistence(timeout: 3) { app.swipeDown() }
        XCTAssertTrue(text("Saved 2 accounts").exists)
        picture("2b Updated balances")
        let rest = text("Up to date ("), edit = text("Edit holdings in Index brokerage")
        for _ in 0..<8 where !rest.exists || rest.frame.maxY > app.tabBars.firstMatch.frame.minY { app.swipeUp(velocity: .slow) }
        rest.tap()
        for _ in 0..<8 where !edit.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(edit.exists)
        picture("2b Link to holdings")
        app.navigationBars.buttons["Overview"].tap()
        XCTAssertTrue(text("Assets").waitForExistence(timeout: 10))
        let every = app.buttons["See every month"]
        for _ in 0..<6 where !every.exists || every.frame.maxY > app.tabBars.firstMatch.frame.minY { app.swipeUp(velocity: .slow) }
        every.tap()
        XCTAssertTrue(text("All of it together").waitForExistence(timeout: 10))
        sleep(1)
        picture("2c Why it changed")
        for _ in 0..<6 where !text("ACME").exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(text("ACME").exists)
        picture("2d Why it changed, details")
        app.navigationBars.buttons["Overview"].tap()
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
        XCTAssertTrue(app.buttons["Update balance"].waitForExistence(timeout: 10))
        // A new card's line starts inside the year it opens on.
        XCTAssertTrue(app.buttons["1Y"].isSelected)
        XCTAssertTrue(text("since ").exists)
        sleep(1)
        picture("3a Account over time")
        app.buttons["6M"].tap()
        XCTAssertTrue(text("in the past 6 months").waitForExistence(timeout: 10))
        app.buttons["Update balance"].tap()
        let amount = app.textFields["Amount you owe"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        type("432.10", into: amount)
        picture("4 Update balance")
        app.buttons["Save"].tap()
        XCTAssertTrue(text("$432.10").waitForExistence(timeout: 10))
        picture("5 Account")
        func row(_ amount: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS %@", amount)).firstMatch }
        let typed = row("$432.10"), fixed = row("$543.21")
        for _ in 0..<6 where !typed.exists || typed.frame.maxY > app.tabBars.firstMatch.frame.minY { app.swipeUp(velocity: .slow) }
        typed.tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        picture("5 Edit a balance")
        // At the far right, so the cursor lands after the last digit.
        amount.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        amount.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "543.21")
        app.buttons["Save"].tap()
        XCTAssertTrue(fixed.waitForExistence(timeout: 10))
        XCTAssertFalse(typed.exists)
        fixed.tap()
        XCTAssertTrue(app.buttons["Delete balance"].waitForExistence(timeout: 5))
        app.buttons["Delete balance"].tap()
        let sure = row("Delete the balance from")
        XCTAssertTrue(sure.waitForExistence(timeout: 5))
        sure.tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 10))
        XCTAssertTrue(fixed.waitForNonExistence(timeout: 10))

        // Paying off a loan offers to close it.
        app.navigationBars.buttons["Overview"].tap()
        let loan = text("Home loan")
        for _ in 0..<6 where !loan.exists || loan.frame.maxY > app.tabBars.firstMatch.frame.minY { app.swipeUp(velocity: .slow) }
        loan.tap()
        XCTAssertTrue(text("Next payment").waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Mark as closed"].exists)
        app.buttons["Update balance"].tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        type("0", into: amount)
        app.buttons["Save"].tap()
        let close = app.buttons["Mark as closed"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        picture("5a Paid off")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10))
        XCTAssertTrue(text("closed").exists)

        app.tabBars.buttons["Retirement"].tap()
        XCTAssertTrue(text("your goal").waitForExistence(timeout: 10))
        sleep(1)
        picture("6 Retirement")
        for _ in 0..<4 where !text("Too early to tell").exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(text("Too early to tell").exists)
        app.swipeUp(velocity: .slow)
        picture("6a On track")
        for _ in 0..<4 where !text("Your goal at other returns").exists { app.swipeUp() }
        XCTAssertTrue(text("15% a year").exists)
        picture("7 Retirement figures")
        app.tabBars.buttons["Cash plan"].tap()
        XCTAssertTrue(text("Lowest point").waitForExistence(timeout: 10))
        sleep(1)
        picture("7a Cash plan")
        // Late in the year the app opens on the next one, where no real balance can be entered yet.
        let year = String(Calendar.current.component(.year, from: .now))
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Year'")).firstMatch.tap()
        let this = app.buttons[year].firstMatch
        XCTAssertTrue(this.waitForExistence(timeout: 5))
        this.tap()
        let enter = app.buttons["Compare with your real balance"]
        for _ in 0..<6 where !enter.exists || enter.frame.maxY > app.tabBars.firstMatch.frame.minY { app.swipeUp(velocity: .slow) }
        enter.tap()
        let real = app.textFields["Real balance"]
        XCTAssertTrue(real.waitForExistence(timeout: 5))
        type("9876", into: real)
        picture("7b Real balance")
        app.buttons["Save"].tap()
        XCTAssertTrue(real.waitForNonExistence(timeout: 10))
        for _ in 0..<12 where !text("Plan said").exists { app.swipeUp() }
        XCTAssertTrue(text("$9,876").exists)
        picture("7c Cash events")

        XCTAssertFalse(app.tabBars.buttons["More"].exists)
        app.tabBars.buttons["Investments"].tap()
        XCTAssertTrue(text("VTI").waitForExistence(timeout: 10))
        picture("8 Investments")
        let slice = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'VTI'")).firstMatch
        for _ in 0..<4 where !slice.exists || slice.frame.maxY > app.tabBars.firstMatch.frame.minY { app.swipeUp(velocity: .slow) }
        slice.tap()
        XCTAssertTrue(slice.isSelected)
        picture("8a Investments, one picked")
        let broker = text("3 holdings")
        for _ in 0..<8 where !broker.exists || broker.frame.maxY > app.tabBars.firstMatch.frame.minY { app.swipeUp(velocity: .slow) }
        picture("8b Investment accounts")
        broker.tap()
        XCTAssertTrue(app.buttons["Update balance"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["Index brokerage"].exists)
        app.navigationBars.buttons["Investments"].tap()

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
        XCTAssertTrue(app.buttons["Update balance"].waitForExistence(timeout: 10))
        app.buttons["Update balance"].tap()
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
        app.navigationBars.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Blue"].isSelected)
        app.buttons["Purple"].tap()
        XCTAssertTrue(app.buttons["Purple"].isSelected)
        XCTAssertFalse(app.buttons["Blue"].isSelected)
        picture("9b Settings")
        app.navigationBars.buttons["Overview"].tap()
        XCTAssertTrue(text("Assets").waitForExistence(timeout: 10))
        sleep(1)
        picture("9c Purple")
        // The server kept it.
        app.terminate(); app.launch()
        XCTAssertTrue(text("Assets").waitForExistence(timeout: 20))
        app.navigationBars.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["Purple"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Purple"].isSelected)
        app.buttons["Sign out"].firstMatch.tap()
        let confirm = app.buttons["Sign out and clear"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(address.waitForExistence(timeout: 10))
    }

    /// On a slow machine the first tap can come before the screen takes it, so tap until the box has the cursor.
    @MainActor private func type(_ s: String, into box: XCUIElement) {
        for _ in 0..<4 {
            box.tap()
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: box)
            if XCTWaiter.wait(for: [ready], timeout: 8) == .completed { break }
        }
        box.typeText(s)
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
