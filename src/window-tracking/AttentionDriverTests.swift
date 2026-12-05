import XCTest
import CoreGraphics

final class AttentionDriverTests: XCTestCase {
    private let pid: pid_t = 10
    private let otherPid: pid_t = 20

    /// Every wid belongs to `pid` and stands for itself, unless a test says otherwise.
    private func context(representatives: [CGWindowID: CGWindowID] = [:], untracked: Set<CGWindowID> = [],
                         answerPending: Set<pid_t> = []) -> AttentionDriver.Context {
        AttentionDriver.Context(
            generation: { ProcessGeneration(pid: $0, generation: 1) },
            representativeOf: { untracked.contains($0) ? nil : representatives[$0] ?? $0 },
            frontmostPid: { nil },
            answerPending: { answerPending.contains($0) })
    }

    private func activated(_ driver: inout AttentionDriver, _ pid: pid_t) {
        _ = driver.decide(.appActivated(pid: pid, now: 0), context: context())
    }

    // MARK: what is, and is not, attention

    /// The load-bearing one: an 808 is not a member of the vocabulary at all, so it declines without needing
    /// a rule to decline with. Every WindowServer order and focus event maps to nothing.
    func testPhysicalEventsAreNotAttention() {
        var driver = AttentionDriver()
        activated(&driver, pid)
        let before = driver.attention
        for input: ReducerInput in [.windowFocused(wid: 5, now: 1),
                                    .windowOrderedIn(wid: 5, now: 1, inSpaceTransition: false),
                                    .windowOrderedOut(wid: 5, inSpaceTransition: false),
                                    .zOrderRead(widsTopFirst: [5])] {
            let outcome = driver.decide(input, context: context())
            XCTAssertNil(outcome.wid, "\(input) moved the front")
            XCTAssertNil(outcome.readPid)
            XCTAssertEqual(driver.attention, before, "\(input) reached the model")
        }
    }

    func testSpaceAndDiscoveryInputsNameNothing() {
        var driver = AttentionDriver()
        let outcome = driver.decide(.spacesSynced(windowToSpaces: [:], queried: [],
            answered: [], placedByWindowServer: [], topologyChanged: false), context: context())
        XCTAssertNil(outcome.wid)
        XCTAssertNil(outcome.readPid)
        XCTAssertEqual(driver.attention, AttentionModelState())
    }

    // MARK: the two levels

    /// An activation of an app nobody has answered for is where the bounded read fires. It is the one
    /// hole nothing else fills, because a plain activation names no window from any source.
    func testActivationWithNoFactAsksForARead() {
        var driver = AttentionDriver()
        let outcome = driver.decide(.appActivated(pid: pid, now: 0), context: context())
        XCTAssertNil(outcome.wid)
        XCTAssertEqual(outcome.readPid, pid)
    }

    /// Repeated activations while the first bounded call is still in flight share that call. Besides saving
    /// IPC, this leaves one unambiguous issue sequence for the answer to consume.
    func testRepeatedFactlessActivationDoesNotDuplicateTheRead() {
        var driver = AttentionDriver()
        let first = driver.decide(.appActivated(pid: pid, now: 0), context: context())
        let second = driver.decide(.appActivated(pid: pid, now: 1), context: context())
        XCTAssertEqual(first.readPid, pid)
        XCTAssertNil(second.readPid)
        XCTAssertNil(second.wid)
    }

    /// An app's own answer puts its window in front once that app is the front process.
    func testAnAppAnswerFrontsItsWindow() {
        var driver = AttentionDriver()
        activated(&driver, pid)
        let outcome = driver.decide(.axFocusedWindowRead(pid: pid, wid: 2, viaActivationRead: false),
            context: context())
        XCTAssertEqual(outcome.wid, 2)
    }

    func testSemanticAnswerKeepsIngressOrderAcrossSettleDelay() {
        var driver = AttentionDriver()
        activated(&driver, pid)
        let offer = driver.offerSemantic(pid: pid, wid: 1, context: context())!
        let click = driver.stampDirected()
        XCTAssertEqual(driver.decideDirected(pid: pid, wid: 2, sequence: click,
            context: context()).wid, 2)
        let late = driver.decideSemantic(offer, context: context())
        XCTAssertNil(late.wid)
        XCTAssertEqual(driver.attention.visibleFront?.wid, 2)
    }

