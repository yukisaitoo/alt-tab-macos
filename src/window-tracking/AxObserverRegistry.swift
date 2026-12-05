import Cocoa
import ApplicationServices

/// **One `AXObserver` per live process generation, and nothing per window.**
///
/// An observer created for a pid and subscribed on the APPLICATION element receives the descendant window
/// notifications this needs. Per-window observers are therefore redundant, and orphaned per-window runloop
/// sources caused #5612's reported 399 GB virtual-memory growth. The observer count here is one per eligible
/// process and is independent of how many windows that process has.
///
/// This provider contributes the app-side story: focus, titles, tab groups, and AX-node creation/end. An AX
/// edge may prompt discovery or reconciliation, but WindowServer evidence still admits and physically retires
/// surfaces. An AX failure must not remove a window, block another process, or delay the first frame.
///
/// Results feed `AttentionDriver`, which is what turns them into a window order.
///
/// Threading: `observers` and `health` belong to `BackgroundWork.axSemanticsThread` and are only touched
/// there. Callbacks arrive on that thread and hand any IPC to `AXCallScheduler`, so a wedged app stalls its
/// own bounded call and not the runloop every other app's notifications arrive on.
class AxObserverRegistry {
    static let shared = AxObserverRegistry()

    private var observers = [pid_t: ObserverEntry]()
    private var health = AxObserverHealthState()
    private var recoveryTickArmed = false
    /// The pids whose observer currently holds a live `titleChanged` subscription. `health` belongs to the
    /// AX thread, but the decision "may this window's title read be skipped" is taken on main, on the event
    /// path, so the one bit main needs is mirrored here. An app missing from it is simply read the old way,
    /// which is why losing an entry can never lose a title.
    private static let titleCapablePids = ConcurrentMap<pid_t, Bool>()

    private static let destroyCorrelations = ConcurrentMap<pid_t, AxDestroyCorrelation>()

    /// **The join `AXUIElementDestroyed` needs.** Its element is dead by callback time, so it cannot be asked
    /// its wid — but `CFEqual` recognises it against the element AltTab cached for the window when it was
    /// discovered, locally, in ~30ns and with no IPC. Mirrored off `Window.axUiElement`, which is main-owned,
    /// because the callback arrives on the AX thread.
    /// An entry going missing costs only the signal: an unmatched destroy is dropped, and removal falls back
    /// to the WindowServer's order-out.
    private static let trackedElements = ConcurrentMap<pid_t, [CGWindowID: AXUIElement]>()

    /// Whether this app pushes its title changes, so a title-only AX read for one of its windows is work
    /// the notification has already done (`Applications.refreshWindowTitleAndTabs`).
    static func deliversTitles(_ pid: pid_t) -> Bool {
        titleCapablePids.withLock { $0[pid] != nil }
    }

    static func shouldProbeAfterOrderOut(pid: pid_t, wid: CGWindowID, at: TimeInterval) -> Bool {
        destroyCorrelations.withLock { map in
            var correlation = map[pid] ?? AxDestroyCorrelation()
            let verdict = correlation.shouldProbe(wid, at: at)
            map[pid] = correlation
            return verdict
        }
    }

    private static func noteDestroy(pid: pid_t, wid: CGWindowID, at: TimeInterval) {
        destroyCorrelations.withLock { map in
            var correlation = map[pid] ?? AxDestroyCorrelation()
            correlation.note(wid, at: at)
            map[pid] = correlation
        }
    }

    /// Called from main whenever a window's cached element is set or replaced (`Window.init`,
    /// `Window.rebindAxElement`), and with `nil` when the window leaves the model.
    static func noteTrackedElement(pid: pid_t, wid: CGWindowID, element: AXUIElement?) {
        trackedElements.withLock { map in
            if let element {
                map[pid, default: [:]][wid] = element
            } else {
                map[pid]?.removeValue(forKey: wid)
                if map[pid]?.isEmpty == true { map[pid] = nil }
            }
        }
    }

    static func forgetTrackedElements(pid: pid_t) {
        trackedElements.withLock { $0[pid] = nil }
        nonWindowElements.withLock { $0[pid] = nil }
    }

