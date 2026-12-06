import Foundation
import CoreGraphics

/// A monotonic clock reading, for the AX observer health policy's budgets and cooldowns. Monotonic because a
/// wall-clock jump must not make a retry look overdue or a cooldown look expired.
struct MonotonicTimestamp: RawRepresentable, Hashable, Comparable {
    let rawValue: UInt64
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Correlates an AX destroy with the WindowServer order-out for that same surface. Delivery for one window
/// says nothing about whether the app will announce its next close, so the exemption is single-use and
/// scoped by wid rather than becoming a permanent per-process capability.
struct AxDestroyCorrelation {
    static let horizon: TimeInterval = 2
    private var deliveredAt = [CGWindowID: TimeInterval]()

    mutating func note(_ wid: CGWindowID, at: TimeInterval) {
        discardExpired(at)
        deliveredAt[wid] = at
    }

    mutating func shouldProbe(_ wid: CGWindowID, at: TimeInterval) -> Bool {
        discardExpired(at)
        return deliveredAt.removeValue(forKey: wid) == nil
    }

    private mutating func discardExpired(_ at: TimeInterval) {
        deliveredAt = deliveredAt.filter { at - $0.value <= Self.horizon }
    }
}

/// The notifications every observer subscribes, deliberately narrow. `kAXFocusedUIElementChanged` is NOT here
/// and must never be: subscribing to it harmed JetBrains-derived apps, LibreOffice and MATLAB.
enum AxNotificationCapability: CaseIterable, Hashable {
    case focusedWindowChanged
    case mainWindowChanged
    /// **The title, pushed instead of polled.** There is no WindowServer title event, so without this the
    /// title has to be re-read from AX on every order-in, every order-out and every switcher show, and a
    /// title that changes between two shows is simply stale (`matchSiblings` compares fresh AX tab titles
    /// against model window titles).
    ///
    /// It REPLACES per-app polling rather than adding to it, and was measured to register on every app that
    /// owns user-facing windows.
    case titleChanged
    /// **The app naming its own new window.** The WindowServer's 811 is always first (measured 11/11 on real
    /// apps, by 36-597ms), so 811 remains the primary discovery trigger. AX creation carries what 811 cannot:
    /// a live `AXUIElement` for the window, which saves the `kAXWindows` acquisition round trip, and
    /// that element's `AXTabGroup`, readable inside the callback, so a mint is classified as a tab of a known
    /// group or a standalone window at the instant it appears.
    ///
    /// It means "an AXWindow element came into existence", NOT "a window was created": it also fires when a
    /// retained window is shown again (where the WindowServer emits only an order-in) and when a background
    /// tab is selected for the first time. Every consumer must be idempotent for an already-tracked wid.
    case windowCreated
    /// **The app saying one of its windows is gone.** The only prompt signal for the four close shapes the
    /// WindowServer cannot report: closed while minimized, while the app is hidden, while on another Space,
    /// or as a background tab. Measured at ~175ms on 11 real closes across 6 apps, where WindowServer 816
    /// covers only the on-screen case and 804 arrives 57-231s later.
    ///
    /// The notification's element is already dead, so `_AXUIElementGetWindow` cannot name it; it is matched
    /// against the cached elements instead (`AxObserverRegistry.trackedElements`). An unmatched delivery is
    /// dropped before any attribute read, which is what makes the known bursts (Finder: 16 in one millisecond,
    /// all sub-window elements) free.
    case elementDestroyed
}

enum AxNotificationState: Equatable {
    case unattempted
    case subscribing
    case subscribed
    case unsupported
    case cooldown(until: MonotonicTimestamp)
}

enum AxObserverInstanceState: Equatable {
    case absent
    case creating
    case ready
    case cooldown(until: MonotonicTimestamp)
}

/// An `AXError` reduced to what the policy does with it (`AxObserverRegistry.error(from:)` maps them).
enum AxObserverError: Equatable {
    /// permanent for THAT notification only; touches no other notification
    case unsupported
    /// the app is busy: short exponential backoff, then the sparse tier
    case cannotComplete
    /// the element or observer outlived what it named: the cure is a new observer generation, not a retry
    case invalidObserver
    /// anything else: straight to the sparse cooldown
    case failure
}

/// Where a recovery attempt came from. Only logged: every trigger respects the cooldown alike. Past the timed
/// tiers these are the only retry drivers (`AxObserverRetryPolicy.sparseCooldown`).
enum AxRecoveryTrigger {
    case processBecameFrontmost
    case wake
    case unlock
}

struct AxProcessObserverHealth: Equatable {
    let process: ProcessGeneration
    var notifications: [AxNotificationCapability: AxNotificationState]
    var observer = AxObserverInstanceState.absent
    var observerGeneration: UInt64 = 0
    /// consecutive refusals (`cannotComplete` or `failure`) per capability: one capability's success never
    /// resets another's tier
    var refusalTier = [AxNotificationCapability: Int]()
    var observerCreationFailures = 0
    /// Rebuilds since a notification last subscribed (`rebuild`).
    var rebuildsWithoutAnswer = 0
    /// Some notification has been subscribed for this process, under any observer generation. A rebuild keeps
    /// it, so only the process's first answer owes the registry's rescan.
    var hasAnswered = false

