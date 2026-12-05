# BruteForceWindowMatch — Specs

## Summary

`BruteForceWindowMatch` is the pure decision kernel for `AXUIElement.windowsByBruteForce`: given one remote
AX element found during the brute-force scan for requested wids, is it a window's ROOT element, or one of
that window's descendants that happens to resolve to the same wid?

The brute-force scan (`bruteForceElements`) walks remote-token AXUIElementIDs and asks each candidate
"do you belong to wid W?" via `_AXUIElementGetWindow`. The trap: that call returns the CONTAINING
window's id for a window's DESCENDANTS too — every button, outline, tab bar, and menu of window W also
answers "W". Those descendants routinely sit at a LOWER AXUIElementID than the window element itself, so
a scan that stops at the first wid match returns a descendant (role `AXOutline` / `AXGroup` /
`AXTabGroup` / `AXMenuButton`, subrole nil). `WindowAdmissionResolver` then rejects it for lacking a window
subrole, and the window disappears from the switcher entirely.

That is #5849: reporters saw a visible, normal Finder window (owning element `AXWindow`, but preceded in the
scan by an `AXOutline` sharing its wid) vanish, and Telegram's "Main menu" (`AXMenuButton`) stand in for the
real Telegram window. Slack transiently presents an `AXGroup` child owning its window's wid.

## The rule (tested)

`isTargetWindowRoot` is true iff BOTH hold:

1. **Owns the target wid** — `candidateWid == targetWid`.
2. **Is the window ROOT** — `candidateRole == kAXWindowRole` ("AXWindow").

Gate on ROLE, not subrole. A real window's subrole is judged downstream by `WindowAdmissionResolver`
(`AXStandardWindow` OR `AXDialog`, plus app-specific carve-outs), and filtering by standard subrole here
would drop apps with nonstandard trees. Role `AXWindow` is the narrowest gate that still lets the scan
skip descendants and land on the root.

`windowsByBruteForce` is the thin impure adapter: it reads the wid first (cheap), reads the role only after
the wid belongs to the remaining target set (so IPC for the role is paid only on requested windows'
descendants), then routes the verdict here. A `false` for a descendant means "keep scanning"; a root removes
that wid from the set, and the traversal stops only when every requested root is found or its budget expires.

## The second rule: WHOSE tab is it? (`isPlausibleInactiveTab`)

The same file also gates the OTHER brute-force scan — `Applications.discoverInactiveTabs`, which hunts an
app's inactive tabs, since no CGS list holds them. That scan is run for ONE window's missing tab titles and
matches candidates on TITLE alone, which cannot tell two windows apart at all: two Finder windows browsing
the same folders each have a tab called "lwouis" (#5785: tab titles are not window titles, and no reliable
tab→window mapping exists).

Captured live (2026-08-01): the scan run for window A adopted a tab of window B. Nothing broke
immediately — a non-representative member is simply hidden — but when the user later switched to that tab it
became the REPRESENTATIVE of A's group, so every real member of A stopped being drawn and A vanished from the
switcher, with the default pick landing past where it had been.

The on-screen gate added for the same collision does not reach this one: an inactive tab of another window is
not on screen either, so it looks exactly like one of ours.

**The caller must source those frames from the WindowServer, not from the tracked window list.** The rule can
only reject what it knows about, and at launch this scan routinely runs before the app's second window has
been tracked: the list is then empty, every candidate sits on top of nothing, and the tabs of a window we had
not seen yet are adopted as the requester's. Two real windows end up in one tab group, the second hidden
inside it and no longer offered (live 2026-08-25: `requester=#52149@(80,600) others=[]`, then two tabs at
(80,80) adopted). The WindowServer's on-screen list is complete from the first scan. Read `requester=`/
`others=` in the scan log before believing this gate did anything.

**A candidate is never its own blocker**, which is why each frame travels with its wid. The inventory can be
LONG as well as short: a row keeps its last-known `visible` bit until a full sweep refreshes it, so a window
ordered out a moment ago is still in it. Merge All Windows orders every absorbed window out at once, and the
candidate's own stale row then sits at the candidate's own frozen frame. Without the wid the rule reads
"parked on another window" off the candidate itself and defers it to a window that no longer exists, so it
is never adopted and its row never refreshed — a deadlock (live 2026-09-17: two tabs of a 6-tab merge were
lost from the group for good, while a cold rescan of the same merge found all six).

`isPlausibleInactiveTab` rejects a candidate that sits **exactly on another of this app's tracked windows**
while not sitting on the requester — a tab is positioned by its parent, so that frame names its parent. The
test is one-sided on purpose. Merge All Windows never converges the absorbed windows' frames (they keep their
own cascade positions, frozen), so demanding a match with the requester would make a merged group's tabs
permanently un-adoptable; those frozen frames sit on top of nothing, so they are waved through. Position only,
not size: a tabbed window's members diverge in size as the tab bar resizes them, the same reason
`TabGroupResolver.framePartitions` keys on position.

**Known gap: a requester with no surface row waves every candidate through.** A tab the user just selected
is the requester of the read its selection triggers, and it often has no row yet: as an inactive tab it was in
no CGS list, so the full sweep dropped it, and its own row lands with the order-in query, in either order with
that read. With no requester frame, a candidate parked exactly on another window of the app is adopted as the
requester's tab, which is the cross-window adoption this gate exists to stop. The window is narrow (the row
lands within one WindowServer query) and timing-dependent. Falling back to the requester's tracked frame does
not close it safely: a window Merge All Windows just minted has a brand-new wid with a tracked frame but no
row, and the absorbed window's former active can keep a stale `visible` row at the same frozen cascade frame,
so candidates would be deferred against it and the lost-tabs-after-a-merge deadlock above would return. Read
`requester=#…@nil` next to a non-empty `others=` in the scan log to see it happen.
