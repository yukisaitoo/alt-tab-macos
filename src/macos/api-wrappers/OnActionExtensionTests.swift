import XCTest
import Cocoa

final class OnActionExtensionTests: XCTestCase {
    /// AppKit fires the action as `[target performSelector:action withObject:sender]`, and `NSControl.target`
    /// is not retained, so this also pins that the associated object keeps the wrapper alive.
    func testActionFiresTheClosureWithTheSender() {
        let control = NSControl()
        var receivedSender: AnyObject?
        autoreleasepool { control.onAction = { receivedSender = $0 } }
        _ = control.target?.perform(control.action!, with: control)
        XCTAssertTrue(receivedSender === control)
    }

    func testAssignmentReplacesAndNilClears() {
        let control = NSControl()
        var calls = [String]()
        control.onAction = { _ in calls.append("first") }
        control.onAction = { _ in calls.append("second") }
        _ = control.target?.perform(control.action!, with: control)
        XCTAssertEqual(calls, ["second"])
        control.onAction = nil
        XCTAssertNil(control.target)
        XCTAssertNil(control.action)
        XCTAssertNil(control.onAction)
    }
}
