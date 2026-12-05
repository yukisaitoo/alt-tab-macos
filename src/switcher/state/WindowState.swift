import Foundation

/// The canonical, test-constructible data record of a `Window`. One type, used by every kernel that
/// operates on window facts (`WindowFilterResolver`, `WindowOrderResolver`, `ExceptionMatcher`).
/// DERIVED, not stored: both sides project it from the record
/// they hold (`TrackedWindow.storedWindowState`, then the derived facts patched in by `Window.state` or
/// `TrackedWindowState.windowState(_:)`). Constructed directly in tests.
///
/// **No nested `ApplicationState`**: kernels that also need application facts take it as a separate
/// parameter alongside the window state. This avoids two mutable copies of the same app data going
/// out of sync (one on `Application`, one nested inside each `WindowState`).
///
/// `spaceIds` / `spaceIndexes` use the underlying primitive types (`UInt64` / `Int`) rather than the
/// app-only `CGSSpaceID` / `SpaceIndex` typealiases, so this file compiles in the unit-tests target
/// without dragging in `Spaces` / SkyLight.
struct WindowState: Equatable {
    // periphery:ignore - read by the synthesized Equatable
    var id: String
    var isPhantom: Bool
    var isWindowlessApp: Bool
    var isFullscreen: Bool
    var isMinimized: Bool
    var isTabbed: Bool
    /// A tab kept visible through the new-tab discovery gap (`Windows.windowsHeldVisibleForTab`). Like
    /// `isPhantom`/`isTabbed` it is DERIVED (patched into `state` by the live `Window`), never stored raw.
    /// The switcher's Space/screen filters read it through `isSpacelessHold` (WindowFilterResolverSpecs.md,
    /// "Held tabs").
    var isHeldVisibleForTab = false
    /// The hold stands in for a Space only while the window has none. A window entering fullscreen can be
    /// held too (it leaves its Space before joining the new one, while the transition creates windows), and
    /// that hold can run to its 20s cap; it holds a real Space by then, on whichever screen it went
    /// fullscreen, so it is judged by that Space (#6087).
    var isSpacelessHold: Bool { isHeldVisibleForTab && spaceIds.isEmpty }
    var isOnAllSpaces: Bool
    var spaceIds: [UInt64]          // CGSSpaceID === UInt64
    var spaceIndexes: [Int]         // SpaceIndex === Int
    var lastFocusOrder: Int
    var creationOrder: Int
    var title: String
}

/// Which source currently backs a tracked switch destination. Unresolved/rejected physical surfaces live in
/// `WindowSurfaceInventory`, not in the user-facing `Windows` collection.
enum AxSemanticStatus: Equatable {
    case axVerified
    case attentionCandidate
}
