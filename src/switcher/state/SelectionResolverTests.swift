import XCTest

/// Scenarios pinning which tile is highlighted while the switcher is open. Most tests build an explicit
/// `SelectionInputs` and assert on the `SelectionDecision` the kernel returns; the helper kernels are
/// tested directly. Groups:
///   - A: the default pick, re-derived until the user moves the selection
///   - B: the user's chosen tile stays selected while the list reorders (#5665)
///   - C: the user's window closed or filtered out, and the heir of a shortcut action
///   - E: edge cases
///   - F, G: the window the user is on is filtered out of the list (#5941, #5960)
///   - H: re-anchoring the hover
final class SelectionResolverTests: XCTestCase {
    // MARK: - Builders

    /// Concise window builder. Defaults model the common case: visible, non-minimized, non-windowless.
    private func w(_ id: String, focusOrder: Int = 0, visible: Bool = true,
                   minimized: Bool = false, windowless: Bool = false,
                   appearedAfterSummon: Bool = false) -> SelectionWindow {
        SelectionWindow(id: id, visible: visible, lastFocusOrder: focusOrder,
                        isMinimized: minimized, isWindowlessApp: windowless,
                        appearedAfterSummon: appearedAfterSummon)
    }

    /// Mid-session refresh with most knobs in their default position. The test customizes only
    /// what its scenario cares about.
    private func inputs(list: [SelectionWindow],
                       selectedIndex: Int = 0,
                       selectedTarget: String? = nil,
                       useLastFocusedRule: Bool = false,
                       // true: the target is one the USER picked. Production starts at false; the default-pick
                       // cases pass false, and a nil target re-derives the default either way.
                       userPickedSelection: Bool = true,
                       // nil: the visible count at the summon, i.e. nothing arrived since
                       visibleCountAtSummon: Int? = nil,
                       // true: the window the user is on is tile 0; the F cases pass false
                       currentWindowIsDrawn: Bool = true) -> SelectionInputs {
        SelectionInputs(list: list,
                        selectedIndex: selectedIndex,
                        selectedTarget: selectedTarget,
                        useLastFocusedRule: useLastFocusedRule,
                        visibleCountAtSummon: visibleCountAtSummon ?? list.filter { $0.visible }.count,
                        userPickedSelection: userPickedSelection,
                        currentWindowIsDrawn: currentWindowIsDrawn)
    }

    // MARK: - A. Initial pick (`selectedTarget == nil`)

    /// A1. No windows at all — wrapper clears `selectedTarget` / `hoveredIndex`.
    func testInitialPickEmptyList() {
        let i = inputs(list: [])
        XCTAssertEqual(SelectionResolver.decide(i), .clearTargetAndHover)
    }

    /// A2. Single visible window — cycle from 0 wraps back to 0; that's the only choice.
    func testInitialPickSingleVisible() {
        let i = inputs(list: [w("a")])
        XCTAssertEqual(SelectionResolver.decide(i), .resetThenSelect(0))
    }

    /// A3. Default Cmd-Tab behavior: cycle off slot 0 to slot 1 ("previous app").
    func testInitialPickTwoVisibleDefaultRules() {
        let i = inputs(list: [w("a"), w("b")])
        XCTAssertEqual(SelectionResolver.decide(i), .resetThenSelect(1))
    }

    /// A4. Edge case: both top windows minimized, pick index 0 instead of cycling.
    func testInitialPickTopTwoMinimized() {
        let i = inputs(list: [w("a", minimized: true), w("b", minimized: true), w("c")])
        XCTAssertEqual(SelectionResolver.decide(i), .resetThenSelect(0))
    }

    /// A4b. `Minimized windows: Hide` keeps the hidden minimized windows at their MRU place: the edge case must not
    /// read them, or the switcher opens with nothing selected while a tile is drawn.
    func testInitialPickTopTwoMinimizedButHidden() {
        let i = inputs(list: [w("a", visible: false, minimized: true), w("b", visible: false, minimized: true), w("c")],
                       userPickedSelection: false)
        XCTAssertEqual(SelectionResolver.decide(i), .resetThenSelect(2))
        XCTAssertEqual(SelectionResolver.initialPickIndex(i), 2)
    }

    /// A4c. The edge case applies to the first two drawn windows, past a hidden one at the front.
    func testInitialPickTopTwoDrawnMinimizedBehindHidden() {
        let list = [w("a", visible: false, minimized: true), w("b", minimized: true), w("c", minimized: true), w("d")]
        XCTAssertEqual(SelectionResolver.initialPickIndex(inputs(list: list)), 1)
    }

    /// A5. Alpha/space ordering with frontmost set — pick the lowest-`lastFocusOrder` visible
    /// non-windowless window, regardless of its slot position in the alpha-sorted list.
    func testInitialPickUseLastFocusedRule() {
        let list = [w("a", focusOrder: 5), w("b", focusOrder: 0), w("c", focusOrder: 3)]
        let i = inputs(list: list, useLastFocusedRule: true)
        XCTAssertEqual(SelectionResolver.decide(i), .resetThenSelect(1))
    }

