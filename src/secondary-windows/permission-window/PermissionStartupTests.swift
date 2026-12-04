import XCTest

final class PermissionStartupTests: XCTestCase {
    /// Live state the queued actions re-read; the main queue runs only when a test drains it.
    private final class Probe {
        var complete = false
        var started = false
        var queue: [() -> Void] = []
        var calls: [String] = []

        func check() {
            PermissionStartup(isComplete: { self.complete }, hasStarted: { self.started },
                enqueue: { self.queue.append($0) },
                start: { self.started = true; self.calls.append("start") },
                showWindow: { self.calls.append("show") },
                checkAgain: { self.calls.append("checkAgain") }).check()
        }

        func drain() {
            while !queue.isEmpty { queue.removeFirst()() }
        }
    }

    func testMissingPermissionsShowTheWindow() {
        let p = Probe()
        p.check()
        XCTAssertEqual(p.calls, [], "nothing runs before the main queue does")
        p.drain()
        XCTAssertEqual(p.calls, ["show"])
    }

    func testAGrantBeforeTheQueuedWindowSuppressesIt() {
        let p = Probe()
        p.check()
        p.complete = true
        p.check()
        p.drain()
        XCTAssertEqual(p.calls, ["start"])
    }

    func testARevocationBeforeTheQueuedStartChecksAgainInsteadOfStarting() {
        let p = Probe()
        p.complete = true
        p.check()
        p.complete = false
        p.drain()
        XCTAssertEqual(p.calls, ["checkAgain"])
        XCTAssertFalse(p.started)
    }

    /// Several checks can be queued at once; the first start latches, and post-startup revocation belongs
    /// to `StartupRecovery`, not to a queued startup window.
    func testNothingQueuedRunsOnceStarted() {
        let p = Probe()
        p.check()
        p.complete = true
        p.check()
        p.check()
        p.drain()
        XCTAssertEqual(p.calls, ["start"])
        p.complete = false
        p.check()
        p.drain()
        XCTAssertEqual(p.calls, ["start"])
    }
}