    /// Every namer writes a fact and never a command: an answer from an app the user is NOT in records
    /// the fact and moves nothing. It is not refused, and it is not thrown away.
    func testAnAnswerFromABackgroundAppIsRecordedAndMovesNothing() {
        var driver = AttentionDriver()
        activated(&driver, pid)
        let outcome = driver.decide(.axFocusedWindowRead(pid: otherPid, wid: 9, viaActivationRead: false),
            context: context())
        XCTAssertNil(outcome.wid)
        XCTAssertEqual(driver.attention.focusedWindow[ProcessGeneration(pid: otherPid, generation: 1)]?.observed.wid, 9)
    }

    /// ...and activating that app later lands on the window it named, with no read needed.
    func testTheRecordedFactIsWhatTheNextActivationLandsOn() {
        var driver = AttentionDriver()
        activated(&driver, pid)
        _ = driver.decide(.axFocusedWindowRead(pid: otherPid, wid: 9, viaActivationRead: false),
            context: context())
        let outcome = driver.decide(.appActivated(pid: otherPid, now: 1),
            context: context())
        XCTAssertEqual(outcome.wid, 9)
        XCTAssertNil(outcome.readPid)
    }

    /// The model keeps the wid the app actually named, not only the tab representative that existed then.
    /// On a later activation the current group mapping is applied, so regrouping cannot stale the cache.
    func testCachedFactUsesTheCurrentRepresentative() {
        var driver = AttentionDriver()
        activated(&driver, pid)
        _ = driver.decide(.axFocusedWindowRead(pid: pid, wid: 8, viaActivationRead: true),
            context: context(representatives: [8: 3]))
        activated(&driver, otherPid)
        let outcome = driver.decide(.appActivated(pid: pid, now: 2),
            context: context(representatives: [8: 4]))
        XCTAssertEqual(outcome.wid, 4)
        XCTAssertEqual(outcome.observedWid, 8)
        XCTAssertNil(outcome.readPid)
    }

    /// A cached fact whose window no longer has a tracked representative is erased on activation, and the
    /// activation is factless again: it asks for a read instead of fronting a wid the reducer cannot apply.
    func testAnActivationOnAnUntrackedCachedWindowReadsInstead() {
        var driver = AttentionDriver()
        activated(&driver, pid)
        _ = driver.decide(.axFocusedWindowRead(pid: pid, wid: 5, viaActivationRead: true), context: context())
        activated(&driver, otherPid)
        let outcome = driver.decide(.appActivated(pid: pid, now: 2), context: context(untracked: [5]))
        XCTAssertNil(outcome.wid)
        XCTAssertEqual(outcome.readPid, pid)
        XCTAssertNil(driver.attention.focusedWindow[ProcessGeneration(pid: pid, generation: 1)])
    }

    /// The click names both levels at once, so it fronts a window of an app that has not activated yet. This
    /// is the only source that survives an app too busy to answer.
    func testAClickFrontsItsWindowWithoutWaitingForTheActivation() {
        var driver = AttentionDriver()
        activated(&driver, pid)
        let click = driver.stampDirected()
        let outcome = driver.decideDirected(pid: otherPid, wid: 9, sequence: click,
            context: context())
        XCTAssertEqual(outcome.wid, 9)
    }

    /// The click arrived first but waited for its window's discovery, and the app answered meanwhile: the
    /// answer is the newer evidence and stands.
    func testAClickThatWaitedForDiscoveryLosesToTheAnswerTheAppGaveAfterIt() {
        var driver = AttentionDriver()
        activated(&driver, pid)
        let click = driver.stampDirected()
        let offer = driver.offerSemantic(pid: pid, wid: 2, context: context())!
        XCTAssertTrue(driver.takeSettled(offer))
        XCTAssertEqual(driver.decideSemantic(offer, context: context()).wid, 2)
        XCTAssertNil(driver.decideDirected(pid: pid, wid: 1, sequence: click, context: context()).wid)
        XCTAssertEqual(driver.attention.visibleFront?.wid, 2)
    }

    /// The fact names the window the app named; the tile standing for it is looked up when the context is read,
    /// so a regroup since then is followed.
    func testTheCurrentContextFollowsARegroupSinceTheAnswer() {
        var driver = AttentionDriver()
        activated(&driver, pid)
        _ = driver.decide(.axFocusedWindowRead(pid: pid, wid: 5, viaActivationRead: false), context: context())
        XCTAssertEqual(driver.currentUserContext(context(representatives: [5: 7])).wid, 7)
    }

