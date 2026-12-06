# TabReadPolicy

Decides which tracked windows pay for an OS-tab read (`AXTabGroup`) on a given switcher show.

## Why it exists

`AXUIElement.tabGroupObservation` looks for an `AXTabGroup` among a window's **direct children**. It reads
the foreign child count, uses pages of at most 64 direct children and 128 tab children, and continues through
subsequent pages while the time budget remains. These are allocation limits, not window or tab-count limits.
There is no OS batch across elements, so it still costs **one Mach round trip per inspected child**, and a window with no
tabs pays for all of its direct children before concluding there is no tab bar. An ordinary AppKit window
exposes several children (window buttons, a toolbar, a split group), so reading every tracked window on
every show runs to several hundred round trips per summon, spread across as many processes — each able to
stall a bounded worker for the whole 1s messaging timeout.

The 250ms traversal budget is checked before each AX request. It does not shorten the per-request messaging
timeout: a request already in flight may finish later, but another request will not start afterward. A failed
read, elapsed budget, truncated child page, or child count that changes between pages is `unknown`,
not evidence that the window is standalone. No partial tree is retained across observations.

The per-show read is not the mechanism that keeps tab groups correct. Every real change already
announces itself:

| change | signal that already exists |
|---|---|
| tab opened / closed | WindowServer 811 / 804 (a tab is a window) |
| active tab switched | `AXMainWindowChanged` naming the wid |
| tab renamed | `AXTitleChanged` → `Applications.applyObservedTitle` |
| tab dragged out | the reducer's own drag-out re-check |

So the read is a **backstop**, and this policy sizes it like one.

## The rules, in order

1. **Never read before** (`lastReadGeneration == nil`) → read. Nothing is known about this window's tabs.
2. **App capability unknown** → read. No window of this app has answered yet, so we cannot even say whether
   it is a tabbing app.
3. **The app gained or lost a window since this window's last read** → read. That is the shape of every tab
   open, close, tear-off and merge, so the grouping may be stale. The rule is app-wide on purpose: a merge or
   a tear-out changes the grouping of windows other than the one whose wid came or went, and nothing this
   cheap says which. Its cost lands on Finder: Finder mints a new wid on every tab SWITCH (and destroys the
   backgrounded tab's window), so after any Finder tab switch the next show reads every Finder window once.
   Narrowing it (per frame or group, or a per-app cap with the rest left to the backstop) trades catching a
   cross-window merge on the next show for that cost.
4. **Otherwise** → skip, except for the `backstopReadsPerPass` (5) stalest windows, which are re-read so a
   notification that never arrived is corrected within a few summons.

Staleness is the generation of the window's newest read attempt, completed or unknown, and no two attempts
share one; the wid breaks ties anyway so the order is total.

## Reads that end unknown

A read that ends `unknown` settles nothing, but it is remembered (`Applications.noteUnknownTabRead`). After
`unknownReadsBeforeBackstop` (3) in a row, rules 1-3 stop electing the window until its app's window set changes
again, and it waits in the backstop with its newest attempt as its staleness. So a window that never answers
moves to the back of the rotation instead of being read on every show or holding a backstop slot, and it is
still re-read in turn. A completed read clears the record. Unknown reads during discovery are not counted (a
brand-new window's tab bar is often not built yet), and event-driven reads are never gated by this policy.

### Deliberately not a rule

"This app has tabs, so read all its windows every show." Finder and Terminal are precisely the apps with the
most windows and the most children per window, and they are also the apps the event signals cover best.
Capability only feeds rule 2; it never forces a read on its own.

Background tabs are elected like any other window, though their read can only come back standalone (only the
selected tab exposes an `AXTabGroup`) and the reducer acts on that only for an ordered-in window. Skipping
them would save those round trips after every window-set change in Terminal-like apps, but "background tab"
is the model's belief, which the read exists to check (an active tab on another Space is ordered out too),
and for a title-pushing app it is their only title and corpse re-check (below).

## Why the app's window set is a version, not a count

Closing one tab and opening another between two shows leaves the count unchanged while the grouping has
entirely moved. `Windows.appWindowSetVersion` is bumped on every append and every removal, and
`Applications.noteTabRead` records the version a read was ISSUED against (not the one current when its
answer lands, which would mark a window up to date with a window set that changed mid-flight). Discovery is the
exception: it records the version current when its answer lands, before its own append bumps it. So a newly
discovered window owes one more read on the next show, and a re-discovered window whose app gained or lost
another window while the read was in flight is marked current until the backstop reaches it.

## What the caller does with a skip

`Applications.refreshWindowTitleAndTabs(_:_:_:_:)` reads its fourth, unlabelled parameter `reconcileTabs`
as "skip the bounded child walk" when it is false. When the app also holds a live
`AXTitleChanged` subscription and the window's AX title is non-empty (`AxTitleNotificationPolicy.pushCoversTitle`),
it skips **the whole call**, because a title-only read is work the notification has already done. A window whose
AX title is empty gets no push, so it is read every time. So a skipped window costs either one round trip
(title) or zero.

That second skip makes this policy the **title** backstop as well: for an app that pushes titles, a show
re-reads a non-empty title only for the windows elected here. The push is the mechanism
(`AxObserverRegistry.refreshTitle`), and it only trusts a `kAXWindowRole` element: a rename announced on an
inner node is dropped, so the window is never labelled with that node's empty title.

It also makes this policy the **corpse** backstop for those apps. A window closed while its app was hidden or
while it sat on another Space can leave a retained surface whose element no longer answers, and the review
catches it only by messaging that element (`WindowCloseConfirmation.confirmClosedAfterNoAnswer`). For a title-pushing
app only the windows elected here are messaged, so such a corpse keeps its tile, and its stale frame keeps
rejecting real tabs in `BruteForceWindowMatch.isPlausibleInactiveTab`, until the rolling backstop reaches it:
about `windowCount / 5` shows. Messaging every window on every show is not the cure: it costs a main-thread
apply per window while the switcher is open, and the no-answer path has no tab guard, so it could remove a
live background tab whose element merely went stale.