    /// A6. All windows filtered out. Same as A1 — empty visible list.
    func testInitialPickAllInvisible() {
        let list = [w("a", visible: false), w("b", visible: false), w("c", visible: false)]
        let i = inputs(list: list)
        XCTAssertEqual(SelectionResolver.decide(i), .clearTargetAndHover)
    }

    /// A5 corollary: windowless app entries are skipped when scanning for
    /// the lowest `lastFocusOrder` — they're not real windows the user can pick.
    func testInitialPickSkipsWindowlessInLastFocusedRule() {
        let list = [
            w("dock", focusOrder: 0, windowless: true),
            w("real", focusOrder: 1),
            w("other", focusOrder: 2),
        ]
        let i = inputs(list: list, useLastFocusedRule: true)
        XCTAssertEqual(SelectionResolver.decide(i), .resetThenSelect(1))
    }

    /// A7. The DEFAULT selection keeps tracking the model until the user touches it. Captured live: the
    /// switcher opens while the window set is still settling (tabs grouping, Spaces settling), so the "second
    /// visible" of that instant isn't the one that ends up there. The default must be re-derived, NOT locked
    /// onto whatever occupied the slot mid-churn.
    func testDefaultSelectionRetracksModelUntilUserPicks() {
        // Mid-churn the real 2nd window was hidden, so the default landed on "other" at slot 2 and became the
        // target. Now the model has settled and "prev" is the 2nd visible — the default must move to it.
        let settled = [w("current"), w("prev"), w("other")]
        let i = inputs(list: settled, selectedIndex: 2, selectedTarget: "other", userPickedSelection: false)
        XCTAssertEqual(SelectionResolver.decide(i), .resetThenSelect(1),
                       "an untouched default must re-derive, not follow the window it happened to land on")
    }