    init(process: ProcessGeneration) {
        self.process = process
        notifications = Dictionary(uniqueKeysWithValues: AxNotificationCapability.allCases.map { ($0, .unattempted) })
    }

    var capabilities: Set<AxNotificationCapability> {
        Set(notifications.compactMap { $0.value == .subscribed ? $0.key : nil })
    }
}

struct AxObserverHealthState {
    var entries = [Int32: AxProcessObserverHealth]()

    func entry(for process: ProcessGeneration) -> AxProcessObserverHealth? {
        guard let entry = entries[process.pid], entry.process == process else { return nil }
        return entry
    }
}

struct AxObserverRetryPolicy {
    let shortRetryLimit: Int
    let initialRetryDelay: UInt64
    let maximumRetryDelay: UInt64
    /// The first sparse wait, doubling toward `sparseCooldown`, so an app that starts answering again is asked
    /// within seconds.
    let initialSparseDelay: UInt64
    /// **The end of timed retries.** A wait that would reach it schedules nothing: the cooldown is released at
    /// once and the next `AxRecoveryTrigger` retries. With 1s doubling and 5 minutes, the timed attempts span
    /// ~8.5 minutes: long enough for a login item still busy launching to answer on its own (its first answer
    /// owes the rescan that acquires its windows), after which a permanently silent app costs one attempt per
    /// activation, wake or unlock, so an idle machine with several such apps never wakes for them.
    let sparseCooldown: UInt64