    /// Elements that answered a non-window role to a title notification, per pid, so the next delivery from
    /// the same element costs nothing. The subscription is on the application element, and a web page with a
    /// live timer retitles one `AXStaticText` several times a second: measured 88 of 100 deliveries from a
    /// single element over 45s of one idle Chrome window, each paying two round trips to learn it was not
    /// the window. A descendant never becomes a window (an `AXUIElementID` is not reused within a process),
    /// so the verdict holds for the process's life; dropped with `forgetTrackedElements`.
    ///
    /// Bounded and FIFO, so a page that re-creates its nodes cannot grow it without limit: it keeps the 32 most
    /// recently learned descendants, and an evicted one is learned again with one read.
    private static let nonWindowElements = ConcurrentMap<pid_t, [AXUIElement]>()
    private static let nonWindowElementsCapacity = 32

    private static func isKnownNonWindow(_ element: AXUIElement, pid: pid_t) -> Bool {
        nonWindowElements.withLock { $0[pid]?.contains { CFEqual($0, element) } ?? false }
    }

    private static func noteNonWindow(_ element: AXUIElement, pid: pid_t) {
        nonWindowElements.withLock { map in
            var elements = map[pid] ?? []
            elements.append(element)
            if elements.count > nonWindowElementsCapacity { elements.removeFirst() }
            map[pid] = elements
        }
    }

    /// Which tracked window this dead element was. A linear `CFEqual` scan over one app's windows: no IPC, so
    /// a delivery naming a sub-element (the common case, and the whole of Finder's 16-in-a-millisecond
    /// bursts) costs a few hundred nanoseconds and stops here.
    private static func trackedWid(of element: AXUIElement, pid: pid_t) -> CGWindowID? {
        trackedElements.withLock { map in
            map[pid]?.first { CFEqual($0.value, element) }?.key
        }
    }

    /// Does this window already have a cached element? The mirror is written on every transition of
    /// `Window.axUiElement` (init, rebind, removal), so an entry means yes. ADVISORY ONLY: it is read off
    /// main, where the model may have moved on, and `Applications.applyObservedElement` re-checks the real
    /// thing. Being behind costs one main hop that gets rejected there; being ahead costs nothing, since a
    /// window the model no longer holds is one that hop would have rejected anyway.
    private static func hasTrackedElement(pid: pid_t, wid: CGWindowID) -> Bool {
        trackedElements.withLock { $0[pid]?[wid] != nil }
    }

    private struct ObserverEntry {
        let process: ProcessGeneration
        let observer: AXObserver
        let element: AXUIElement
        let observerGeneration: UInt64
    }

    /// AltTab's own process is excluded: a same-process AX read runs AppKit on the CALLING thread, and this
    /// provider's whole point is to do that work off-main. `AXUIElement.onCorrectThread` exists for the reads
    /// we cannot avoid; an observer we can simply not create.
    func processStarted(_ pid: pid_t) {
        guard pid != AXUIElement.currentProcessPid else { return }
        let process = ProcessGeneration(pid: pid, generation: AttentionEngine.generation(of: pid))
        onAxThread { self.register(process) }
    }

    /// **Generation-checked.** Called both from the explicit quit path and from `Application.deinit`, and a
    /// deinit can land AFTER a replacement process has already registered under the reused pid. Tearing down
    /// by pid alone would then kill the live observer of the new process.
    func processExited(_ pid: pid_t, generation: UInt64) {
        onAxThread {
            guard self.health.entries[pid]?.process.generation == generation else { return }
            self.teardown(pid)
        }
    }

    /// Bounded re-probe triggers. A timer changes HEALTH only: it can start a subscription attempt, and it
    /// can never turn an ambiguous WindowServer event into focus.
    func recover(_ pid: pid_t, _ trigger: AxRecoveryTrigger) {
        onAxThread { self.recoverOnAxThread(pid, trigger) }
    }

    private func recoverOnAxThread(_ pid: pid_t, _ trigger: AxRecoveryTrigger) {
        guard let process = health.entries[pid]?.process else { return }
        guard observers[pid] != nil else { return startObserverCreation(process) }
        guard AxObserverHealth.reduce(&health, .recover(process, at: Self.now())) == .recoveryStarted else { return }
        Logger.debug { "axobs pid=\(pid) recovering (\(trigger))" }
        subscribeAll(process)
        publishHealth(process)
    }

