import Foundation

// queues and dedicated threads to observe background events such as keyboard inputs, or Mission Control's accessibility notifications
class BackgroundWork {
    // we use Threads when the APIs we observe require a RunLoop (e.g. CGEvent.tapCreate, AXObserverGetRunLoopSource)
    // when possible, we prefer OperationQueues
    static var inputEventsThread: BackgroundThreadWithRunLoop!
    static var missionControlThread: BackgroundThreadWithRunLoop!
    static var axSemanticsThread: BackgroundThreadWithRunLoop!

    static var repeatingKeyQueue: LabeledOperationQueue!
    static var screenshotsQueue: LabeledOperationQueue!
    static var accessibilityCommandsQueue: LabeledOperationQueue!
    static var permissionsCheckQueue: LabeledOperationQueue!
    static var permissionsSystemCallsQueue: LabeledOperationQueue!

    private static var totalPotentialThreadCount = 0
    private static let threadCountLock = NSLock()
    private static let commandSlotsLock = NSLock()
    private static var commandSlots = InFlightCap<pid_t, () -> Void>(limit: 2)

    static func preStart() {
        // we make calls to the system permissions API to know if permissions are granted, at launch and when tccd reports a change
        permissionsCheckQueue = LabeledOperationQueue("permissionsCheck", .userInteractive, 1)
        // if macOS is overwhelmed, let's reduce the pressure on it by calling permission APIs one at a time
        permissionsSystemCallsQueue = LabeledOperationQueue("permissionsSystemCalls", .userInteractive, 1)
        // `Window.init` reaches this queue (`Application.fetchAppIcon`), possibly from a discovery drained re-entrantly at launch
        screenshotsQueue = LabeledOperationQueue("screenshots", .userInteractive, 8)
    }

    static func start() {
        // calls to focus/close/minimize/etc windows
        // Each is tried once; a call that timed out is not retried, because the OS seems to execute it anyway
        accessibilityCommandsQueue = LabeledOperationQueue("axCommands", .userInteractive, 4)
        // we time key repeat on a background queue. We handle their consequence on the main-thread
        repeatingKeyQueue = LabeledOperationQueue("repeatingKey", .userInteractive, 1)
        // we listen to keyboard events on a background thread, as it's more available/reliable than the main thread
        inputEventsThread = BackgroundThreadWithRunLoop("inputDevices", .userInteractive)
        // we keep Mission Control state on a background thread. We protect reads from main-thread with an NSLock
        missionControlThread = BackgroundThreadWithRunLoop("missionControl", .userInteractive)
        // ONE runloop for every app's AXObserver, however many apps are running. Per-app runloops would put
        // the thread budget in each user's app count; per-window sources are what leaked in #5612.
        axSemanticsThread = BackgroundThreadWithRunLoop("axSemantics", .userInteractive)
    }

    /// **Run a window command (close, minimize, fullscreen, the focus verification raise) on
    /// `accessibilityCommandsQueue`, at most two per app at once.** A command against a busy app blocks its
    /// worker for up to the 1s AX messaging timeout per call (close makes two), so a few repeated commands to
    /// one beach-balling app would take all 4 workers and every other app's focus would wait behind them. One
    /// app now holds at most half of them. The focus operation itself is never capped: dismissal with focus is
    /// latency-critical, and it must not wait behind its own app's commands. `afterSeconds` delays the enqueue.
    static func addCommand(pid: pid_t, afterSeconds delay: Int = 0, _ command: @escaping () -> Void) {
        guard delay == 0 else {
            return accessibilityCommandsQueue.strongUnderlyingQueue.asyncAfter(deadline: .now() + .seconds(delay)) {
                addCommand(pid: pid, command)
            }
        }
        commandSlotsLock.lock()
        let admitted = commandSlots.admit(command, for: pid)
        commandSlotsLock.unlock()
        if admitted { runCommand(pid, command) }
    }

    private static func runCommand(_ pid: pid_t, _ command: @escaping () -> Void) {
        accessibilityCommandsQueue.addOperation {
            command()
            commandSlotsLock.lock()
            let next = commandSlots.finished(pid)
            commandSlotsLock.unlock()
            if let next { runCommand(pid, next) }
        }
    }