    static let `default` = Self(shortRetryLimit: 4, initialRetryDelay: 100_000_000,
                                maximumRetryDelay: 800_000_000, initialSparseDelay: 1_000_000_000,
                                sparseCooldown: 300_000_000_000)
}

enum AxObserverHealthInput {
    case processStarted(ProcessGeneration)
    case beginObserverCreation(ProcessGeneration, at: MonotonicTimestamp)
    case observerCreationResult(ProcessGeneration, observerGeneration: UInt64, succeeded: Bool,
                                at: MonotonicTimestamp)
    case beginSubscription(ProcessGeneration, AxNotificationCapability)
    /// `error` is nil when the notification is subscribed (including already-registered)
    case subscriptionResult(ProcessGeneration, observerGeneration: UInt64, AxNotificationCapability,
                            error: AxObserverError?, at: MonotonicTimestamp)
    case callback(ProcessGeneration, observerGeneration: UInt64, AxNotificationCapability)
    /// releases every capability whose cooldown has expired at `at`
    case recover(ProcessGeneration, at: MonotonicTimestamp)
    case teardown(ProcessGeneration)
}

enum AxObserverHealthDecision: Equatable {
    case processRegistered
    case processGenerationReplaced(ProcessGeneration)
    case duplicateProcess
    case observerCreationStarted(observerGeneration: UInt64)
    case observerReady
    case observerCreationRetry(at: MonotonicTimestamp)
    case subscriptionStarted(observerGeneration: UInt64)
    case capabilitySubscribed
    case capabilityUnsupported
    case retryScheduled(at: MonotonicTimestamp)
    /// a refusal or creation failure past the timed tiers: nothing is scheduled, the next trigger retries
    case awaitingTrigger
    case observerRebuildRequired(observerGeneration: UInt64)
    /// the observer is released now and created again once the cooldown ends (`beginObserverCreation`)
    case observerRebuildDeferred(until: MonotonicTimestamp)
    /// the observer is released now and created again on the next trigger
    case observerReleasedUntilTrigger
    case callbackAccepted
    case recoveryStarted
    case tornDown
    /// unknown process, stale process or observer generation, wrong state, or still in cooldown
    case ignored
}

enum AxObserverHealth {
    static func reduce(_ state: inout AxObserverHealthState, _ input: AxObserverHealthInput,
                       policy: AxObserverRetryPolicy = .default) -> AxObserverHealthDecision {
        switch input {
        case let .processStarted(process): return processStarted(&state, process)
        case let .beginObserverCreation(process, time): return beginObserverCreation(&state, process, time)
        case let .observerCreationResult(process, generation, succeeded, time):
            return observerCreationResult(&state, process, generation, succeeded, time, policy)
        case let .beginSubscription(process, capability): return beginSubscription(&state, process, capability)
        case let .subscriptionResult(process, generation, capability, error, time):
            return subscriptionResult(&state, process, generation, capability, error, time, policy)
        case let .callback(process, generation, capability): return callback(&state, process, generation, capability)
        case let .recover(process, time): return recover(&state, process, time)
        case let .teardown(process): return teardown(&state, process)
        }
    }

    private static func processStarted(_ state: inout AxObserverHealthState,
                                       _ process: ProcessGeneration) -> AxObserverHealthDecision {
        let previous = state.entries[process.pid]
        guard previous?.process != process else { return .duplicateProcess }
        state.entries[process.pid] = AxProcessObserverHealth(process: process)
        guard let previous else { return .processRegistered }
        return .processGenerationReplaced(previous.process)
    }

    private static func beginObserverCreation(_ state: inout AxObserverHealthState, _ process: ProcessGeneration,
                                              _ time: MonotonicTimestamp) -> AxObserverHealthDecision {
        guard var entry = state.entry(for: process) else { return .ignored }
        if case let .cooldown(until) = entry.observer, time < until { return .ignored }
        guard entry.observer != .creating, entry.observer != .ready else { return .ignored }
        entry.observerGeneration &+= 1
        entry.observer = .creating
        state.entries[process.pid] = entry
        return .observerCreationStarted(observerGeneration: entry.observerGeneration)
    }

    private static func observerCreationResult(_ state: inout AxObserverHealthState, _ process: ProcessGeneration,
                                               _ generation: UInt64, _ succeeded: Bool, _ time: MonotonicTimestamp,
                                               _ policy: AxObserverRetryPolicy) -> AxObserverHealthDecision {
        guard var entry = state.entry(for: process), entry.observerGeneration == generation,
              entry.observer == .creating else { return .ignored }
        guard !succeeded else {
            entry.observer = .ready
            entry.observerCreationFailures = 0
            state.entries[process.pid] = entry
            return .observerReady
        }
        entry.observerCreationFailures += 1
        guard let retry = timedRetry(sparseDelay(entry.observerCreationFailures, policy), time, policy) else {
            entry.observer = .cooldown(until: time)
            state.entries[process.pid] = entry
            return .awaitingTrigger
        }
        entry.observer = .cooldown(until: retry)
        state.entries[process.pid] = entry
        return .observerCreationRetry(at: retry)
    }

