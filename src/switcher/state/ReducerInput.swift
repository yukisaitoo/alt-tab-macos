import CoreGraphics
import Foundation

/// One window's WindowServer-owned facts as a WS query returns them (`WsRawWindow`, decoded) — the payload
/// of a `windowServerStateRead` input.
struct WsWindowSnapshot: Equatable {
    var wid: CGWindowID
    var position: CGPoint
    var size: CGSize
    var isFullscreen: Bool
    var isVisible: Bool
    /// The WindowServer's own minimized bit (`WsWindowState.minimizedTag`). Defaulted so fixtures that
    /// don't care keep building snapshots as before. Prompt on the way in, LATE on the way out — the reducer
    /// applies the staleness rule, not the caller.
    var isMinimized: Bool = false
    /// WindowServer compositing alpha, on the batched query AltTab already issues. `0` is one of the two
    /// phantom families EXACTLY (Outlook reminders), where every other route to it is an
    /// inference — and it is the family AX cannot see at all, since such a window is listed as an ordinary
    /// `AXStandardWindow`. Defaults to 1 (opaque) so a fixture that does not care decides nothing.
    var alpha: Float = 1
}

/// One step of the orchestration: a WindowServer event, an async read RESULT landing (AX attributes /
/// discovery / WS state / the Spaces re-query / an AX liveness probe), or a timer check firing. Each case
/// carries exactly the OS-reported payload plus the ambient facts the live handler read at that instant
/// (uptime, app-active, in-Space-transition) — so a recorded debug log can be transcribed input by input.
enum ReducerInput: Equatable {
    // WindowServer events (raw ids in `WsEventRouting.Notification`)
    case windowCreated(wid: CGWindowID, now: TimeInterval, inSpaceTransition: Bool)          // 811
    case windowDestroyed(wid: CGWindowID)                                                    // 804
    // 806/807
    case windowMovedOrResized(wid: CGWindowID, resized: Bool = false, inSpaceTransition: Bool)
    case windowOrderedIn(wid: CGWindowID, now: TimeInterval, inSpaceTransition: Bool)        // 815
    case windowOrderedOut(wid: CGWindowID, inSpaceTransition: Bool)                          // 816
    case windowFocused(wid: CGWindowID, now: TimeInterval)                                   // 808
    case spaceMembershipChanged(wid: CGWindowID, spaceId: UInt64, added: Bool,
                                now: TimeInterval, inSpaceTransition: Bool)                  // 1325/1326
    case spaceTransitionStarted                                                              // 1329/1401, leading edge
    case spaceChangeSettled                                                                  // 1329/1401, debounced
    /// NSWorkspace didActivateApplication (no WS equivalent)
    case appActivated(pid: pid_t, now: TimeInterval)