    /// Locked: the lazily built schedulers create their queues from whichever thread first uses them.
    static func addPotentialThreadCount(_ additionalCount: Int) {
        threadCountLock.lock()
        defer { threadCountLock.unlock() }
        totalPotentialThreadCount += additionalCount
        // a macos process has a soft limit of 64 threads. We need to be careful to don't spawn too many threads through DispatchQueues.
        // budget: BackgroundWork (18) + AXCallScheduler (20: 8+6+6) + CGSCallScheduler (4) + ProcessCallScheduler (2) = 44
        assert(totalPotentialThreadCount <= 50)
    }

    class BackgroundThreadWithRunLoop: Thread {
        /// Set in `main()` before `init` returns.
        private(set) var runLoop: CFRunLoop!
        // Thread.start() is async; we use a semaphore to make the init() sync
        private let threadStartSemaphore = DispatchSemaphore(value: 0)

        init(_ name: String, _ qos: DispatchQoS) {
            addPotentialThreadCount(1)
            super.init()
            self.name = name
            qualityOfService = qos.toQualityOfService()
            start()
            threadStartSemaphore.wait()
        }

        /// Run `block` on this thread. State owned by a RunLoop thread (`AxObserverRegistry`'s observers and
        /// health, on `axSemanticsThread`) has no lock around it, so other threads have to hop instead of
        /// touching it in place.
        func async(_ block: @escaping () -> Void) {
            CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue, block)
            CFRunLoopWakeUp(runLoop)
        }

        /// Same, after a delay. The timer is scheduled ON this thread's runloop, so the block still lands
        /// where the state it touches lives.
        ///
        /// A `CFRunLoopTimer` defaults to ZERO tolerance, i.e. it demands its own exact wakeup and the OS
        /// can't batch it with anything else. Nothing scheduled here is a deadline a user waits on — it is
        /// AX retry backoff and the 30s recovery tick, all of it aimed at apps that are already not
        /// answering — so give it the same 10% the OS applies to `dispatch_after` on its own.
        func asyncAfter(_ seconds: Double, _ block: @escaping () -> Void) {
            let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + seconds, 0, 0, 0) { _ in
                block()
            }
            CFRunLoopTimerSetTolerance(timer, seconds / 10)
            CFRunLoopAddTimer(runLoop, timer, .commonModes)
            CFRunLoopWakeUp(runLoop)
        }

        override func main() {
            Logger.debug { "Thread ready" }
            // the RunLoop is lazy; calling this initializes it
            runLoop = CFRunLoopGetCurrent()
            addDummySourceToPreventRunLoopTermination()
            threadStartSemaphore.signal()
            CFRunLoopRun()
        }

        /// Adding a no-op source keeps the RunLoop running until actual sources are added.
        /// Otherwise, it would terminate on `CFRunLoopRun()`.
        private func addDummySourceToPreventRunLoopTermination() {
            var context = CFRunLoopSourceContext()
            context.perform = { _ in }
            let source = CFRunLoopSourceCreate(nil, 0, &context)
            CFRunLoopAddSource(runLoop, source, .commonModes)
        }
    }
}

class LabeledOperationQueue: OperationQueue, @unchecked Sendable {
    let strongUnderlyingQueue: DispatchQueue

    init(_ label: String, _ qos: DispatchQoS, _ maxConcurrentOperationCount: Int) {
        strongUnderlyingQueue = DispatchQueue(label: label, qos: qos, attributes: [.concurrent])
        super.init()
        self.maxConcurrentOperationCount = maxConcurrentOperationCount
        BackgroundWork.addPotentialThreadCount(maxConcurrentOperationCount)
        self.underlyingQueue = strongUnderlyingQueue
    }

    func addOperationAfter(deadline: DispatchTime, block: @escaping () -> Void) {
        strongUnderlyingQueue.asyncAfter(deadline: deadline) {
            self.addOperation(block)
        }
    }
}
