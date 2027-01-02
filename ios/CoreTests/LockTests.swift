import XCTest
@testable import FinanceCore

@MainActor final class LockTests: XCTestCase {
    private var asked: [String] = []
    private var answer = true
    private var keyboardPutAway = 0

    private func makeLock(_ defaults: UserDefaults) -> Lock {
        Lock(defaults: defaults, prompt: { self.asked.append($0); return self.answer }, putAwayKeyboard: { self.keyboardPutAway += 1 })
    }
    private func lockedPhone() -> (Lock, UserDefaults) {
        let defaults = freshDefaults()
        defaults.set(true, forKey: "lock")
        return (makeLock(defaults), defaults)
    }

    func testOffByDefault() async {
        let lock = makeLock(freshDefaults())
        XCTAssertFalse(lock.isOn)
        XCTAssertFalse(lock.isLocked)
        lock.lock()
        XCTAssertFalse(lock.isLocked)
        XCTAssertEqual(keyboardPutAway, 0)
        await lock.unlockIfNeeded(isActive: true)
        XCTAssertEqual(asked, [])
    }

    func testTurningOnAsksFirst() async {
        let defaults = freshDefaults(), lock = makeLock(defaults)
        answer = false
        await lock.set(true)
        XCTAssertFalse(lock.isOn)
        XCTAssertFalse(defaults.bool(forKey: "lock"))
        answer = true
        await lock.set(true)
        XCTAssertTrue(lock.isOn)
        XCTAssertFalse(lock.isLocked)
        XCTAssertTrue(defaults.bool(forKey: "lock"))
        XCTAssertTrue(makeLock(defaults).isOn)
        XCTAssertEqual(asked, ["Turn on the lock", "Turn on the lock"])
    }

    func testTurningOffAsksFirst() async {
        let (lock, defaults) = lockedPhone()
        answer = false
        await lock.set(false)
        XCTAssertTrue(lock.isOn)
        XCTAssertTrue(defaults.bool(forKey: "lock"))
        answer = true
        await lock.set(false)
        XCTAssertFalse(lock.isOn)
        XCTAssertFalse(defaults.bool(forKey: "lock"))
        XCTAssertEqual(asked, ["Turn off the lock", "Turn off the lock"])
    }

    func testStartsLockedAndUnlocks() async {
        let (lock, _) = lockedPhone()
        XCTAssertTrue(lock.isOn)
        XCTAssertTrue(lock.isLocked)
        answer = false
        await lock.unlock()
        XCTAssertTrue(lock.isLocked)
        answer = true
        await lock.unlock()
        XCTAssertFalse(lock.isLocked)
        XCTAssertEqual(asked, ["Unlock your finances", "Unlock your finances"])
    }

    func testLocksAgain() async {
        let (lock, _) = lockedPhone()
        await lock.unlock()
        lock.lock()
        XCTAssertTrue(lock.isLocked)
        XCTAssertEqual(keyboardPutAway, 1)
    }

    func testAsksByItselfOnlyWhenActiveAndLocked() async {
        let (lock, _) = lockedPhone()
        await lock.unlockIfNeeded(isActive: false)
        XCTAssertEqual(asked, [])
        await lock.unlockIfNeeded(isActive: true)
        XCTAssertEqual(asked, ["Unlock your finances"])
        XCTAssertFalse(lock.isLocked)
        await lock.unlockIfNeeded(isActive: true)
        XCTAssertEqual(asked.count, 1)
    }

    func testOnePromptAtATime() async {
        let defaults = freshDefaults()
        defaults.set(true, forKey: "lock")
        var lock: Lock!
        var prompts = 0
        lock = Lock(defaults: defaults, prompt: { _ in
            prompts += 1
            if prompts == 1 {
                await lock.unlock()
                await lock.set(false)
                XCTAssertTrue(lock.isOn)
                XCTAssertTrue(lock.isLocked)
            }
            return true
        }, putAwayKeyboard: {})
        await lock.unlock()
        XCTAssertEqual(prompts, 1)
        XCTAssertFalse(lock.isLocked)
        // Once it has closed, the next one opens.
        await lock.set(false)
        XCTAssertEqual(prompts, 2)
        XCTAssertFalse(lock.isOn)
    }

    func testCovers() async {
        let off = makeLock(freshDefaults())
        XCTAssertFalse(off.covers(isActive: true))
        XCTAssertFalse(off.covers(isActive: false))
        let (lock, _) = lockedPhone()
        XCTAssertTrue(lock.covers(isActive: true))
        XCTAssertTrue(lock.covers(isActive: false))
        await lock.unlock()
        XCTAssertFalse(lock.covers(isActive: true))
        XCTAssertTrue(lock.covers(isActive: false))
        // Locked but off can't be reached: turning it off needs the screen, which is covered.
    }

    func testComingBack() {
        var away = TimeAway()
        XCTAssertFalse(away.reloads(isActive: true, isBackground: false), "at launch")
        XCTAssertFalse(away.reloads(isActive: false, isBackground: false))
        XCTAssertFalse(away.reloads(isActive: true, isBackground: false), "inactive, then back")
        XCTAssertFalse(away.reloads(isActive: false, isBackground: false))
        XCTAssertFalse(away.reloads(isActive: false, isBackground: true))
        XCTAssertFalse(away.reloads(isActive: false, isBackground: false))
        XCTAssertTrue(away.reloads(isActive: true, isBackground: false), "after time away")
        XCTAssertFalse(away.reloads(isActive: true, isBackground: false), "only once")
    }
}