    private static func beginSubscription(_ state: inout AxObserverHealthState, _ process: ProcessGeneration,
                                          _ capability: AxNotificationCapability) -> AxObserverHealthDecision {
        guard var entry = state.entry(for: process), entry.notifications[capability] == .unattempted else {
            return .ignored
        }
        entry.notifications[capability] = .subscribing
        state.entries[process.pid] = entry
        return .subscriptionStarted(observerGeneration: entry.observerGeneration)
    }

    private static func subscriptionResult(_ state: inout AxObserverHealthState, _ process: ProcessGeneration,
                                           _ generation: UInt64, _ capability: AxNotificationCapability,
                                           _ error: AxObserverError?, _ time: MonotonicTimestamp,
                                           _ policy: AxObserverRetryPolicy) -> AxObserverHealthDecision {
        guard var entry = state.entry(for: process), entry.observerGeneration == generation,
              entry.notifications[capability] == .subscribing else { return .ignored }
        switch error {
        case nil:
            entry.notifications[capability] = .subscribed
            entry.hasAnswered = true
            entry.rebuildsWithoutAnswer = 0
            entry.refusalTier[capability] = nil
            state.entries[process.pid] = entry
            return .capabilitySubscribed
        case .unsupported:
            entry.notifications[capability] = .unsupported
            state.entries[process.pid] = entry
            return .capabilityUnsupported
        case .cannotComplete:
            let tier = entry.refusalTier[capability, default: 0] + 1
            entry.refusalTier[capability] = tier
            let delay = tier > policy.shortRetryLimit
                ? sparseDelay(tier - policy.shortRetryLimit, policy)
                : doubling(tier, from: policy.initialRetryDelay, cap: policy.maximumRetryDelay)
            return cooldown(&state, entry, capability, delay, time, policy)
        case .failure:
            let tier = max(entry.refusalTier[capability, default: 0], policy.shortRetryLimit) + 1
            entry.refusalTier[capability] = tier
            return cooldown(&state, entry, capability, sparseDelay(tier - policy.shortRetryLimit, policy), time, policy)
        case .invalidObserver:
            return rebuild(&state, entry, time, policy)
        }
    }

    private static func cooldown(_ state: inout AxObserverHealthState, _ entry: AxProcessObserverHealth,
                                 _ capability: AxNotificationCapability, _ delay: UInt64,
                                 _ time: MonotonicTimestamp,
                                 _ policy: AxObserverRetryPolicy) -> AxObserverHealthDecision {
        var entry = entry
        let retry = timedRetry(delay, time, policy)
        entry.notifications[capability] = .cooldown(until: retry ?? time)
        state.entries[entry.process.pid] = entry
        guard let retry else { return .awaitingTrigger }
        return .retryScheduled(at: retry)
    }

    /// The deadline of a timed retry, or nil once the wait reaches `sparseCooldown`. On nil the caller
    /// releases the cooldown at `time`, so the next trigger is not refused.
    private static func timedRetry(_ delay: UInt64, _ time: MonotonicTimestamp,
                                   _ policy: AxObserverRetryPolicy) -> MonotonicTimestamp? {
        delay < policy.sparseCooldown ? adding(delay, to: time) : nil
    }

