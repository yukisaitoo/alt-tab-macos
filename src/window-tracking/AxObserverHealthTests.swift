import XCTest

final class AxObserverHealthTests: XCTestCase {
    private let process = ProcessGeneration(pid: 42, generation: 1)
    private let replacement = ProcessGeneration(pid: 42, generation: 2)
    private let other = ProcessGeneration(pid: 84, generation: 1)
    private let policy = AxObserverRetryPolicy(shortRetryLimit: 2, initialRetryDelay: 10,
                                               maximumRetryDelay: 20, initialSparseDelay: 25,
                                               sparseCooldown: 100)

    private func time(_ rawValue: UInt64) -> MonotonicTimestamp { MonotonicTimestamp(rawValue: rawValue) }

    private func reduce(_ state: inout AxObserverHealthState, _ input: AxObserverHealthInput) -> AxObserverHealthDecision {
        AxObserverHealth.reduce(&state, input, policy: policy)
    }

    /// Registered, with a ready observer of generation 1, as the registry leaves a process it has just met.
    private func state(_ processes: [ProcessGeneration] = []) -> AxObserverHealthState {
        var state = AxObserverHealthState()
        for process in processes {
            _ = reduce(&state, .processStarted(process))
            _ = reduce(&state, .beginObserverCreation(process, at: time(0)))
            _ = reduce(&state, .observerCreationResult(process, observerGeneration: 1, succeeded: true, at: time(0)))
        }
        return state
    }

    private func begin(_ state: inout AxObserverHealthState, _ process: ProcessGeneration,
                       _ capability: AxNotificationCapability = .focusedWindowChanged,
                       file: StaticString = #filePath, line: UInt = #line) -> UInt64 {
        guard let generation = tryBegin(&state, process, capability) else {
            XCTFail("subscription of \(capability) did not start", file: file, line: line)
            return 0
        }
        return generation
    }

    private func tryBegin(_ state: inout AxObserverHealthState, _ process: ProcessGeneration,
                          _ capability: AxNotificationCapability) -> UInt64? {
        guard case let .subscriptionStarted(generation) = reduce(&state, .beginSubscription(process, capability))
        else { return nil }
        return generation
    }

    private func complete(_ state: inout AxObserverHealthState, _ process: ProcessGeneration, _ generation: UInt64,
                          _ capability: AxNotificationCapability, _ error: AxObserverError?,
                          _ at: UInt64 = 0) -> AxObserverHealthDecision {
        reduce(&state, .subscriptionResult(process, observerGeneration: generation, capability, error: error, at: time(at)))
    }

    /// One attempt of `capability` refused with `cannotComplete` at `at`, then released at its deadline.
    private func refuse(_ state: inout AxObserverHealthState, _ capability: AxNotificationCapability,
                        at: UInt64) -> UInt64? {
        guard let generation = tryBegin(&state, process, capability),
              case let .retryScheduled(retry) = complete(&state, process, generation, capability, .cannotComplete, at)
        else { return nil }
        _ = reduce(&state, .recover(process, at: retry))
        return retry.rawValue
    }

    func testObserverCreationFailureCoolsDownThenRetriesWithANewGeneration() {
        var state = AxObserverHealthState()
        _ = reduce(&state, .processStarted(process))
        XCTAssertEqual(reduce(&state, .beginObserverCreation(process, at: time(0))),
                       .observerCreationStarted(observerGeneration: 1))
        XCTAssertEqual(reduce(&state, .observerCreationResult(process, observerGeneration: 1, succeeded: false,
                                                              at: time(0))), .observerCreationRetry(at: time(25)))
        XCTAssertEqual(reduce(&state, .beginObserverCreation(process, at: time(24))), .ignored)
        XCTAssertEqual(reduce(&state, .beginObserverCreation(process, at: time(25))),
                       .observerCreationStarted(observerGeneration: 2))
        XCTAssertEqual(reduce(&state, .observerCreationResult(process, observerGeneration: 2, succeeded: false,
                                                              at: time(25))), .observerCreationRetry(at: time(75)),
                       "consecutive creation failures double the wait")
        _ = reduce(&state, .beginObserverCreation(process, at: time(75)))
        XCTAssertEqual(reduce(&state, .observerCreationResult(process, observerGeneration: 3, succeeded: true,
                                                              at: time(76))), .observerReady)
        XCTAssertEqual(reduce(&state, .beginObserverCreation(process, at: time(77))), .ignored,
                       "a ready observer is not created twice")
    }