    /// A8. The same target, but the USER chose it — now it is a commitment and must be followed (#5665).
    func testUserPickedTargetIsFollowedNotRederived() {
        let settled = [w("current"), w("prev"), w("other")]
        let i = inputs(list: settled, selectedIndex: 2, selectedTarget: "other", userPickedSelection: true)
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(2))
    }

    /// `performUserSelection` marks the pick as committed before its body moves the selection, so the next
    /// decision follows the target instead of re-deriving the default.
    func testPerformUserSelectionMarksThePickAsCommitted() {
        let session = SwitcherSession()
        session.performUserSelection {
            XCTAssertTrue(session.userPickedSelection)
            session.selectedIndex = 2
            session.selectedTarget = "other"
        }
        let settled = [w("current"), w("prev"), w("other")]
        let i = inputs(list: settled, selectedIndex: session.selectedIndex,
            selectedTarget: session.selectedTarget, userPickedSelection: session.userPickedSelection)
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(2))
    }

    /// A9. The captured failure end-to-end: the default locked onto a window that then slid down the list as
    /// the model settled, dragging the highlight to a nonsense slot. Re-deriving keeps it on the 2nd visible.
    func testDefaultDoesNotTrailAWindowThatSlidDownTheList() {
        // "textedit" was the 2nd visible mid-churn (slot 2, since slot 1 was hidden); once the Finder windows
        // resolved it sits at slot 5 — following it there is exactly the bug.
        let settled = [w("finderA"), w("finderB"), w("chrome"), w("slack"), w("claude"), w("textedit")]
        let i = inputs(list: settled, selectedIndex: 2, selectedTarget: "textedit", userPickedSelection: false)
        XCTAssertEqual(SelectionResolver.decide(i), .resetThenSelect(1))
    }

    // MARK: - B. Preserve target across reorders — the #5665 regression cluster

    /// B1. Trivial preservation — target's still at its index after a benign refresh.
    func testPreserveTargetSameIndex() {
        let list = [w("a", focusOrder: 0), w("b", focusOrder: 1)]
        let i = inputs(list: list, selectedIndex: 1, selectedTarget: "b")
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(1))
    }

    /// B2. #5665 regression — user picked "b" at slot 1, then Photoshop ("p") finished launching
    /// and stole focus. List reorders so p=0, a=1, b=2. The user's selection must follow "b" to
    /// slot 2, a higher index. Re-picking from scratch would jump the highlight.
    func testPreserveTargetMovedToHigherIndexAfterPhotoshopLaunch() {
        let listAfterReorder = [
            w("p", focusOrder: 0), // Photoshop just launched, top of MRU
            w("a", focusOrder: 1), // was the front app
            w("b", focusOrder: 2), // user's pick, now one slot later
        ]
        let i = inputs(list: listAfterReorder, selectedIndex: 1, selectedTarget: "b")
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(2),
                       "regression for #5665 — the user picked 'b'; the highlight must follow 'b' " +
                       "to its new slot, not jump back to a 'previous app' re-pick.")
    }

    /// B3. Same as B2 but the target moved to a lower index, from 4 to 2: windows ahead of it closed and
    /// the list reordered.
    func testPreserveTargetMovedToLowerIndex() {
        let list = [w("a", focusOrder: 0), w("b", focusOrder: 1),
                    w("target", focusOrder: 2), w("c", focusOrder: 3)]
        let i = inputs(list: list, selectedIndex: 4, selectedTarget: "target")
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(2),
                       "regression for #5665 — target moved to a different slot; highlight must follow.")
    }

    /// B5. New window appears at the END of the list — target slot is unchanged.
    func testPreserveTargetNewWindowAppended() {
        let list = [
            w("a", focusOrder: 0),
            w("b", focusOrder: 1),
            w("newly-launched", focusOrder: 99), // appended via Windows.appendWindow
        ]
        let i = inputs(list: list, selectedIndex: 1, selectedTarget: "b")
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(1))
    }

    /// B6. Multiple sequential reorders during one session — the target tracks correctly across
    /// every refresh. Simulates a chatty Electron app firing focus events repeatedly.
    func testPreserveTargetAcrossMultipleReorders() {
        // Step 1: user picks "b" at slot 1.
        let step1 = inputs(
            list: [w("a", focusOrder: 0), w("b", focusOrder: 1), w("c", focusOrder: 2)],
            selectedIndex: 1, selectedTarget: "b")
        XCTAssertEqual(SelectionResolver.decide(step1), .selectAt(1))
        // Step 2: c steals focus. List reorders: c=0, a=1, b=2. Target now at index 2.
        let step2 = inputs(
            list: [w("c", focusOrder: 0), w("a", focusOrder: 1), w("b", focusOrder: 2)],
            selectedIndex: 1, selectedTarget: "b")
        XCTAssertEqual(SelectionResolver.decide(step2), .selectAt(2))
        // Step 3: a steals focus back. List reorders: a=0, c=1, b=2. Target stays at index 2.
        let step3 = inputs(
            list: [w("a", focusOrder: 0), w("c", focusOrder: 1), w("b", focusOrder: 2)],
            selectedIndex: 2, selectedTarget: "b")
        XCTAssertEqual(SelectionResolver.decide(step3), .selectAt(2))
    }

    // MARK: - C. Target removed / no longer visible

    func testActionFollowsTargetAfterRemovalBeforeItsIndex() {
        XCTAssertEqual(SelectionResolver.selectedWindow(in: ["a", "c", "d"], at: 2, target: "c", id: { $0 }), "c")
    }

    func testActionFollowsTargetAfterItsIndexFallsOutOfBounds() {
        XCTAssertEqual(SelectionResolver.selectedWindow(in: ["a", "c"], at: 2, target: "c", id: { $0 }), "c")
    }

    func testActionFollowsTargetAfterInsertionAndReordering() {
        XCTAssertEqual(SelectionResolver.selectedWindow(in: ["new", "c", "a", "b"], at: 2, target: "c", id: { $0 }), "c")
    }

    func testActionDoesNotInheritARemovedTargetsIndex() {
        XCTAssertNil(SelectionResolver.selectedWindow(in: ["a", "b", "d"], at: 2, target: "c", id: { $0 }))
        XCTAssertNil(SelectionResolver.selectedWindow(in: [String](), at: 0, target: "c", id: { $0 }))
    }

    func testActionWithoutATargetUsesOnlyAValidIndex() {
        XCTAssertEqual(SelectionResolver.selectedWindow(in: ["a", "b"], at: 1, target: nil, id: { $0 }), "b")
        XCTAssertNil(SelectionResolver.selectedWindow(in: ["a"], at: -1, target: nil, id: { $0 }))
        XCTAssertNil(SelectionResolver.selectedWindow(in: ["a"], at: 1, target: nil, id: { $0 }))
    }

    /// C1. User's picked window closed externally. The id is no longer in the list, and the previous
    /// `selectedIndex` is still drawn, so the selection stays there.
    func testTargetRemovedKeepsSelectedIndexWhenStillVisible() {
        // Originally: [a, b, c, d]; user picked "c" at index 2. Then "c" closed:
        let list = [w("a", focusOrder: 0), w("b", focusOrder: 1), w("d", focusOrder: 3)]
        let i = inputs(list: list, selectedIndex: 2, selectedTarget: "c")
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(2))
    }

    /// C1 variant: original `selectedIndex` is now out of bounds for the smaller list.
    func testTargetRemovedSelectedIndexOutOfBounds() {
        // Originally 4 windows, selectedIndex=3. Then targets+others closed: only [a, b] left.
        let list = [w("a", focusOrder: 0), w("b", focusOrder: 1)]
        let i = inputs(list: list, selectedIndex: 3, selectedTarget: "d")
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(1))
    }

    /// C2. Target still in `list` but filtered out by `visible == false` (e.g. its app went to a
    /// non-visible Space). Same flow as C1 — target lookup excludes invisible.
    func testTargetBecameInvisible() {
        let list = [w("a"), w("b", visible: false), w("c")]
        let i = inputs(list: list, selectedIndex: 1, selectedTarget: "b")
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(0))
    }

    /// C2 variant: nothing drawn comes before the vanished target, so the next drawn window takes the
    /// selection rather than the last tile.
    func testTargetBecameInvisibleWithNothingDrawnBeforeIt() {
        let list = [w("target", visible: false), w("a"), w("b"), w("c")]
        let i = inputs(list: list, selectedIndex: 0, selectedTarget: "target")
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(1))
    }

    /// C3. Target removed AND list emptied — `clearTargetAndHover` path takes over.
    func testTargetRemovedAndListEmptied() {
        let i = inputs(list: [], selectedIndex: 0, selectedTarget: "gone")
        XCTAssertEqual(SelectionResolver.decide(i), .clearTargetAndHover)
    }

    /// C4. Target was at slot 0, closed; only one visible window remains.
    func testTargetRemovedOnlyOneLeft() {
        // Originally [other, target]; target closed. Now: [other].
        let list = [w("other")]
        let i = inputs(list: list, selectedIndex: 0, selectedTarget: "target")
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(0))
    }

    /// C6. Closing the frontmost window A1 makes its app focus A2. Whether that focus bump lands before or
    /// after the removal, the selection ends on A2, the window after A1 when the user pressed the key.
    /// `focusFirst` is the control (a target still present is followed, the fallback does not override it);
    /// `thenRemoval` is the case the plain rule gets wrong; `removalFirst` agrees with the plain rule.
    func testActionHeirIsTheSameWhicheverOrderFocusAndRemovalArrive() {
        let fallback = SelectionResolver.removalFallback([w("A1"), w("A2"), w("B")], target: "A1", tabSiblings: [])
        var focusFirst = inputs(list: [w("A2"), w("A1"), w("B")], selectedIndex: 0, selectedTarget: "A1")
        focusFirst.removalFallback = fallback
        XCTAssertEqual(SelectionResolver.decide(focusFirst), .selectAt(1))
        var thenRemoval = inputs(list: [w("A2"), w("B")], selectedIndex: 1, selectedTarget: "A1")
        thenRemoval.removalFallback = fallback
        XCTAssertEqual(SelectionResolver.decide(thenRemoval), .selectAt(0))
        var removalFirst = inputs(list: [w("A2"), w("B")], selectedIndex: 0, selectedTarget: "A1")
        removalFirst.removalFallback = fallback
        XCTAssertEqual(SelectionResolver.decide(removalFirst), .selectAt(0))
    }

    /// C7. Closing a native tab leaves its window open, drawn by a tab that was hidden at the press. That tab
    /// keeps the selection wherever it sorts, ahead of the window that was next.
    func testActionHeirPrefersTheTabSiblingThatTookTheTile() {
        let before = [w("X"), w("T1"), w("Y"), w("T2", visible: false)]
        var i = inputs(list: [w("X"), w("Y"), w("T2")], selectedIndex: 1, selectedTarget: "T1")
        i.removalFallback = SelectionResolver.removalFallback(before, target: "T1", tabSiblings: ["T1", "T2"])
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(2))
    }

    /// C7b. With tabs shown as separate windows, a sibling is an ordinary tile: the next window inherits.
    func testActionHeirIgnoresTabSiblingsThatWereAlreadyDrawn() {
        let before = [w("X"), w("T1"), w("Y"), w("T2")]
        var i = inputs(list: [w("X"), w("Y"), w("T2")], selectedIndex: 1, selectedTarget: "T1")
        i.removalFallback = SelectionResolver.removalFallback(before, target: "T1", tabSiblings: ["T1", "T2"])
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(1))
    }

    /// C8. Quitting an app takes its other windows too; the heir is the first neighbor still drawn.
    func testActionHeirSkipsNeighborsThatLeftToo() {
        var i = inputs(list: [w("X"), w("A2", visible: false), w("B")], selectedIndex: 1, selectedTarget: "A1")
        i.removalFallback = SelectionResolver.removalFallback([w("X"), w("A1"), w("A2"), w("B")], target: "A1", tabSiblings: [])
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(2))
    }

    /// C9. Nothing drawn after the target: the heir is the nearest window before it, wherever it moved to.
    func testActionHeirFallsBackToTheNearestPrecedingWindow() {
        var i = inputs(list: [w("Y"), w("X")], selectedIndex: 2, selectedTarget: "A1")
        i.removalFallback = SelectionResolver.removalFallback([w("X"), w("Y"), w("A1")], target: "A1", tabSiblings: [])
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(0))
    }

    /// C10. A fallback recorded for another window is ignored: the plain rule applies.
    func testActionHeirIgnoredForAnotherTarget() {
        var i = inputs(list: [w("A2"), w("X"), w("B")], selectedIndex: 2, selectedTarget: "Y")
        i.removalFallback = SelectionResolver.removalFallback([w("X"), w("A1"), w("A2"), w("B")], target: "A1", tabSiblings: [])
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(2))
    }

    // MARK: - E. Edge cases

    /// E1. Single window in the list that becomes invisible mid-session — clear selection.
    func testEdgeSingleWindowBecomesInvisible() {
        let list = [w("only", visible: false)]
        let i = inputs(list: list, selectedIndex: 0, selectedTarget: "only")
        XCTAssertEqual(SelectionResolver.decide(i), .clearTargetAndHover)
    }

    /// E2. Target was at index 0; a new window inserts ahead, pushing it to 1. Highlight follows.
    func testEdgeNewWindowPushesTargetDown() {
        // Before: [target]. Now: [new, target].
        let list = [w("new", focusOrder: 0), w("target", focusOrder: 1)]
        let i = inputs(list: list, selectedIndex: 0, selectedTarget: "target")
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(1))
    }

    /// E3. `selectedTarget` points to an id that was never in the list (corrupt state from a
    /// stale session, or a window destroyed before refresh ran).
    func testEdgeStaleSelectedTarget() {
        let list = [w("a"), w("b"), w("c")]
        let i = inputs(list: list, selectedIndex: 1, selectedTarget: "missing")
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(1))
    }

    // MARK: - F. The current window is not in the drawn list (#5941)

    /// F1. `Apps to show: Non-active apps`, the user is on VS Code window V1 and the list draws Chrome's two
    /// windows. The front tile is ALREADY the window they were on before, so that is where the default
    /// belongs — stepping over it hands them C2, a window they never asked for. The same rule brings the
    /// shortcut back: from C1 the list draws VS Code's windows and the front one is V1.
    func testInitialPickCurrentWindowFilteredOutLandsOnTheFrontTile() {
        let list = [w("C1"), w("C2")]
        let i = inputs(list: list, currentWindowIsDrawn: false)
        XCTAssertEqual(SelectionResolver.decide(i), .resetThenSelect(0))
    }

    /// F3. The control for F1, same list shape: while the current window IS drawn (every filter but
    /// `Non-active apps`), the default still steps over tile 0. This pairing is what pins the fix to the
    /// flag rather than to the list.
    func testInitialPickCurrentWindowDrawnStillStepsOverTheFrontTile() {
        let list = [w("C1"), w("C2")]
        XCTAssertEqual(SelectionResolver.decide(inputs(list: list)), .resetThenSelect(1))
    }

    /// F4. One other-app window, current window filtered out — land on it rather than wrapping onto nothing.
    func testInitialPickCurrentWindowFilteredOutWithASingleTile() {
        let i = inputs(list: [w("only")], currentWindowIsDrawn: false)
        XCTAssertEqual(SelectionResolver.decide(i), .resetThenSelect(0))
    }

    /// F5. Newcomers are still stepped over when the current window is filtered out: a window created and
    /// focused behind the switcher takes tile 0 and pushes the window the user summoned for to tile 1. The
    /// two rules compose — one steps over what ARRIVED, the other over the window you are ON.
    func testInitialPickStepsOverANewcomerEvenWhenTheCurrentWindowIsFilteredOut() {
        let list = [w("new", appearedAfterSummon: true), w("previous"), w("other")]
        let i = inputs(list: list, visibleCountAtSummon: 2, currentWindowIsDrawn: false)
        XCTAssertEqual(SelectionResolver.initialPickIndex(i), 1)
    }

    /// F6. …and a newcomer that REPLACED a window that left keeps the pick on the front tile, since the list
    /// never grew. Same replacement rule as with the current window drawn, one tile earlier.
    func testInitialPickDoesNotStepOverAReplacementWhenTheCurrentWindowIsFilteredOut() {
        let list = [w("incoming", appearedAfterSummon: true), w("previous"), w("other")]
        let i = inputs(list: list, visibleCountAtSummon: 3, currentWindowIsDrawn: false)
        XCTAssertEqual(SelectionResolver.initialPickIndex(i), 0)
    }

    /// F7. Every drawn window arrived after the summon, so there is no as-of-the-summon list to answer from.
    /// The fallback must still respect the flag: land on the front tile, never on nothing.
    func testInitialPickFallsBackToTheFrontTileWhenSteppingOverLeavesNothing() {
        let list = [w("a", appearedAfterSummon: true), w("b", appearedAfterSummon: true)]
        let i = inputs(list: list, visibleCountAtSummon: 0, currentWindowIsDrawn: false)
        XCTAssertEqual(SelectionResolver.initialPickIndex(i), 0)
    }

    /// F8. Hidden rows sit in the MRU ahead of the first DRAWN tile (a grouped background tab). The pick
    /// counts drawn tiles, so it lands on the first drawn one, not on raw index 0.
    func testInitialPickCurrentWindowFilteredOutCountsDrawnTilesNotIndexes() {
        let list = [w("groupedTab", visible: false), w("C1"), w("C2")]
        let i = inputs(list: list, currentWindowIsDrawn: false)
        XCTAssertEqual(SelectionResolver.decide(i), .resetThenSelect(1))
    }

    /// F9. `Window order: Alphabetical` never counted tiles in the first place — it picks the most recently
    /// focused drawn window, which is already the right answer when the current window is filtered out. The
    /// flag must leave that path alone.
    func testInitialPickLastFocusedRuleIsUnaffectedByTheFlag() {
        let list = [w("a", focusOrder: 5), w("b", focusOrder: 0), w("c", focusOrder: 3)]
        let drawn = inputs(list: list, useLastFocusedRule: true)
        let filtered = inputs(list: list, useLastFocusedRule: true, currentWindowIsDrawn: false)
        XCTAssertEqual(SelectionResolver.decide(drawn), .resetThenSelect(1))
        XCTAssertEqual(SelectionResolver.decide(filtered), .resetThenSelect(1))
    }

    /// F11. Once the USER has moved the selection it is a commitment, followed by id however the list
    /// reorders (#5665). The flag only ever answers where the DEFAULT starts.
    func testUserPickedTargetIsFollowedWhenTheCurrentWindowIsFilteredOut() {
        let list = [w("C1"), w("C2"), w("C3")]
        let i = inputs(list: list, selectedIndex: 2, selectedTarget: "C3", currentWindowIsDrawn: false)
        XCTAssertEqual(SelectionResolver.decide(i), .selectAt(2))
    }

    /// F12. The both-top-minimized edge lands on tile 0 either way — it never stepped over anything.
    func testInitialPickTopTwoMinimizedIsUnaffectedByTheFlag() {
        let list = [w("a", minimized: true), w("b", minimized: true), w("c")]
        let i = inputs(list: list, currentWindowIsDrawn: false)
        XCTAssertEqual(SelectionResolver.decide(i), .resetThenSelect(0))
    }

    // MARK: - Helper kernel functions

    /// `getLastFocusedOrderWindowIndex` ignores windowless apps and invisible windows.
    func testGetLastFocusedOrderWindowIndexIgnoresWindowlessAndInvisible() {
        let list = [
            w("dock", focusOrder: 0, windowless: true), // windowless: skip
            w("a", focusOrder: 1, visible: false),      // invisible: skip
            w("b", focusOrder: 2),                       // candidate
            w("c", focusOrder: 3),                       // candidate (loses on order)
        ]
        XCTAssertEqual(SelectionResolver.getLastFocusedOrderWindowIndex(list), 2)
    }

    /// A window created and focused behind the open switcher takes tile 0 — the list shows the truth — but
    /// the pick steps over it, so the shortcut still lands on the window the user was on before the current
    /// one rather than on the current one.
    func testInitialPickStepsOverWindowThatAppearedAfterSummon() {
        let list = [w("new", appearedAfterSummon: true), w("current"), w("previous")]
        XCTAssertEqual(SelectionResolver.initialPickIndex(inputs(list: list, visibleCountAtSummon: 2)), 2)
    }

    /// A newcomer that REPLACED a window instead of joining the list — the live Finder case: switching a tab
    /// brings in a window the model had never tracked (it takes tile 0 and is focused) while the tab it
    /// replaced leaves the drawn list. Nothing moved down, so nothing is stepped over: tile 1 is still the
    /// other Finder window, and stepping over aimed one tile past it at an unrelated app. Same answer when
    /// both the tab switch and the focus change land while the switcher is open: the length is unchanged.
    func testInitialPickDoesNotStepOverANewcomerThatReplacedADrawnWindow() {
        let list = [w("incomingTab", appearedAfterSummon: true), w("previous"), w("other")]
        XCTAssertEqual(SelectionResolver.initialPickIndex(inputs(list: list, visibleCountAtSummon: 3)), 1)
    }

    /// Two newcomers, one of them a replacement: only the arrival is stepped over, and only from the front.
    func testInitialPickStepsOverOnlyAsManyNewcomersAsTheListGained() {
        let list = [w("new", appearedAfterSummon: true), w("incomingTab", appearedAfterSummon: true),
                    w("previous"), w("other")]
        XCTAssertEqual(SelectionResolver.initialPickIndex(inputs(list: list, visibleCountAtSummon: 3)), 2)
    }

    /// A newcomer appended at the BACK (created but never focused) lengthens the list without disturbing the
    /// front of it, so the pick must not step over the current window to pay for it.
    func testInitialPickDoesNotStepOverAWindowAppendedBehindTheCurrentOne() {
        let list = [w("current"), w("previous"), w("new", appearedAfterSummon: true)]
        XCTAssertEqual(SelectionResolver.initialPickIndex(inputs(list: list, visibleCountAtSummon: 2)), 1)
    }

    /// The same shape, but the newcomer is not flagged: this is a late read telling us who was ALREADY
    /// frontmost when the shortcut was pressed. That is news about the past, so the pick re-derives over the
    /// corrected order rather than stepping over it.
    func testInitialPickFollowsALateCorrection() {
        let list = [w("trueFrontmost"), w("current"), w("previous")]
        XCTAssertEqual(SelectionResolver.initialPickIndex(inputs(list: list)), 1)
    }

    /// Stepping over must never leave the switcher with nothing selected.
    func testInitialPickFallsBackWhenSteppingOverLeavesNothing() {
        let list = [w("a", appearedAfterSummon: true), w("b", appearedAfterSummon: true)]
        XCTAssertEqual(SelectionResolver.initialPickIndex(inputs(list: list, visibleCountAtSummon: 0)), 1)
    }

    /// `secondVisibleIndex` empty / single / multi-visible behavior.
    func testSecondVisibleIndexEmptySingleMulti() {
        XCTAssertNil(SelectionResolver.secondVisibleIndex([]))
        XCTAssertNil(SelectionResolver.secondVisibleIndex([w("a", visible: false)]))
        // Single visible — wraps back to 0.
        XCTAssertEqual(SelectionResolver.secondVisibleIndex([w("a")]), 0)
        // Two visible — advances to 1.
        XCTAssertEqual(SelectionResolver.secondVisibleIndex([w("a"), w("b")]), 1)
        // First invisible and only one window visible — wraps back to that one.
        XCTAssertEqual(SelectionResolver.secondVisibleIndex([w("a", visible: false), w("b")]), 1)
        // A HIDDEN window at index 0 must not shift the pick onto the CURRENT window. Captured live: a
        // background tab is fronted in the MRU the moment it's discovered, then hidden once grouped, so
        // index 0 is hidden and index 1 is the current window — selection belongs on the one behind it.
        XCTAssertEqual(SelectionResolver.secondVisibleIndex(
            [w("hiddenTab", visible: false), w("current"), w("previous")]), 2)
        // Several hidden tabs ahead of the current window (a tab burst) — still the window behind it.
        XCTAssertEqual(SelectionResolver.secondVisibleIndex(
            [w("t1", visible: false), w("t2", visible: false), w("current"), w("previous")]), 3)
    }

    /// `findTarget` excludes invisible matches even when the id is present.
    func testFindTargetSkipsInvisibleMatches() {
        let list = [w("a"), w("b", visible: false), w("c")]
        XCTAssertEqual(SelectionResolver.findTarget(list, "a"), 0)
        XCTAssertNil(SelectionResolver.findTarget(list, "b"))
        XCTAssertEqual(SelectionResolver.findTarget(list, "c"), 2)
        XCTAssertNil(SelectionResolver.findTarget(list, nil))
        XCTAssertNil(SelectionResolver.findTarget(list, "missing"))
    }

    // MARK: - G. Answering `currentWindowIsDrawn` from the frontmost app's windows (#5960)

    /// Concise builder for a window of the frontmost app. Defaults model the common case: a real, drawn,
    /// on-screen window.
    private func fw(visible: Bool = true, windowless: Bool = false,
                    phantom: Bool = false, minimized: Bool = false) -> FrontmostAppWindow {
        FrontmostAppWindow(visible: visible, isWindowlessApp: windowless,
                           isPhantom: phantom, isMinimized: minimized)
    }

    /// G1. #5941, the case the flag exists for: the frontmost app owns a real on-screen window and a filter
    /// keeps it out of the list, so the front tile is already the window before it.
    func testCurrentWindowIsDrawnIsFalseWhenARealWindowIsFilteredOut() {
        XCTAssertFalse(SelectionResolver.currentWindowIsDrawn([fw(visible: false)]))
    }

    /// G2. The control: the same window drawn.
    func testCurrentWindowIsDrawnIsTrueWhenTheRealWindowIsDrawn() {
        XCTAssertTrue(SelectionResolver.currentWindowIsDrawn([fw()]))
    }

    /// G3. One window drawn and one filtered out — the app still has a tile, so nothing says the window the
    /// user is looking at is missing.
    func testCurrentWindowIsDrawnIsTrueWhenOnlySomeWindowsAreFilteredOut() {
        XCTAssertTrue(SelectionResolver.currentWindowIsDrawn([fw(visible: false), fw()]))
    }

    /// G4. #5960: the user closed the last window of the frontmost app, which stays running and frontmost
    /// with nothing but a placeholder, and `Windowless apps: Hide` drops that too. No window of theirs is
    /// being hidden — the window on top of the screen is the front tile — so the front tile is stepped over.
    func testCurrentWindowIsDrawnIsTrueForAWindowlessFrontmostApp() {
        XCTAssertTrue(SelectionResolver.currentWindowIsDrawn([fw(visible: false, windowless: true)]))
    }

    /// G5. The same app with the placeholder SHOWN: still nothing hidden, still the ordinary rule.
    func testCurrentWindowIsDrawnIsTrueForADrawnWindowlessPlaceholder() {
        XCTAssertTrue(SelectionResolver.currentWindowIsDrawn([fw(windowless: true)]))
    }

    /// G6. An app whose windows are all minimized under `Minimized windows: Hide`. A minimized window is not
    /// one the user can be looking at, so it never makes the front tile "someone else's window".
    func testCurrentWindowIsDrawnIsTrueWhenOnlyMinimizedWindowsAreHidden() {
        XCTAssertTrue(SelectionResolver.currentWindowIsDrawn([fw(visible: false, minimized: true)]))
    }

    /// G7. A minimized window that IS drawn changes nothing either — the answer must not depend on the
    /// minimized filter.
    func testCurrentWindowIsDrawnIsTrueWhenTheOnlyWindowIsADrawnMinimizedOne() {
        XCTAssertTrue(SelectionResolver.currentWindowIsDrawn([fw(minimized: true)]))
    }

    /// G8. A window we judged phantom is a window we say does not exist; it cannot be the one being hidden
    /// from the user.
    func testCurrentWindowIsDrawnIsTrueWhenTheOnlyWindowIsPhantom() {
        XCTAssertTrue(SelectionResolver.currentWindowIsDrawn([fw(visible: false, phantom: true)]))
    }

    /// G9. A placeholder next to a real window that a filter dropped: the real one still answers.
    func testCurrentWindowIsDrawnIsFalseWhenAPlaceholderAccompaniesAFilteredOutWindow() {
        XCTAssertFalse(SelectionResolver.currentWindowIsDrawn([fw(windowless: true), fw(visible: false)]))
    }

    /// G10. The frontmost app has no entry in the list at all (nothing tracked for it yet).
    func testCurrentWindowIsDrawnIsTrueWhenTheAppHasNoWindows() {
        XCTAssertTrue(SelectionResolver.currentWindowIsDrawn([]))
    }

    func testExactAttentionAnswersForTheWindowRatherThanItsApplication() {
        XCTAssertFalse(SelectionResolver.currentWindowIsDrawn(.exactWindow(isDrawn: false)))
        XCTAssertTrue(SelectionResolver.currentWindowIsDrawn(.exactWindow(isDrawn: true)))
    }

    func testUnknownAttentionPreservesTheOrdinaryRule() {
        XCTAssertTrue(SelectionResolver.currentWindowIsDrawn(.unknown))
    }

    /// G11. #5960 end to end, through both kernels: the reporter's own steps. Terminal frontmost over
    /// Chrome/Google and Chrome/YouTube, close Terminal's last window, summon. Terminal contributes only a
    /// placeholder, so the pick steps over the front tile as usual and lands on Chrome/YouTube. Answering
    /// the first kernel `false` selected Chrome/Google — the window already on top of the screen — and the
    /// shortcut looked like it did nothing.
    func testInitialPickStepsOverTheFrontTileAfterTheFrontmostAppLostItsLastWindow() {
        let terminal = [fw(visible: false, windowless: true)]
        let i = inputs(list: [w("chromeGoogle"), w("chromeYouTube")],
                       currentWindowIsDrawn: SelectionResolver.currentWindowIsDrawn(terminal))
        XCTAssertEqual(SelectionResolver.decide(i), .resetThenSelect(1))
    }

    // MARK: cycling

    func testCyclingStepsToTheNextDrawnTileAndWraps() {
        XCTAssertEqual(SelectionResolver.indexAfterCycling([true, false, true], from: 0, step: 1), 2)
        XCTAssertEqual(SelectionResolver.indexAfterCycling([true, false, true], from: 2, step: 1), 0)
        XCTAssertEqual(SelectionResolver.indexAfterCycling([true, false, true], from: 0, step: -1), 2)
    }

    /// The list shrank under the open switcher before the deferred fix-up clamped the selection.
    func testCyclingStepsFromTheClampedIndexAfterTheListShrank() {
        XCTAssertEqual(SelectionResolver.indexAfterCycling([true, true, true, true], from: 5, step: -1), 2)
        XCTAssertEqual(SelectionResolver.indexAfterCycling([true, true, true, true], from: 5, step: 1), 0)
    }

    // MARK: - H. Re-anchoring the hover

    /// A tile inserted before the hovered one moves its index. An index alone would still be in bounds and
    /// would now point at the neighbour — the highlight would silently be on the wrong window.
    func testHoverFollowsItsWindowWhenTheListGrowsBeforeIt() {
        XCTAssertEqual(SelectionResolver.reanchorHover(target: "b", in: [w("new"), w("a"), w("b"), w("c")]), 2)
    }

    func testHoverFollowsItsWindowWhenTheListShrinksBeforeIt() {
        XCTAssertEqual(SelectionResolver.reanchorHover(target: "c", in: [w("b"), w("c")]), 1)
    }

    /// Gone means gone. The highlight is not inherited by whoever took the slot.
    func testHoverIsClearedWhenItsWindowLeaves() {
        XCTAssertNil(SelectionResolver.reanchorHover(target: "b", in: [w("a"), w("c")]))
    }

    func testHoverIsClearedWhenItsWindowIsNoLongerDrawn() {
        XCTAssertNil(SelectionResolver.reanchorHover(target: "b", in: [w("a"), w("b", visible: false), w("c")]))
    }

    func testHoverIsUnchangedWhenNothingMoved() {
        XCTAssertEqual(SelectionResolver.reanchorHover(target: "b", in: [w("a"), w("b"), w("c")]), 1)
    }
}
