import XCTest

final class QuitPolicyTests: XCTestCase {
    private func action(isARepeat: Bool = false, isOwnProcess: Bool = false, isRestartedByMacos: Bool = false,
                        secondsSinceQuitRequest: TimeInterval? = nil) -> QuitPolicy.Action {
        QuitPolicy.action(isARepeat: isARepeat, isOwnProcess: isOwnProcess, isRestartedByMacos: isRestartedByMacos,
                          secondsSinceQuitRequest: secondsSinceQuitRequest)
    }

    // MARK: - What a press does

    func testTheFirstPressAsksTheAppToQuit() {
        XCTAssertEqual(action(), .quit)
    }

    func testAPressOnAnAppAlreadyAskedKillsIt() {
        XCTAssertEqual(action(secondsSinceQuitRequest: 1), .kill)
        XCTAssertEqual(action(secondsSinceQuitRequest: 60), .kill)
    }

    /// A double tap must not kill an app that is quitting, and saving, on its own.
    func testAPressRightAfterTheRequestDoesNothing() {
        XCTAssertEqual(action(secondsSinceQuitRequest: 0), .nothing)
        XCTAssertEqual(action(secondsSinceQuitRequest: 0.99), .nothing)
    }

    func testAHeldKeyDoesNothing() {
        XCTAssertEqual(action(isARepeat: true), .nothing)
        XCTAssertEqual(action(isARepeat: true, secondsSinceQuitRequest: 5), .nothing)
        XCTAssertEqual(action(isARepeat: true, isOwnProcess: true), .nothing)
        XCTAssertEqual(action(isARepeat: true, isRestartedByMacos: true), .nothing)
    }

    func testAltTabItselfQuitsNormallyAndIsNeverKilled() {
        XCTAssertEqual(action(isOwnProcess: true), .quitOwnProcess)
        XCTAssertEqual(action(isOwnProcess: true, secondsSinceQuitRequest: 5), .quitOwnProcess)
    }

    func testAnAppMacosRestartsIsRefusedHoweverOftenItIsPressed() {
        XCTAssertEqual(action(isRestartedByMacos: true), .refuse)
        XCTAssertEqual(action(isRestartedByMacos: true, secondsSinceQuitRequest: 5), .refuse)
    }

    // MARK: - Which apps macOS restarts

    private static let finder = "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"

    private func restarts(_ job: [String: Any], _ path: String = finder) -> Bool {
        QuitPolicy.restartsAfterKill(job, executablePath: path)
    }

    /// Finder's own job file, as read on macOS 27.
    func testFindersJobRestartsIt() {
        XCTAssertTrue(restarts(["Label": "com.apple.Finder", "Program": Self.finder,
                                "KeepAlive": ["SuccessfulExit": false, "AfterInitialDemand": true]]))
    }

    func testKeepAliveTrueRestarts() {
        XCTAssertTrue(restarts(["Program": Self.finder, "KeepAlive": true]))
    }

    func testTheProgramCanBeTheFirstArgument() {
        XCTAssertTrue(restarts(["ProgramArguments": [Self.finder, "--flag"], "KeepAlive": true]))
    }

    func testAJobThatIsNotKeptAliveDoesNotRestart() {
        XCTAssertFalse(restarts(["Program": Self.finder]))
        XCTAssertFalse(restarts(["Program": Self.finder, "KeepAlive": false]))
    }

    /// Restarted only after a clean exit, which a kill is not.
    func testRestartOnlyAfterACleanExitDoesNotCount() {
        XCTAssertFalse(restarts(["Program": Self.finder, "KeepAlive": ["SuccessfulExit": true]]))
    }

    func testTheOtherConditionsDoNotCount() {
        XCTAssertFalse(restarts(["Program": Self.finder, "KeepAlive": ["PathState": ["/private/var/run/wifi": true]]]))
        XCTAssertFalse(restarts(["Program": Self.finder, "KeepAlive": ["Crashed": true]]))
    }

    func testAJobForAnotherProgramDoesNotCount() {
        XCTAssertFalse(restarts(["Program": "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock", "KeepAlive": true]))
        XCTAssertFalse(restarts(["KeepAlive": true]))
    }
}