    func testSuccessfulObserverCreationResetsFailureBackoff() {
        var state = AxObserverHealthState()
        _ = reduce(&state, .processStarted(process))
        _ = reduce(&state, .beginObserverCreation(process, at: time(0)))
        _ = reduce(&state, .observerCreationResult(process, observerGeneration: 1, succeeded: false, at: time(0)))
        _ = reduce(&state, .beginObserverCreation(process, at: time(25)))
        _ = reduce(&state, .observerCreationResult(process, observerGeneration: 2, succeeded: true, at: time(26)))
        let generation = begin(&state, process, .titleChanged)
        XCTAssertEqual(complete(&state, process, generation, .titleChanged, .invalidObserver, 27),
                       .observerRebuildRequired(observerGeneration: 3))
        XCTAssertEqual(reduce(&state, .observerCreationResult(process, observerGeneration: 3, succeeded: false,
                                                              at: time(30))), .observerCreationRetry(at: time(55)))
    }

    func testASubscribedNotificationBecomesACapability() {
        var state = state([process])
        let generation = begin(&state, process)
        XCTAssertEqual(complete(&state, process, generation, .focusedWindowChanged, nil), .capabilitySubscribed)
        XCTAssertEqual(state.entry(for: process)?.capabilities, [.focusedWindowChanged])
    }

    func testUnsupportedIsPermanentForThatNotificationOnly() {
        var state = state([process])
        var generation = begin(&state, process, .focusedWindowChanged)
        _ = complete(&state, process, generation, .focusedWindowChanged, nil)
        generation = begin(&state, process, .mainWindowChanged)
        XCTAssertEqual(complete(&state, process, generation, .mainWindowChanged, .unsupported), .capabilityUnsupported)
        XCTAssertEqual(state.entry(for: process)?.capabilities, [.focusedWindowChanged])
        XCTAssertEqual(reduce(&state, .beginSubscription(process, .mainWindowChanged)), .ignored)
    }

    func testCannotCompleteUsesShortExponentialBudgetThenSparseTimersThenWaitsForATrigger() {
        var state = state([process])
        var at: UInt64 = 0
        var deadlines = [UInt64]()
        while let retry = refuse(&state, .focusedWindowChanged, at: at) {
            deadlines.append(retry)
            at = retry
        }
        XCTAssertEqual(deadlines, [10, 30, 55, 105], "10, 20 short; then sparse 25, 50; the next wait would reach 100")
        XCTAssertEqual(state.entry(for: process)?.notifications[.focusedWindowChanged], .cooldown(until: time(105)),
                       "past the timed tiers the cooldown is already released, so the next trigger is not refused")
    }

    /// An app that never answers costs nothing while idle: once the waits reach the cap, no timer is owed, and
    /// only an activation, wake or unlock (each a `.recover`) asks again, at once, and still without a timer.
    func testPastTheTimedTiersOnlyATriggerRetries() {
        var state = state([process])
        var at: UInt64 = 0
        while let retry = refuse(&state, .focusedWindowChanged, at: at) { at = retry }
        XCTAssertEqual(reduce(&state, .recover(process, at: time(at + 1))), .recoveryStarted)
        let generation = begin(&state, process)
        XCTAssertEqual(complete(&state, process, generation, .focusedWindowChanged, .cannotComplete, at + 1),
                       .awaitingTrigger)
    }