    /// **The sparse recovery tick.** Every other trigger needs something to happen — an activation, a wake,
    /// an unlock. An app that was wedged and quietly starts answering again causes none of them, so without a
    /// tick it stays quarantined until the user happens to activate it. It is armed only while something
    /// waits out a cooldown (`awaitsRecovery`): with every app healthy, nothing wakes the CPU for it.
    func startRecoveryTicks() {
        onAxThread { self.armRecoveryTickIfNeeded() }
    }

    /// AX thread only, like `recoveryTickArmed`.
    private func armRecoveryTickIfNeeded() {
        guard !recoveryTickArmed, health.awaitsRecovery else { return }
        recoveryTickArmed = true
        BackgroundWork.axSemanticsThread?.asyncAfter(Self.recoveryTickInterval) {
            self.recoveryTickArmed = false
            self.recoverAll(.recoveryTick)
            self.onAxThread { self.armRecoveryTickIfNeeded() }
        }
    }

    /// A BACKSTOP, not the retry driver: every cooldown schedules its own expiry (`scheduleRetry`), and this
    /// only catches an entry whose timer was lost. Matched to the sparse cooldown, because a shorter tick
    /// only asks a silent app more often for the same answer, and every ask is an AX call to a process that
    /// is not listening.
    private static let recoveryTickInterval = Double(AxObserverRetryPolicy.default.sparseCooldown) / 1_000_000_000

    /// Every process at once, for a system-wide event. Cheap: `.recover` refuses anything not in an expired
    /// cooldown, so a wake costs one pass over the table and a subscription attempt only where one is owed.
    func recoverAll(_ trigger: AxRecoveryTrigger) {
        onAxThread {
            for pid in self.health.entries.keys { self.recoverOnAxThread(pid, trigger) }
        }
    }

    // MARK: registration

    private func register(_ process: ProcessGeneration) {
        let decision = AxObserverHealth.reduce(&health, .processStarted(process))
        if case let .processGenerationReplaced(previous) = decision {
            releaseObserver(previous.pid)
            Self.forgetTrackedElements(pid: previous.pid)
            Self.destroyCorrelations.withLock { $0[previous.pid] = nil }
        }
        guard decision != .duplicateProcess else { return }
        startObserverCreation(process)
    }

    private func startObserverCreation(_ process: ProcessGeneration) {
        let decision = AxObserverHealth.reduce(&health, .beginObserverCreation(process, at: Self.now()))
        guard case let .observerCreationStarted(generation) = decision else { return }
        createObserver(process, generation: generation)
    }

    private func createObserver(_ process: ProcessGeneration, generation: UInt64) {
        let entry = makeObserver(process, generation: generation)
        let decision = AxObserverHealth.reduce(&health, .observerCreationResult(process,
            observerGeneration: generation, succeeded: entry != nil, at: Self.now()))
        guard let entry, decision == .observerReady else {
            if case let .observerCreationRetry(at) = decision { scheduleObserverCreationRetry(process, at) }
            publishHealth(process)
            return
        }
        observers[process.pid] = entry
        installSource(entry)
        subscribeAll(process)
        publishHealth(process)
    }

    /// The observer is checked, never force-unwrapped: `AXObserverCreate` does return nil, for a process
    /// that is already gone.
    private func makeObserver(_ process: ProcessGeneration, generation: UInt64) -> ObserverEntry? {
        var observer: AXObserver?
        guard AXObserverCreate(process.pid, Self.callback, &observer) == .success, let observer else { return nil }
        return ObserverEntry(process: process, observer: observer,
            element: AXUIElementCreateApplication(process.pid), observerGeneration: generation)
    }

    private func scheduleObserverCreationRetry(_ process: ProcessGeneration,
                                               _ deadline: MonotonicTimestamp) {
        armRecoveryTickIfNeeded()
        BackgroundWork.axSemanticsThread?.asyncAfter(Self.delay(until: deadline)) {
            self.startObserverCreation(process)
        }
    }

