import XCTest

/// Scenarios pinning which tile is highlighted while the switcher is open. Most tests build an explicit
/// `SelectionInputs` and assert on the `SelectionDecision` the kernel returns; the helper kernels are
/// tested directly. Groups:
///   - A: the default pick, re-derived until the user moves the selection
///   - B: the user's chosen tile stays selected while the list reorders (#5665)
///   - C: the user's window closed or filtered out, and the heir of a shortcut action
///   - E: edge cases
///   - H: re-anchoring the hover
final class SelectionResolverTests: XCTestCase {
    // MARK: - Builders

    /// Concise window builder. Defaults model the common case: visible, non-windowless.
    private func w(_ id: String, focusOrder: Int = 0, visible: Bool = true, windowless: Bool = false) -> SelectionWindow {
        SelectionWindow(id: id, visible: visible, lastFocusOrder: focusOrder, isWindowlessApp: windowless)
    }

    /// Mid-session refresh with most knobs in their default position. The test customizes only
    /// what its scenario cares about.
    private func inputs(list: [SelectionWindow],
                       selectedIndex: Int = 0,
                       selectedTarget: String? = nil,
                       hasFrontmostApp: Bool = true,
                       // true: the target is one the USER picked. Production starts at false; the default-pick
                       // cases pass false, and a nil target re-derives the default either way.
                       userPickedSelection: Bool = true) -> SelectionInputs {
        SelectionInputs(list: list, selectedIndex: selectedIndex, selectedTarget: selectedTarget,
                        hasFrontmostApp: hasFrontmostApp, userPickedSelection: userPickedSelection)
    }

    // MARK: - A. Initial pick (`selectedTarget == nil`)

    /// A1. No windows at all — wrapper clears `selectedTarget` / `hoveredIndex`.
    func testInitialPickEmptyList() {
        let i = inputs(list: [])
        XCTAssertEqual(SelectionResolver.decide(i), .clearTargetAndHover)
    }

    /// A2. Single visible window — that's the only choice.
    func testInitialPickSingleVisible() {
        let i = inputs(list: [w("a")])
        XCTAssertEqual(SelectionResolver.decide(i), .resetThenSelect(0))
    }

    /// A3. The switcher opens on the window the user is on — the lowest `lastFocusOrder` — wherever the fixed
    /// order put it, so a quick tap of the shortcut changes nothing.
    func testInitialPickIsTheWindowTheUserIsOn() {
        let list = [w("a", focusOrder: 5), w("b", focusOrder: 0), w("c", focusOrder: 3)]
        XCTAssertEqual(SelectionResolver.decide(inputs(list: list)), .resetThenSelect(1))
    }

    /// A4. With no frontmost app there is no window the user is on: the first drawn tile.
    func testInitialPickWithoutAFrontmostAppIsTheFirstDrawnTile() {
        let list = [w("a", focusOrder: 0, visible: false), w("b", focusOrder: 2), w("c", focusOrder: 1)]
        XCTAssertEqual(SelectionResolver.decide(inputs(list: list, hasFrontmostApp: false)), .resetThenSelect(1))
    }

    /// A5. All windows filtered out. Same as A1 — empty visible list.
    func testInitialPickAllInvisible() {
        let list = [w("a", visible: false), w("b", visible: false), w("c", visible: false)]
        let i = inputs(list: list)
        XCTAssertEqual(SelectionResolver.decide(i), .clearTargetAndHover)
    }

    /// A3 corollary: windowless app entries are skipped when scanning for the lowest `lastFocusOrder` —
    /// they're not real windows the user can be on.
    func testInitialPickSkipsWindowless() {
        let list = [
            w("dock", focusOrder: 0, windowless: true),
            w("real", focusOrder: 1),
            w("other", focusOrder: 2),
        ]
        XCTAssertEqual(SelectionResolver.decide(inputs(list: list)), .resetThenSelect(1))
    }

    /// A6. The DEFAULT selection keeps tracking the model until the user touches it. Captured live: the
    /// switcher opens while the window set is still settling (tabs grouping, Spaces settling), so the window
    /// the default landed on a moment ago may not be the one the user is on. It must be re-derived, NOT locked
    /// onto whatever occupied the slot mid-churn.
    func testDefaultSelectionRetracksModelUntilUserPicks() {
        let settled = [w("other", focusOrder: 2), w("current", focusOrder: 0), w("prev", focusOrder: 1)]
        let i = inputs(list: settled, selectedIndex: 0, selectedTarget: "other", userPickedSelection: false)
        XCTAssertEqual(SelectionResolver.decide(i), .resetThenSelect(1),
                       "an untouched default must re-derive, not follow the window it happened to land on")
    }

    /// A7. The same target, but the USER chose it — now it is a commitment and must be followed (#5665).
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

    /// A8. The captured failure end-to-end: the default locked onto a window that then slid down the list as
    /// the model settled, dragging the highlight to a nonsense slot. Re-deriving keeps it on the current window.
    func testDefaultDoesNotTrailAWindowThatSlidDownTheList() {
        let settled = [w("finderA", focusOrder: 4), w("finderB", focusOrder: 5), w("chrome", focusOrder: 2),
                       w("slack", focusOrder: 0), w("claude", focusOrder: 3), w("textedit", focusOrder: 1)]
        let i = inputs(list: settled, selectedIndex: 2, selectedTarget: "textedit", userPickedSelection: false)
        XCTAssertEqual(SelectionResolver.decide(i), .resetThenSelect(3))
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

    /// `findTarget` excludes invisible matches even when the id is present.
    func testFindTargetSkipsInvisibleMatches() {
        let list = [w("a"), w("b", visible: false), w("c")]
        XCTAssertEqual(SelectionResolver.findTarget(list, "a"), 0)
        XCTAssertNil(SelectionResolver.findTarget(list, "b"))
        XCTAssertEqual(SelectionResolver.findTarget(list, "c"), 2)
        XCTAssertNil(SelectionResolver.findTarget(list, nil))
        XCTAssertNil(SelectionResolver.findTarget(list, "missing"))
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