    func testCannotCompleteBudgetIsIndependentPerCapability() {
        var state = state([process])
        _ = refuse(&state, .focusedWindowChanged, at: 0)
        _ = refuse(&state, .focusedWindowChanged, at: 10)
        let generation = begin(&state, process, .mainWindowChanged)
        XCTAssertEqual(complete(&state, process, generation, .mainWindowChanged, .cannotComplete, 30),
                       .retryScheduled(at: time(40)), "the first refusal of another capability starts at the bottom")
    }

    func testSuccessAndCallbackDoNotResetAnotherCapabilityBudget() {
        var state = state([process])
        _ = refuse(&state, .focusedWindowChanged, at: 0)
        var generation = begin(&state, process, .mainWindowChanged)
        _ = complete(&state, process, generation, .mainWindowChanged, nil, 10)
        XCTAssertEqual(reduce(&state, .callback(process, observerGeneration: generation, .mainWindowChanged)),
                       .callbackAccepted)
        generation = begin(&state, process, .focusedWindowChanged)
        XCTAssertEqual(complete(&state, process, generation, .focusedWindowChanged, .cannotComplete, 11),
                       .retryScheduled(at: time(31)))
    }

    /// Every trigger, the per-capability timer included, goes through `.recover`, which only releases what
    /// has expired. The capability keeps its tier, so the next refusal backs off further.
    func testRecoveryReleasesOnlyAnExpiredCooldown() {
        var state = state([process])
        let generation = begin(&state, process)
        _ = complete(&state, process, generation, .focusedWindowChanged, .cannotComplete, 0)
        XCTAssertEqual(reduce(&state, .recover(process, at: time(9))), .ignored)
        XCTAssertEqual(reduce(&state, .beginSubscription(process, .focusedWindowChanged)), .ignored,
                       "a capability in cooldown cannot be attempted before it is released")
        XCTAssertEqual(reduce(&state, .recover(process, at: time(10))), .recoveryStarted)
        XCTAssertEqual(state.entry(for: process)?.notifications[.focusedWindowChanged], .unattempted)
        XCTAssertEqual(reduce(&state, .recover(process, at: time(11))), .ignored, "nothing left to release")
    }

    func testObserverCreationFailuresPastTheTimedTiersWaitForATrigger() {
        var state = AxObserverHealthState()
        _ = reduce(&state, .processStarted(process))
        var at: UInt64 = 0
        var generation: UInt64 = 0
        var decisions = [AxObserverHealthDecision]()
        for _ in 0 ..< 3 {
            guard case let .observerCreationStarted(next) = reduce(&state, .beginObserverCreation(process, at: time(at)))
            else { return XCTFail("creation refused at \(at)") }
            generation = next
            let decision = reduce(&state, .observerCreationResult(process, observerGeneration: generation,
                                                                  succeeded: false, at: time(at)))
            decisions.append(decision)
            if case let .observerCreationRetry(retry) = decision { at = retry.rawValue }
        }
        XCTAssertEqual(decisions, [.observerCreationRetry(at: time(25)), .observerCreationRetry(at: time(75)),
                                   .awaitingTrigger])
        XCTAssertEqual(reduce(&state, .beginObserverCreation(process, at: time(at))),
                       .observerCreationStarted(observerGeneration: generation + 1),
                       "the trigger that follows is not refused")
    }