    /// **`.commonModes`, and added once per fresh observer** (each comes from `makeObserver`). A source added
    /// in the default mode alone stops delivering while a scroll or a menu tracking loop is up.
    private func installSource(_ entry: ObserverEntry) {
        guard let runLoop = BackgroundWork.axSemanticsThread?.runLoop else { return }
        CFRunLoopAddSource(runLoop, AXObserverGetRunLoopSource(entry.observer), .commonModes)
    }

    /// Deliberately narrow. `kAXFocusedUIElementChanged` is NOT here and must never be: subscribing to it
    /// harmed JetBrains-derived apps, LibreOffice and MATLAB.
    private func subscribeAll(_ process: ProcessGeneration) {
        for capability in AxNotificationCapability.allCases {
            subscribe(process, capability)
        }
    }

    private func subscribe(_ process: ProcessGeneration, _ capability: AxNotificationCapability) {
        let begun = AxObserverHealth.reduce(&health, .beginSubscription(process, capability))
        guard case let .subscriptionStarted(observerGeneration) = begun,
              let entry = observers[process.pid], entry.process == process else { return }
        let refcon = Self.packRefcon(pid: process.pid, observerGeneration: observerGeneration)
        AXCallScheduler.shared.schedule(key: "axobs-\(process.pid)-\(capability.logName)",
                                        context: "axSemantics", pid: process.pid) {
            let result = entry.element.addNotification(entry.observer, capability.notificationName, refcon)
            if result != .success && result != .notificationAlreadyRegistered {
                Logger.debug { "axobs pid=\(process.pid) \(capability.logName) refused \(result.rawValue)" }
            }
            self.onAxThread {
                self.applySubscriptionResult(process, observerGeneration, capability, Self.error(from: result))
            }
        }
    }

    private func applySubscriptionResult(_ process: ProcessGeneration, _ observerGeneration: UInt64,
                                         _ capability: AxNotificationCapability,
                                         _ error: AxObserverError?) {
        let hadAnswered = health.entry(for: process)?.hasAnswered ?? false
        let decision = AxObserverHealth.reduce(&health, .subscriptionResult(process,
            observerGeneration: observerGeneration, capability, error: error, at: Self.now()))
        publishHealth(process)
        // **Rescan when an app STARTS ANSWERING, not when we ask it to.** An app that is permanently silent
        // is asked again on every sparse retry, and firing a whole-machine rescan per attempt cost 903 of
        // them in 55 minutes of ordinary use — measured, with six such apps on the machine. A rescan is only
        // owed the first time a process answers (`AxProcessObserverHealth.hasAnswered`): that is the moment
        // its windows may be acquirable at last. An observer rebuild re-subscribes an app already answering.
        if !hadAnswered, decision == .capabilitySubscribed {
            DispatchQueue.main.async {
                // The rescan is owed a fresh surface budget or it cannot act on what this moment just
                // taught it: the inventory sweep's give-up is keyed to the app's window set, so the
                // verdicts it reached while this process was silent would refuse this very pass, and the
                // app would keep its icon placeholder for as long as it keeps its window set still (#6031).
                Applications.forgetAcquisitionFailures(pid: process.pid)
                Applications.manuallyRefreshAllWindows()
            }
        }
        switch decision {
        case let .retryScheduled(at): scheduleRetry(process, at)
        case .observerRebuildRequired, .observerRebuildDeferred: rebuild(process, decision)
        default: break
        }
    }

    /// The retry budget lives in the pure policy; this only obeys the deadline it returned.
    ///
    /// **The cooldown has to be RELEASED before another attempt is possible.** A capability sitting in
    /// `.cooldown` refuses `beginSubscription`, so this goes through `.recover` rather than calling
    /// `subscribe` directly.
    private func scheduleRetry(_ process: ProcessGeneration, _ deadline: MonotonicTimestamp) {
        armRecoveryTickIfNeeded()
        BackgroundWork.axSemanticsThread?.asyncAfter(Self.delay(until: deadline)) {
            guard AxObserverHealth.reduce(&self.health, .recover(process, at: Self.now())) == .recoveryStarted
            else { return }
            self.subscribeAll(process)
            self.publishHealth(process)
        }
    }