    /// #6055: AltTab's own switch names nothing. When the focus did not take, no activation follows, and the
    /// read AltTab makes of the target app afterwards is a fact about that app, so the front stays where the
    /// OS left it.
    func testAFocusThatDidNotTakeLeavesTheFrontAlone() {
        var driver = AttentionDriver()
        activated(&driver, pid)
        _ = driver.decide(.axFocusedWindowRead(pid: pid, wid: 2, viaActivationRead: false), context: context())
        let outcome = driver.decide(.axFocusedWindowRead(pid: otherPid, wid: 9, viaActivationRead: false),
            context: context())
        XCTAssertNil(outcome.wid)
        XCTAssertEqual(driver.attention.visibleFront?.wid, 2)
    }

    /// Picking another window of an app AltTab has just asked to switch: the activation arrives before the
    /// app has answered, and its cached answer is the window the user is leaving. Fronting that one would
    /// leave it at the top of the order until the real answer lands, and one tile from the next default pick.
    func testAnActivationWeAreStillWaitingOnDoesNotFrontTheCachedWindow() {
        var driver = AttentionDriver()
        activated(&driver, otherPid)
        _ = driver.decide(.axFocusedWindowRead(pid: pid, wid: 2, viaActivationRead: false), context: context())
        let activation = driver.decide(.appActivated(pid: pid, now: 1),
            context: context(answerPending: [pid]))
        XCTAssertNil(activation.wid)
        XCTAssertNil(activation.readPid, "the read that answers this one is already out")
        let answer = driver.decide(.axFocusedWindowRead(pid: pid, wid: 5, viaActivationRead: false),
            context: context())
        XCTAssertEqual(answer.wid, 5)
    }

    /// An app that answers with a background tab names the tile that stands for it, since that is what the
    /// switcher draws.
    func testAnAnswerMapsThroughTheTabRepresentative() {
        var driver = AttentionDriver()
        activated(&driver, pid)
        let outcome = driver.decide(.axFocusedWindowRead(pid: pid, wid: 8, viaActivationRead: false),
            context: context(representatives: [8: 3]))
        XCTAssertEqual(outcome.wid, 3)
        XCTAssertEqual(outcome.observedWid, 8, "the tile is what moves; the wid the app named is reported")
    }

    /// Unknown is a value: an app that cannot say which of its windows is focused does not get one
    /// guessed for it from stacking order. The bounded read coming back empty is the one input that says so.
    func testAnAppThatCannotAnswerMovesNothing() {
        var driver = AttentionDriver()
        activated(&driver, pid)
        let outcome = driver.decide(.axFocusedWindowReadFailed(pid: pid), context: context())
        XCTAssertNil(outcome.wid)
    }

    // MARK: settling an app's answers

    /// #5974: Chrome raises its four windows while already frontmost, answering once per window, and ends on
    /// the window it started on. Every timer fires, and only the last answer gets through.
    func testARunOfAnswersCommitsOnceWithTheLastWindow() {
        var driver = AttentionDriver()
        let offers = [CGWindowID(1), 2, 3, 1].map { driver.offerSemantic(pid: pid, wid: $0, context: context())! }
        XCTAssertEqual(offers.filter { driver.takeSettled($0) }.map(\.wid), [1],
                       "the run committed more than its final answer")
    }

    /// One answer with nothing behind it is not a burst: it commits, once.
    func testAQuietAnswerCommitsItself() {
        var driver = AttentionDriver()
        let offer = driver.offerSemantic(pid: pid, wid: 7, context: context())!
        XCTAssertTrue(driver.takeSettled(offer))
        XCTAssertFalse(driver.takeSettled(offer), "the answer committed twice")
    }

    /// A talkative app must not hold up a quiet one's answer.
    func testTwoAppsSettleIndependently() {
        var driver = AttentionDriver()
        let quiet = driver.offerSemantic(pid: otherPid, wid: 100, context: context())!
        _ = driver.offerSemantic(pid: pid, wid: 1, context: context())
        _ = driver.offerSemantic(pid: pid, wid: 2, context: context())
        XCTAssertTrue(driver.takeSettled(quiet), "one app's burst swallowed another app's answer")
    }

    /// A pending answer names a window of a process that has gone. A reused pid must not inherit it.
    func testAProcessExitDropsItsPendingAnswer() {
        var driver = AttentionDriver()
        let offer = driver.offerSemantic(pid: pid, wid: 1, context: context())!
        driver.processExited(ProcessGeneration(pid: pid, generation: 1))
        XCTAssertFalse(driver.takeSettled(offer))
    }