    func testInvalidObserverRebuildsAndRejectsTheOldGeneration() {
        var state = state([process])
        var generation = begin(&state, process, .mainWindowChanged)
        _ = complete(&state, process, generation, .mainWindowChanged, .unsupported)
        generation = begin(&state, process)
        XCTAssertEqual(complete(&state, process, generation, .focusedWindowChanged, .invalidObserver),
                       .observerRebuildRequired(observerGeneration: 2))
        XCTAssertEqual(state.entry(for: process)?.notifications[.focusedWindowChanged], .unattempted)
        XCTAssertEqual(state.entry(for: process)?.notifications[.mainWindowChanged], .unsupported,
                       "a rebuild keeps what it already learned is unsupported")
        XCTAssertEqual(complete(&state, process, generation, .focusedWindowChanged, nil), .ignored)
        XCTAssertEqual(reduce(&state, .callback(process, observerGeneration: generation, .focusedWindowChanged)),
                       .ignored)
        XCTAssertEqual(reduce(&state, .observerCreationResult(process, observerGeneration: 2, succeeded: true,
                                                              at: time(1))), .observerReady)
    }

    func testARebuildKeepsEachNotificationsBusyTierAndTheProcessesFirstAnswer() {
        var state = state([process])
        var generation = begin(&state, process, .titleChanged)
        _ = complete(&state, process, generation, .titleChanged, nil)
        XCTAssertEqual(refuse(&state, .focusedWindowChanged, at: 0), 10)
        XCTAssertEqual(refuse(&state, .focusedWindowChanged, at: 10), 30)
        generation = begin(&state, process, .focusedWindowChanged)
        XCTAssertEqual(complete(&state, process, generation, .focusedWindowChanged, .invalidObserver, 30),
                       .observerRebuildRequired(observerGeneration: 2))
        XCTAssertEqual(state.entry(for: process)?.hasAnswered, true, "a rebuild doesn't owe another first-answer rescan")
        _ = reduce(&state, .observerCreationResult(process, observerGeneration: 2, succeeded: true, at: time(31)))
        XCTAssertEqual(refuse(&state, .focusedWindowChanged, at: 40), 65,
                       "a wedged notification resumes its backoff instead of restarting at the shortest wait")
    }

    /// An app answering every new observer with an invalid element, while `AXObserverCreate` keeps
    /// succeeding, is rebuilt once at once and then on the sparse schedule, not as fast as it answers.
    func testRepeatedInvalidObserverRebuildsBackOffUntilANotificationSubscribes() {
        var state = state([process])
        var generation = begin(&state, process)
        XCTAssertEqual(complete(&state, process, generation, .focusedWindowChanged, .invalidObserver, 0),
                       .observerRebuildRequired(observerGeneration: 2))
        _ = reduce(&state, .observerCreationResult(process, observerGeneration: 2, succeeded: true, at: time(1)))
        generation = begin(&state, process)
        XCTAssertEqual(complete(&state, process, generation, .focusedWindowChanged, .invalidObserver, 2),
                       .observerRebuildDeferred(until: time(27)))
        XCTAssertEqual(reduce(&state, .beginObserverCreation(process, at: time(26))), .ignored)
        XCTAssertEqual(reduce(&state, .beginObserverCreation(process, at: time(27))),
                       .observerCreationStarted(observerGeneration: 4))
        _ = reduce(&state, .observerCreationResult(process, observerGeneration: 4, succeeded: true, at: time(27)))
        generation = begin(&state, process)
        XCTAssertEqual(complete(&state, process, generation, .focusedWindowChanged, .invalidObserver, 28),
                       .observerRebuildDeferred(until: time(78)), "each further rebuild doubles the wait")
        _ = reduce(&state, .beginObserverCreation(process, at: time(78)))
        _ = reduce(&state, .observerCreationResult(process, observerGeneration: 6, succeeded: true, at: time(78)))
        generation = begin(&state, process, .titleChanged)
        _ = complete(&state, process, generation, .titleChanged, nil, 79)
        generation = begin(&state, process)
        XCTAssertEqual(complete(&state, process, generation, .focusedWindowChanged, .invalidObserver, 80),
                       .observerRebuildRequired(observerGeneration: 7),
                       "a subscription since the last rebuild makes the next one immediate again")
    }

    func testACallbackThatBeatsItsSubscriptionResultIsAccepted() {
        var state = state([process])
        let generation = begin(&state, process, .titleChanged)
        XCTAssertEqual(reduce(&state, .callback(process, observerGeneration: generation, .titleChanged)), .callbackAccepted)
    }