    /// An element that outlived its window (Electron and Zoom replace one without sending a destroy) makes
    /// every later call return `.invalidUIElement`. The cure is a new observer generation, not a retry; the
    /// policy decides whether it is created now or after a cooldown.
    private func rebuild(_ process: ProcessGeneration, _ decision: AxObserverHealthDecision) {
        releaseObserver(process.pid)
        dropQueuedSubscriptions(process.pid)
        if case let .observerRebuildRequired(generation) = decision { createObserver(process, generation: generation) }
        if case let .observerRebuildDeferred(until) = decision { scheduleObserverCreationRetry(process, until) }
    }

    /// The old observer's subscription calls not yet started would message the app through a released
    /// observer, holding the pid's scheduler slots, for results the generation check then ignores.
    private func dropQueuedSubscriptions(_ pid: pid_t) {
        AXCallScheduler.shared.removeEntries(withPrefix: "axobs-\(pid)-")
    }

    // MARK: teardown

    /// **Synchronous invalidation.** The runloop source is removed explicitly rather than left to the
    /// observer's deallocation: orphaned sources are what leaked in #5612, and a source still installed keeps
    /// delivering into a generation that no longer exists.
    private func teardown(_ pid: pid_t) {
        guard let process = health.entries[pid]?.process else { return }
        _ = AxObserverHealth.reduce(&health, .teardown(process))
        releaseObserver(pid)
        dropQueuedSubscriptions(pid)
        Self.forgetTrackedElements(pid: pid)
        Self.destroyCorrelations.withLock { $0[pid] = nil }
    }

    private static func setTitleCapability(_ pid: pid_t, _ delivers: Bool) {
        titleCapablePids.withLock { $0[pid] = delivers ? true : nil }
    }

    private func releaseObserver(_ pid: pid_t) {
        Self.setTitleCapability(pid, false)
        guard let entry = observers.removeValue(forKey: pid) else { return }
        guard let runLoop = BackgroundWork.axSemanticsThread?.runLoop else { return }
        CFRunLoopRemoveSource(runLoop, AXObserverGetRunLoopSource(entry.observer), .commonModes)
    }

    // MARK: callbacks

    private static let callback: AXObserverCallback = { _, element, notification, refcon in
        guard let (pid, observerGeneration) = unpackRefcon(refcon),
              let capability = AxNotificationCapability(notificationName: notification as String) else { return }
        shared.handle(pid, observerGeneration, capability, element)
    }

    /// Runs on the observer thread. It makes no AX call itself: each edge's reads go to `AXCallScheduler`, so a
    /// wedged app cannot hold this runloop. What each edge reads is on `refreshTitle`, `windowCreated`,
    /// `resolveWid` and `readTabGroup`.
    private func handle(_ pid: pid_t, _ observerGeneration: UInt64, _ capability: AxNotificationCapability,
                        _ element: AXUIElement) {
        guard let entry = observers[pid], entry.observerGeneration == observerGeneration else { return }
        let decision = AxObserverHealth.reduce(&health, .callback(entry.process,
            observerGeneration: observerGeneration, capability))
        guard decision == .callbackAccepted else { return }
        guard capability != .titleChanged else { return refreshTitle(entry.process, element) }
        guard capability != .elementDestroyed else { return windowDestroyed(entry.process, element) }
        guard capability != .windowCreated else { return windowCreated(entry.process, element) }
        resolveWid(entry.process, element, capability: capability)
    }