    /// Advancing the generation is what makes callbacks and results from the old observer recognisably stale.
    /// Known-unsupported capabilities stay unsupported, and each capability keeps its refusal tier: the
    /// app is as busy as it was, so a wedged notification doesn't restart at the shortest backoff.
    ///
    /// Only the first rebuild since a notification last subscribed is immediate. An app that answers every
    /// new observer with an invalid element while `AXObserverCreate` keeps succeeding would otherwise be
    /// rebuilt and re-subscribed as fast as its answers return, so later rebuilds wait on the sparse schedule.
    private static func rebuild(_ state: inout AxObserverHealthState, _ entry: AxProcessObserverHealth,
                                _ time: MonotonicTimestamp,
                                _ policy: AxObserverRetryPolicy) -> AxObserverHealthDecision {
        var entry = entry
        entry.observerGeneration &+= 1
        entry.rebuildsWithoutAnswer += 1
        for capability in AxNotificationCapability.allCases where entry.notifications[capability] != .unsupported {
            entry.notifications[capability] = .unattempted
        }
        guard entry.rebuildsWithoutAnswer > 1 else {
            entry.observer = .creating
            state.entries[entry.process.pid] = entry
            return .observerRebuildRequired(observerGeneration: entry.observerGeneration)
        }
        let retry = timedRetry(sparseDelay(entry.rebuildsWithoutAnswer - 1, policy), time, policy)
        entry.observer = .cooldown(until: retry ?? time)
        state.entries[entry.process.pid] = entry
        guard let retry else { return .observerReleasedUntilTrigger }
        return .observerRebuildDeferred(until: retry)
    }

    private static func callback(_ state: inout AxObserverHealthState, _ process: ProcessGeneration,
                                 _ generation: UInt64,
                                 _ capability: AxNotificationCapability) -> AxObserverHealthDecision {
        // `.subscribing` too: a delivery carrying this generation proves its registration already succeeded,
        // and it can reach the observer thread before the result does.
        guard let entry = state.entry(for: process), entry.observerGeneration == generation,
              entry.notifications[capability] == .subscribed || entry.notifications[capability] == .subscribing
        else { return .ignored }
        return .callbackAccepted
    }

    /// Expiry makes a capability attemptable again; it keeps its tier, so another refusal backs off further.
    private static func recover(_ state: inout AxObserverHealthState, _ process: ProcessGeneration,
                                _ time: MonotonicTimestamp) -> AxObserverHealthDecision {
        guard var entry = state.entry(for: process) else { return .ignored }
        let expired = entry.notifications.filter {
            guard case let .cooldown(until) = $0.value else { return false }
            return time >= until
        }.map(\.key)
        guard !expired.isEmpty else { return .ignored }
        for capability in expired { entry.notifications[capability] = .unattempted }
        state.entries[process.pid] = entry
        return .recoveryStarted
    }

    private static func teardown(_ state: inout AxObserverHealthState,
                                 _ process: ProcessGeneration) -> AxObserverHealthDecision {
        guard state.entry(for: process) != nil else { return .ignored }
        state.entries[process.pid] = nil
        return .tornDown
    }

    /// `tier` counts from 1 at the first sparse failure.
    private static func sparseDelay(_ tier: Int, _ policy: AxObserverRetryPolicy) -> UInt64 {
        doubling(tier, from: policy.initialSparseDelay, cap: policy.sparseCooldown)
    }

    /// `step` counts from 1: `initial`, doubling each step and held at `cap`, so a long-wedged app's growing
    /// tier costs nothing.
    private static func doubling(_ step: Int, from initial: UInt64, cap: UInt64) -> UInt64 {
        var delay = min(initial, cap)
        var remaining = step - 1
        while remaining > 0 && delay < cap {
            delay = min(cap, adding(delay, to: delay))
            remaining -= 1
        }
        return delay
    }

    private static func adding(_ value: UInt64, to time: MonotonicTimestamp) -> MonotonicTimestamp {
        MonotonicTimestamp(rawValue: adding(value, to: time.rawValue))
    }

    private static func adding(_ lhs: UInt64, to rhs: UInt64) -> UInt64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? UInt64.max : sum
    }
}

extension AxNotificationCapability {
    /// Names the capability in scheduler keys, logs, and the `source` passed with an observed element.
    var logName: String {
        switch self {
        case .focusedWindowChanged: return "focusedWindow"
        case .mainWindowChanged: return "mainWindow"
        case .titleChanged: return "titleChanged"
        case .windowCreated: return "windowCreated"
        case .elementDestroyed: return "elementDestroyed"
        }
    }
}