    func testOtherFailuresSkipTheShortTier() {
        var state = state([process])
        let generation = begin(&state, process)
        XCTAssertEqual(complete(&state, process, generation, .focusedWindowChanged, .failure, 5),
                       .retryScheduled(at: time(30)))
    }

    func testCallbackIsAcceptedOnlyForASubscribedCapability() {
        var state = state([process])
        let generation = begin(&state, process, .mainWindowChanged)
        _ = complete(&state, process, generation, .mainWindowChanged, .failure)
        XCTAssertEqual(reduce(&state, .callback(process, observerGeneration: generation, .mainWindowChanged)),
                       .ignored)
        XCTAssertEqual(state.entry(for: process)?.notifications[.mainWindowChanged], .cooldown(until: time(25)),
                       "a callback for a capability in cooldown is ignored and leaves the cooldown in place")
    }

    func testPidGenerationReplacementKeepsOneFreshObserverState() {
        var state = state([process])
        let generation = begin(&state, process)
        XCTAssertEqual(reduce(&state, .processStarted(process)), .duplicateProcess)
        XCTAssertEqual(reduce(&state, .processStarted(replacement)), .processGenerationReplaced(process))
        XCTAssertEqual(state.entries.count, 1)
        XCTAssertNil(state.entry(for: process))
        XCTAssertEqual(state.entry(for: replacement), AxProcessObserverHealth(process: replacement))
        XCTAssertEqual(complete(&state, process, generation, .focusedWindowChanged, nil), .ignored)
    }

    func testTeardownCancelsGenerationAndLateWorkCannotReachPidReuse() {
        var state = state([process])
        let generation = begin(&state, process)
        XCTAssertEqual(reduce(&state, .teardown(replacement)), .ignored, "teardown is generation-checked")
        XCTAssertEqual(reduce(&state, .teardown(process)), .tornDown)
        XCTAssertTrue(state.entries.isEmpty)
        XCTAssertEqual(complete(&state, process, generation, .focusedWindowChanged, nil), .ignored)
        _ = reduce(&state, .processStarted(replacement))
        XCTAssertEqual(state.entry(for: replacement), AxProcessObserverHealth(process: replacement))
    }

    /// The set every app gets subscribed to is closed (`AxObserverHealthSpecs.md`, Capabilities), so a new
    /// capability fails here, which is the point.
    func testCapabilitySurfaceHasOnlyNarrowCoreNotifications() {
        let core = Set(AxNotificationCapability.allCases)
        XCTAssertEqual(core, [.focusedWindowChanged, .mainWindowChanged, .titleChanged,
                              .windowCreated, .elementDestroyed],
                       "a capability was added to the set every app gets subscribed to")
    }

    func testDestroyDeliveryOnlySuppressesTheMatchingWindowsNextProbe() {
        var correlation = AxDestroyCorrelation()
        correlation.note(10, at: 1)
        XCTAssertTrue(correlation.shouldProbe(11, at: 1.1))
        XCTAssertFalse(correlation.shouldProbe(10, at: 1.2))
        XCTAssertTrue(correlation.shouldProbe(10, at: 1.3), "the correlation is single-use")
    }

    func testStaleDestroyDeliveryDoesNotSuppressAProbe() {
        var correlation = AxDestroyCorrelation()
        correlation.note(10, at: 1)
        XCTAssertTrue(correlation.shouldProbe(10, at: 1 + AxDestroyCorrelation.horizon + 0.001))
    }