    /// **The title, straight from the app that changed it.** Reads the wid and the title in one scheduled
    /// block and hands both to the model, which is what lets `Applications.refreshWindowTitleAndTabs` stop
    /// asking for a title the app has already told us.
    ///
    /// Both reads are `try?`, so this never throws and the scheduler's retry/backoff never engages. A retry
    /// would re-ask a question that has moved on (the title changed again, or the window is gone), and
    /// `TabReadPolicy`'s rolling cursor re-reads the title for anything this missed. The per-key hold in
    /// `AXCallScheduler` plus the per-wid throttle on the apply side are what bound an app that renames its
    /// window continuously.
    ///
    /// **The role decides whether the title counts.** A delivery names any element of the app, and only a
    /// window's own element speaks for the window: `AxTitleNotificationPolicy` says why, and #6011 is what
    /// it costs to skip.
    ///
    /// Two local `CFEqual` scans run before any IPC, on the observer thread. An element cached as a window's
    /// root (`trackedElements`) IS the window, so its wid is known and only the title is read. An element
    /// already seen to be a descendant (`nonWindowElements`) is dropped outright. Anything else pays one read
    /// for role and title together, and the wid only once the role says window, so a descendant's first
    /// delivery costs one round trip rather than two and its later ones cost none.
    private func refreshTitle(_ process: ProcessGeneration, _ element: AXUIElement) {
        guard !Self.isKnownNonWindow(element, pid: process.pid) else { return }
        let trackedWid = Self.trackedWid(of: element, pid: process.pid)
        AXCallScheduler.shared.schedule(key: Self.perElementKey("axobs-title", process.pid, element),
                                        context: "axSemantics", pid: process.pid) {
            if let wid = trackedWid {
                guard let axTitle = try? element.attributes([kAXTitleAttribute], pid: process.pid).title else { return }
                let title = Window.axOrLiveWindowServerTitle(axTitle, wid)
                DispatchQueue.main.async { Applications.applyObservedTitle(wid: wid, title: title, axTitleIsEmpty: axTitle.isEmpty) }
                return
            }
            guard let attributes = try? element.attributes([kAXTitleAttribute, kAXRoleAttribute], pid: process.pid)
                else { return }
            switch AxTitleNotificationPolicy.verdict(role: attributes.role, title: attributes.title) {
                case .ignoreNotTheWindow:
                    Self.noteNonWindow(element, pid: process.pid)
                    Logger.debug { "axTitle pid=\(process.pid) named role=\(attributes.role ?? "nil"); ignored" }
                case .ignoreNoTitle: break
                case .apply(let axTitle):
                    guard let wid = try? element.cgWindowId(pid: process.pid), wid != 0 else { return }
                    Self.offerElement(process, wid, element, source: "axTitle")
                    let title = Window.axOrLiveWindowServerTitle(axTitle, wid)
                    DispatchQueue.main.async { Applications.applyObservedTitle(wid: wid, title: title, axTitleIsEmpty: axTitle.isEmpty) }
            }
        }
    }

    /// **The app says one window element ended.** Matched locally, then reconciled against a fresh AX window
    /// list and a direct WindowServer surface query. The notification is authoritative only for the node:
    /// apps rebuild one while its window stays on screen (Chromium and Electron do it routinely), and
    /// condemning on that edge alone made a live QQ window vanish and return with no MRU history (#5785).
    private func windowDestroyed(_ process: ProcessGeneration, _ element: AXUIElement) {
        guard let wid = Self.trackedWid(of: element, pid: process.pid) else { return }
        Self.noteDestroy(pid: process.pid, wid: wid, at: ProcessInfo.processInfo.systemUptime)
        DispatchQueue.main.async {
            guard let window = Windows.byWindowId[wid], window.application.pid == process.pid else { return }
            Logger.debug { "axDestroy #\(wid) pid=\(process.pid) → reconciling" }
            TrackedWindowStateBridge.dispatch(.axElementEnded(wid: wid))
        }
    }

    /// **The app says a window element now exists.** WindowServer 811 remains the primary physical trigger;
    /// this also prompts idempotent discovery for what 811 does not emit (a retained window shown again, a
    /// background tab selected for the first time) and hands over the live element plus the window's tab
    /// group, both read in one scheduled block. For an already-tracked wid it only refreshes those facts.
    private func windowCreated(_ process: ProcessGeneration, _ element: AXUIElement) {
        AXCallScheduler.shared.schedule(key: Self.perElementKey("axobs-created", process.pid, element),
                                        context: "axSemantics", pid: process.pid) {
            let wid = try element.cgWindowId(pid: process.pid)
            guard wid != 0 else { return }
            let group = Self.readTabGroup(element, pid: process.pid)
            DispatchQueue.main.async {
                Applications.applyObservedWindowCreated(wid: wid, pid: process.pid, element: element,
                    tabGroup: group)
            }
        }
    }

