import Cocoa

/// One window's raw fields, read from the WindowServer in a single `SLSWindowQueryWindows` batch
/// (see `WindowServerQuery`). Plain data so `WsWindowState` decoding stays pure and testable.
struct WsRawWindow: Equatable {
    let wid: CGWindowID
    let pid: pid_t
    let attributes: UInt64
    let level: Int32
    let spaceTypeMask: UInt64
    let title: String
    /// Exact WindowServer attachment relationship. Native tab members remain independent roots (`0`), while
    /// AppKit sheets and `addChildWindow` surfaces name their document window here.
    var parentWid: CGWindowID = 0
    /// WindowServer compositing alpha. `0` is a visibility/phantom fact, not semantic rejection.
    var alpha: Float = 1
    /// WindowServer frame (`SLSWindowIteratorGetBounds`), in the top-left-origin global coordinates AX uses.
    /// Defaulted so the pure-decode tests can build a `WsRawWindow` without it; `WindowServerQuery` fills it in.
    var bounds: CGRect = .zero
    /// `SLSWindowIteratorGetTags` — a SECOND bitfield alongside `attributes`, and the one that carries
    /// minimized/hidden/fullscreen. Defaulted for the same reason as `bounds`; 0 decodes to "none of them",
    /// which is the safe reading for a fixture that doesn't care.
    var tags: UInt64 = 0
}

/// Pure decode of a `WsRawWindow` into the booleans AltTab's model needs. The bit/mask constants were
/// reverse-engineered live (diffing windows across states) — see `WsWindowStateSpecs.md` for the evidence.
enum WsWindowState {
    /// `attributes` bit set while the window is on-screen / ordered-in; cleared when the window is ordered
    /// OUT — which happens for minimize, app-hide, moving to another Space, AND a closing window mid-teardown.
    /// So this is an ordered-in / on-screen signal, NOT a minimized signal.
    static let visibleAttribute: UInt64 = 0x2
    /// `tags` bit set exactly while the window is MINIMIZED, and cleared the moment it is restored. It stays
    /// clear for the states that otherwise look alike from CGS.
    ///
    /// Preferred over AX `kAXMinimized`, which is a call INTO the window's own app and stalls for as long as
    /// that app is busy. This is a field of the batched WindowServer query we already issue, so it costs
    /// nothing extra and cannot be blocked by an app. The state matrix and timings are in
    /// `WsWindowStateSpecs.md`.
    static let minimizedTag: UInt64 = 1 << 60
    /// `tags` bit set while the window's APP is hidden (Cmd+H), and also on a fullscreen window whose app isn't,
    /// so it is no app-hidden signal by itself. Not read today — `ApplicationState.isHidden`
    /// comes from AppKit — but recorded here because it is the bit that would otherwise be confused with
    /// `minimizedTag`.
    // periphery:ignore - deliberately recorded though unread; see the note above
    static let hiddenTag: UInt64 = 1 << 39
    /// `spaceTypeMask` bit set when the window lives on a fullscreen-type Space.
    static let fullscreenSpaceMask: UInt64 = 0x20
    /// On screen / ordered-in, which is NOT "not minimized" (see `visibleAttribute`).
    static func isVisible(_ w: WsRawWindow) -> Bool {
        w.attributes & visibleAttribute != 0
    }

    /// Minimized, straight from the WindowServer. Prompt on the way in, but late to clear on a Dock restore,
    /// so a `true` is believed only through the reducer's guard (`WindowEventReducerMinimizeSpecs.md`).
    static func isMinimized(_ w: WsRawWindow) -> Bool {
        w.tags & minimizedTag != 0
    }

    static func isFullscreen(_ w: WsRawWindow) -> Bool {
        w.spaceTypeMask & fullscreenSpaceMask != 0
    }
}