    // async read results landing
    /// The apply-side of `Applications.addDiscoveredWindow`: acquisition + discrimination ran in the shell;
    /// `accepted` is whether a window was (or already is) tracked for the wid, `newlyTracked` whether this
    /// call appended it (`findOrCreate.1`). The shell has already applied the raw AX/WS attributes and
    /// appended the window to the snapshot; the reducer owns the decisions that follow.
    /// `isOrderedIn` comes from the same WindowServer row the discovery was discriminated on — the bit has
    /// no other way in at launch, where every window arrives through here and no order event ever fires for
    /// windows that were already open. An adopted inactive tab is forced FALSE for the same reason its Space
    /// is (`adoptedAsInactiveTab`): we already know it is a background tab, and its row is stale. So is a
    /// window ordered out while its discovery was in flight.
    /// `tabGroup` bundles the tab titles and the group token, both from the SAME AX read (the token is the
    /// element the titles were read out of), so a replayed decision sees the read exactly as the live one did.
    case discoveryLanded(wid: CGWindowID, accepted: Bool, newlyTracked: Bool,
                         adoptedAsInactiveTab: Bool, spaceMembership: SpaceMembershipObservation,
                         isOrderedIn: Bool, tabGroup: TabGroupObservation)
    /// The apply-side of `Applications.refreshWindowTitleAndTabs` (title/main already applied by the shell;
    /// `changedSoFar` = whether they changed): the reducer owns the tab reconcile. Carries NO minimized
    /// fact — that comes from the WindowServer query (`WsWindowState.minimizedTag`).
    case titleAndTabsRead(wid: CGWindowID, tabGroup: TabGroupObservation,
                          reconcileTabs: Bool, changedSoFar: Bool)
    /// A batched WS state query landed (`Applications.updateWindowStatesViaWindowServer`).
    case windowServerStateRead([WsWindowSnapshot])
    /// The off-main Spaces re-query landed (`Applications.syncSpacesState`): the authoritative per-window
    /// Space map, the wids it actually ASKED about, plus whether the topology snapshot changed anything.
    ///
    /// `queried` is the issue-time scope; `answered` distinguishes a completed empty answer from a failed
    /// query. A wid outside the scope, or inside it without an answer, is silence and keeps its last fact. A
    /// positive all-Space enumeration may still place a window that entered the model mid-flight because it
    /// is an explicit answer rather than an inference from absence.
    ///
    /// `placedByWindowServer` names the wids the pass could not place but the WindowServer says ARE on a
    /// Space — a contradiction between two OS reads, and the one case where an empty answer is not evidence.
    /// It exists because CGS answers a non-NULL EMPTY array for a wid it has no record of (measured: 0, 1,
    /// 999999, UINT32_MAX), so "this window is on no Space" and "there is no such window" are the same value
    /// coming back. Such a window keeps the last membership CGS itself reported, which beats both wiping it
    /// (hidden with no recovery path) and inventing a Space for it (a fabricated fact other rules read
    /// as truth). Empty for every window in the ordinary case.
    case spacesSynced(windowToSpaces: [CGWindowID: [UInt64]], queried: Set<CGWindowID>,
                      answered: Set<CGWindowID>,
                      placedByWindowServer: Set<CGWindowID>, topologyChanged: Bool)
    /// An AX `kAXFocusedWindow` read landed. `viaActivationRead` means the attention model requested the
    /// bounded read for a factless activation; false means the per-app discovery seed (`Window.checkIfFocused`)
    /// or the read after AltTab's own focus (`WindowServerEvents.readFocusedWindowAfterFocusing`).
    case axFocusedWindowRead(pid: pid_t, wid: CGWindowID, viaActivationRead: Bool)
    /// The bounded `kAXFocusedWindow` read an activation asked for came back with nothing — the app is wedged,
    /// or genuinely has no focused window (`WindowServerEvents.readFocusedWindowOnActivation`). Reported rather than
    /// dropped: unknown is a value, so the model records the silence instead of leaving the read outstanding
    /// and dating every later answer from it.
    case axFocusedWindowReadFailed(pid: pid_t)
    /// The AX probes after an order-out agreed the window is gone: dead cached element AND the app no longer
    /// lists the wid (`WindowCloseConfirmation.removeIfClosedAfterOrderOut`).
    case livenessConfirmedDead(wid: CGWindowID)
    /// The app invalidated a window's AX node. This begins reconciliation; the node alone is not a close.
    case axElementEnded(wid: CGWindowID)
    /// Independent AX-list and WindowServer evidence joined after `axElementEnded`.
    case axElementReconciled(wid: CGWindowID, verdict: AxElementEndVerdict)
    /// The two CGS window lists the rescan fetched (visible excludes the `.invisible1/.invisible2` tags,
    /// all includes them) — the phantom-detection pass (`Applications.refreshWindowsViaWindowServer`).
    case cgsWindowListsRead(visible: Set<CGWindowID>, all: Set<CGWindowID>, queried: Set<CGWindowID>)
    /// Screen stacking, top-most first, from the blocking CGS query the very first summon fires off-main
    /// (`Windows.seedOrderFromZOrder`). The order to fall back on for windows AltTab has never seen focused.
    case zOrderRead(widsTopFirst: [CGWindowID])

    /// **The attention reducer committed a real-window decision.** A click or Cmd+` naming its target, or an
    /// app answering which of its windows it considers focused.
    /// AltTab's own switch is not on that list: it moves the order when the OS reports it, like any other
    /// switch.
    /// Physical events reach the model through their own cases and change visibility, geometry, membership
    /// and Space — never this.
    /// `wid` is where attention lands — the tile the user ends up on. `observed` is the window the provider
    /// actually named, which differs when that window is a background TAB: the driver maps a tab to the
    /// tile that stands for it, and the fact that the app named a different member is precisely the tab
    /// switch. Carrying both lets the representative move to the named tab before the order does.
    case attentionCommitted(wid: CGWindowID, observed: CGWindowID, at: TimeInterval)

    // timer checks firing
    case holdReleaseCheck(wid: CGWindowID, attempt: Int)
    case dragOutCheck(wid: CGWindowID, previousRepWid: CGWindowID, attempt: Int)
    case standaloneTabCheck(wid: CGWindowID, siblingWid: CGWindowID, attempt: Int)
}

extension ReducerInput {
    /// Geometry requests may overlap without starving a read. Visibility, lifecycle, Space and committed
    /// attention edges supersede the old snapshot for their windows, even if the follow-up is still queued.
    var invalidatedWindowStateReads: Set<CGWindowID> {
        switch self {
        case .windowOrderedIn(let wid, _, _), .windowOrderedOut(let wid, _), .windowDestroyed(let wid),
             .spaceMembershipChanged(let wid, _, _, _, _), .discoveryLanded(let wid, _, _, _, _, _, _),
             .livenessConfirmedDead(let wid):
            return [wid]
        case .attentionCommitted(let wid, let observed, _):
            return [wid, observed]
        default:
            return []
        }
    }
}