    func testAxNodeReplacementAlwaysKeepsTheWindow() {
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .foundReplacement, surfacePresent: false,
            isTabbed: false, groupShrank: false, groupGone: false, axQueryCoversWindow: true, appHidden: false), .replacementFound)
    }

    func testAxDestroyAndWindowServerAbsenceConfirmClose() {
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .noAnswer, surfacePresent: false,
            isTabbed: true, groupShrank: false, groupGone: false, axQueryCoversWindow: false, appHidden: false), .confirmedClosed)
    }

    func testRetainedSurfaceDoesNotShieldSemanticClose() {
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .absent, surfacePresent: true,
            isTabbed: false, groupShrank: false, groupGone: false, axQueryCoversWindow: true, appHidden: false), .confirmedClosed)
    }

    func testWholeTabGroupCloseConfirmsWhenNoPublishedWindowHostsTheGroup() {
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .absent, surfacePresent: true,
            isTabbed: true, groupShrank: false, groupGone: true, axQueryCoversWindow: true, appHidden: false), .confirmedClosed)
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .noAnswer, surfacePresent: true,
            isTabbed: true, groupShrank: false, groupGone: true, axQueryCoversWindow: true, appHidden: false), .inconclusive)
    }

    func testHiddenAppAbsenceRemainsPending() {
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .absent, surfacePresent: true,
            isTabbed: false, groupShrank: false, groupGone: false, axQueryCoversWindow: true, appHidden: true), .inconclusive)
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .absent, surfacePresent: true,
            isTabbed: true, groupShrank: true, groupGone: true, axQueryCoversWindow: true, appHidden: true), .inconclusive)
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .absent, surfacePresent: false,
            isTabbed: false, groupShrank: false, groupGone: false, axQueryCoversWindow: true, appHidden: true), .confirmedClosed)
    }

    func testAmbiguousTabAndOutOfScopeAbsencesRemainPending() {
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .absent, surfacePresent: true,
            isTabbed: true, groupShrank: false, groupGone: false, axQueryCoversWindow: true, appHidden: false), .inconclusive)
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .absent, surfacePresent: true,
            isTabbed: false, groupShrank: false, groupGone: false, axQueryCoversWindow: false, appHidden: false), .inconclusive)
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .absent, surfacePresent: true,
            isTabbed: true, groupShrank: true, groupGone: false, axQueryCoversWindow: true, appHidden: false), .confirmedClosed)
    }

    /// A background tab adopted by inactive-tab discovery and never selected has no tab count of its own.
    /// Its element ends while it lives (an app rebuilding its tree) and the app rebuilt its `AXTabGroup` too,
    /// so no published window names the old group token. A live sibling must still be asked and keep it,
    /// or `groupGone` alone condemns a live tab.
    func testATabWithoutItsOwnCountStillAsksItsSiblings() {
        let evidence = AxElementEndPolicy.siblingEvidence(siblings: [2, 3], previousTabCount: nil) { wid in
            (present: wid == 3, tabCount: nil)
        }
        XCTAssertTrue(evidence.mayLive)
        XCTAssertFalse(evidence.shrank)
    }

    func testAShrinkIsJudgedAgainstTheTabsOwnCount() {
        XCTAssertTrue(AxElementEndPolicy.siblingEvidence(siblings: [2], previousTabCount: 3) { _ in (true, 2) }.shrank)
        XCTAssertFalse(AxElementEndPolicy.siblingEvidence(siblings: [2], previousTabCount: 3) { _ in (true, 3) }.shrank)
        XCTAssertFalse(AxElementEndPolicy.siblingEvidence(siblings: [2], previousTabCount: nil) { _ in (true, 1) }.shrank)
        XCTAssertFalse(AxElementEndPolicy.siblingEvidence(siblings: [2], previousTabCount: 3) { _ in (false, nil) }.mayLive)
    }

    /// A tab is judged on its group's evidence before AX coverage is consulted: coverage governs non-tab windows.
    func testATabCloseDoesNotNeedAxCoverage() {
        XCTAssertEqual(AxElementEndPolicy.decide(ax: .absent, surfacePresent: true,
            isTabbed: true, groupShrank: true, groupGone: false, axQueryCoversWindow: false, appHidden: false), .confirmedClosed)
    }
}