    // MARK: process generations

    /// A relaunched pid does not inherit the dead process's facts.
    func testRelaunchedPidDoesNotInheritTheDeadProcessesFact() {
        var driver = AttentionDriver()
        activated(&driver, pid)
        _ = driver.decide(.axFocusedWindowRead(pid: pid, wid: 2, viaActivationRead: false), context: context())
        driver.processExited(ProcessGeneration(pid: pid, generation: 1))
        let relaunched = AttentionDriver.Context(
            generation: { ProcessGeneration(pid: $0, generation: 2) },
            representativeOf: { $0 },
            frontmostPid: { nil },
            answerPending: { _ in false })
        let outcome = driver.decide(.appActivated(pid: pid, now: 1),
            context: relaunched)
        XCTAssertNil(outcome.wid)
        XCTAssertEqual(outcome.readPid, pid, "the new generation starts with no fact of its own")
    }

    /// Per-process monotonicity: the bounded read's answer carries the sequence it was ISSUED at, so an
    /// app that spoke for itself in the meantime keeps the last word.
    func testTheBoundedReadLosesToAnAnswerThatOvertookIt() {
        var driver = AttentionDriver()
        let outcome = driver.decide(.appActivated(pid: pid, now: 0), context: context())
        XCTAssertEqual(outcome.readPid, pid)
        _ = driver.decide(.axFocusedWindowRead(pid: pid, wid: 3, viaActivationRead: false), context: context())
        let late = driver.decide(.axFocusedWindowRead(pid: pid, wid: 1, viaActivationRead: true), context: context())
        XCTAssertNil(late.wid)
        XCTAssertEqual(driver.attention.visibleFront?.wid, 3)
    }

    /// A failed read releases its in-flight slot, so the next factless activation asks again.
    func testAFailedReadLetsTheNextFactlessActivationReadAgain() {
        var driver = AttentionDriver()
        XCTAssertEqual(driver.decide(.appActivated(pid: pid, now: 0), context: context()).readPid, pid)
        _ = driver.decide(.axFocusedWindowReadFailed(pid: pid), context: context())
        XCTAssertEqual(driver.decide(.appActivated(pid: pid, now: 1), context: context()).readPid, pid)
    }

    /// A failed factless read is forgotten, and once the app later supplies a fact its next activation does
    /// not spend another IPC verifying the fact it just supplied.
    func testAFailedReadDoesNotCauseAnotherReadAfterTheAppAnswers() {
        var driver = AttentionDriver()
        XCTAssertEqual(driver.decide(.appActivated(pid: pid, now: 0),
            context: context()).readPid, pid)
        _ = driver.decide(.axFocusedWindowReadFailed(pid: pid), context: context())
        _ = driver.decide(.axFocusedWindowRead(pid: pid, wid: 3, viaActivationRead: false), context: context())
        XCTAssertEqual(driver.attention.visibleFront?.wid, 3)
        let next = driver.decide(.appActivated(pid: pid, now: 1), context: context())
        XCTAssertEqual(driver.attention.visibleFront?.wid, 3)
        XCTAssertNil(next.readPid)
    }

    /// Destroying the cached target clears the per-app fact. The next plain activation asks the app again
    /// instead of emitting attention for a wid the reducer can no longer apply.
    func testDestroyedCachedWindowMakesTheNextActivationReadAgain() {
        var driver = AttentionDriver()
        _ = driver.decide(.appActivated(pid: pid, now: 0), context: context())
        _ = driver.decide(.axFocusedWindowRead(pid: pid, wid: 3, viaActivationRead: true), context: context())
        _ = driver.decide(.windowDestroyed(wid: 3), context: context())
        let next = driver.decide(.appActivated(pid: pid, now: 1), context: context())
        XCTAssertNil(next.wid)
        XCTAssertEqual(next.readPid, pid)
    }

    /// The answer is attributed to the pid the observer reported. This holds by construction (the driver
    /// takes no wid-to-pid lookup), so a recycled or not-yet-tracked wid cannot re-attribute it.
    func testSemanticAnswerUsesTheProvidersPid() {
        var driver = AttentionDriver()
        activated(&driver, otherPid)
        let offer = driver.offerSemantic(pid: otherPid, wid: 9, context: context())!
        let outcome = driver.decideSemantic(offer, context: context())
        XCTAssertEqual(outcome.wid, 9)
        XCTAssertEqual(driver.attention.visibleFront?.process.pid, otherPid)
    }
}