    /// The `AXTabGroup` the notification's element belongs to, read INSIDE the delivery. Every window of a
    /// native tab group hands out the same element while it is the selected tab, so this is the group's
    /// identity rather than a guess from titles or geometry — and it is readable at the instant the OS
    /// announces the window (measured on Finder, Terminal and TextEdit).
    ///
    /// **Not gated on the app's known tab capability, deliberately.** The walk costs a bounded child-count +
    /// child-page pair, then one round trip per child, which IS the expense `TabReadPolicy` rations — but
    /// what it rations is the per-show pass doing this for every tracked window on every summon, hundreds of
    /// trips per press. Here it is one window, on a real user action, and `AXCallScheduler`'s per-key dedup
    /// collapses a burst. A "this app has shown tabs before" gate would never open for an app that had no
    /// tabs when AltTab started, so the tabs it opens later would never be read here.
    private static func readTabGroup(_ element: AXUIElement, pid: pid_t) -> TabGroupObservation {
        element.tabGroupObservation(pid: pid)
    }

    /// **Every notification arrives holding a live window element, so offer it rather than drop it.** It
    /// costs nothing here: the wid it is keyed by was just read off this same element, so the binding is
    /// proven rather than guessed. `Applications.applyObservedElement` owns the decision, including the
    /// role check that keeps a descendant out of `Window.axUiElement`.
    ///
    /// The reason to bother is the other Space: the posting path has no Space term, so this is the only
    /// channel that hands over an element for a window `kAXWindows` hides, short of the brute-force sweep.
    /// `windowCreated` is not routed through here because it already hands its element over whole, together
    /// with the tab group it read.
    ///
    /// The mirror check is what keeps the ordinary notification off the main queue: almost every window this
    /// is called for already has an element, and that answer is available right here.
    private static func offerElement(_ process: ProcessGeneration, _ wid: CGWindowID, _ element: AXUIElement,
                                     source: String) {
        guard wid != 0, !hasTrackedElement(pid: process.pid, wid: wid) else { return }
        DispatchQueue.main.async {
            Applications.applyObservedElement(wid: wid, pid: process.pid, element: element, source: source)
        }
    }

    /// **Not cached by element.** Two `AXUIElement`s for one window are different objects that `CFEqual`
    /// considers the same, and their `CFHash` is not unique, so a cache keyed either way can hand back
    /// another window's id. `_AXUIElementGetWindow` is the cheapest AX call there is and a semantic edge is
    /// rare — a focus change, not a stream — so it is read each time, on the bounded pool.
    private func resolveWid(_ process: ProcessGeneration, _ element: AXUIElement, capability: AxNotificationCapability) {
        // **Keyed per capability, not per pid.** `AXCallScheduler` keeps one pending block per key, and
        // focused-window and main-window changes arrive together on almost every switch, so a shared key
        // would let the focus read swallow the main-window one and the tab-group read only it performs.
        AXCallScheduler.shared.schedule(key: "axobs-wid-\(process.pid)-\(capability.logName)",
                                        context: "axSemantics", pid: process.pid) {
            let wid = try element.cgWindowId(pid: process.pid)
            Self.offerElement(process, wid, element, source: capability.logName)
            // **The tab switch, carrying its group.** `AXMainWindowChanged` is what the OS emits when the
            // selected tab changes, and the element it hands over answers for its `AXTabGroup` right here —
            // the group's own identity, rather than the arrival-time pairing plus title matching the reducer
            // otherwise reconstructs it from. Read in the same scheduled block as the wid so a switch costs
            // one trip to the app.
            if capability == .mainWindowChanged {
                let group = Self.readTabGroup(element, pid: process.pid)
                DispatchQueue.main.async {
                    Applications.applyObservedTabGroup(wid: wid, pid: process.pid,
                        observation: group, source: "axMainWindow")
                }
            }
            self.onAxThread {
                // The process may have died, or been replaced by a new generation, while the read was out.
                guard self.observers[process.pid]?.process == process else { return }
                self.publishSemantic(process, wid)
            }
        }
    }

