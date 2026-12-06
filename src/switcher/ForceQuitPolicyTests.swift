import XCTest

final class ForceQuitPolicyTests: XCTestCase {
    func testAPressKillsAnotherApp() {
        XCTAssertEqual(ForceQuitPolicy.action(isARepeat: false, isOwnProcess: false), .kill)
    }

    func testAHeldKeyKillsOnlyOnce() {
        XCTAssertEqual(ForceQuitPolicy.action(isARepeat: true, isOwnProcess: false), .nothing)
        XCTAssertEqual(ForceQuitPolicy.action(isARepeat: true, isOwnProcess: true), .nothing)
    }

    func testAltTabItselfQuitsNormally() {
        XCTAssertEqual(ForceQuitPolicy.action(isARepeat: false, isOwnProcess: true), .quitNormally)
    }
}