    private func publishSemantic(_ process: ProcessGeneration, _ wid: CGWindowID) {
        guard wid != 0 else { return }
        DispatchQueue.main.async { AttentionEngine.axSemanticFocus(pid: process.pid, wid: wid) }
    }

    private func publishHealth(_ process: ProcessGeneration) {
        guard let entry = health.entry(for: process) else { return }
        Self.setTitleCapability(process.pid, entry.capabilities.contains(.titleChanged))
    }

    // MARK: plumbing

    private func onAxThread(_ block: @escaping () -> Void) {
        guard let thread = BackgroundWork.axSemanticsThread else { return }
        thread.async(block)
    }

    private static func now() -> MonotonicTimestamp {
        MonotonicTimestamp(rawValue: DispatchTime.now().uptimeNanoseconds)
    }

    private static func delay(until deadline: MonotonicTimestamp) -> TimeInterval {
        let now = Self.now().rawValue
        guard deadline.rawValue > now else { return 0 }
        return Double(deadline.rawValue - now) / 1_000_000_000
    }

    /// **A scheduler key for a notification whose payload is ONE WINDOW.** `AXCallScheduler` holds a single
    /// pending block per key and overwrites it, so a pid-wide key does not coalesce a burst from one app — it
    /// runs the first delivery and the last and DROPS everything between, each of which named a different
    /// window. Five Finder tabs created in the same millisecond is the ordinary shape of a Cmd+T burst, and it
    /// is exactly the case where the tab group each callback carries is worth most.
    ///
    /// The element POINTER is a discriminator, not an identity (see `resolveWid`). Two pointers for one window
    /// give two keys and run the block twice, which is harmless because every consumer is idempotent; what
    /// must never happen is two WINDOWS sharing a key, and distinct objects cannot.
    private static func perElementKey(_ prefix: String, _ pid: pid_t, _ element: AXUIElement) -> String {
        "\(prefix)-\(pid)-\(UInt(bitPattern: ObjectIdentifier(element)))"
    }

    /// Process identity travels in the refcon rather than being asked for over IPC on every delivery. The
    /// observer generation rides with it so a callback from a rebuilt observer is recognisably stale.
    private static func packRefcon(pid: pid_t, observerGeneration: UInt64) -> UnsafeMutableRawPointer? {
        let packed = UInt(UInt32(bitPattern: pid)) << 32 | UInt(observerGeneration & 0xFFFF_FFFF)
        return UnsafeMutableRawPointer(bitPattern: packed)
    }

    private static func unpackRefcon(_ refcon: UnsafeMutableRawPointer?) -> (pid_t, UInt64)? {
        guard let refcon else { return nil }
        let packed = UInt(bitPattern: refcon)
        return (pid_t(Int32(bitPattern: UInt32(packed >> 32))), UInt64(packed & 0xFFFF_FFFF))
    }

    /// nil when the notification is subscribed.
    ///
    /// `kAXErrorAPIDisabled` (-25211) is a busy app, not a lost permission: several processes answer it on a
    /// machine with Accessibility granted (measured). AltTab losing its own permission restarts the process
    /// (`StartupRecovery.accessibilityRevoked`), so no per-app result is ever treated as global.
    private static func error(from result: AXError) -> AxObserverError? {
        switch result {
        case .success, .notificationAlreadyRegistered: return nil
        case .notificationUnsupported, .notImplemented: return .unsupported
        case .cannotComplete, .apiDisabled: return .cannotComplete
        case .invalidUIElement, .invalidUIElementObserver: return .invalidObserver
        default: return .failure
        }
    }
}

extension AxNotificationCapability {
    var notificationName: String {
        switch self {
        case .focusedWindowChanged: return kAXFocusedWindowChangedNotification
        case .mainWindowChanged: return kAXMainWindowChangedNotification
        case .titleChanged: return kAXTitleChangedNotification
        case .windowCreated: return kAXWindowCreatedNotification
        case .elementDestroyed: return kAXUIElementDestroyedNotification
        }
    }

    init?(notificationName: String) {
        guard let match = Self.allCases.first(where: { $0.notificationName == notificationName }) else {
            return nil
        }
        self = match
    }
}
