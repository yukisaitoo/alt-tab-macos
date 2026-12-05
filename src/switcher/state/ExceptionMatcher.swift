import Foundation

struct FullscreenWindowEvidence: Equatable {
    let pid: Int32
    let wid: UInt32
    let isFullscreen: Bool
    let isOnCurrentSpace: Bool
    /// The display whose Spaces include the window's observed Space; nil while its membership is unknown.
    var display: String? = nil
    /// An observed Space of the window is the one some display shows now; false while membership is unknown.
    var isOnVisibleSpace = false
}

/// Is the frontmost app in a fullscreen context, for the `.whenFullscreen` ignore rule? When attention names one
/// of the app's windows, that window decides; otherwise the active window or any window of the app fullscreen
/// on the current Space. See "Fullscreen context" in ExceptionMatcherSpecs.md.
enum ShortcutExceptionContextResolver {
    static func isFullscreen(_ context: CurrentUserContext, appPid: Int32,
                             activeWindowIsFullscreen: Bool,
                             windows: [FullscreenWindowEvidence]) -> Bool {
        if case .window(let identity) = context, identity.process.pid == appPid,
           let window = windows.first(where: { $0.pid == appPid && $0.wid == identity.wid }) {
            return window.isFullscreen || windows.contains {
                $0.pid == appPid && $0.isFullscreen && $0.isOnVisibleSpace && $0.display != nil
                    && $0.display == window.display
            }
        }
        return activeWindowIsFullscreen
            || windows.contains { $0.pid == appPid && $0.isFullscreen && $0.isOnCurrentSpace }
    }
}

/// Matches windows/apps against the user's exception rules. Three independent, pure questions:
///   • `hidesWindow` — should this window be hidden from the switcher? (the exception's `hide` rule)
///   • `disablesShortcuts` — should AltTab's global shortcuts be turned off while this app is
///     frontmost? (the exception's `ignore` rule)
///   • `hidesDockPreview` — should hovering this app's Dock icon show nothing? (`hideDockPreview`)
/// All share the bundle-id gate `covers`. Operates on canonical `WindowState` / `ApplicationState`
/// records — no `Window`/`Application` references, so it tests with plain data.
enum ExceptionMatcher {
    /// See "Bundle-id gate" in ExceptionMatcherSpecs.md.
    static func covers(_ entry: String, bundleId id: String) -> Bool {
        guard !entry.isEmpty else { return false }
        return id == entry || id.hasPrefix(entry.hasSuffix(".") ? entry : entry + ".")
    }

    /// The one bundle id `entry` covers among `ids` (repeats count once), or nil when it covers none or several.
    static func soleCoveredBundleId(_ entry: String, among ids: [String]) -> String? {
        let covered = Set(ids.filter { covers(entry, bundleId: $0) })
        return covered.count == 1 ? covered.first : nil
    }

    /// An exception applies to a window iff it covers the window's app and its `hide` rule fires.
    /// nil bundle-id never matches.
    ///
    /// `activeAppOverride` is set when the filter is "Active app" and this window's app is the active
    /// one (#5810): the user asked to see this app's windows, which is a stronger intent than the
    /// Exceptions list, so the blanket `.always` / `.whenNoOpenWindow` hide rules are ignored. The
    /// narrower `.windowTitleContains` rule still fires, since it only hides *some* windows.
    static func hidesWindow(_ s: WindowState, _ app: ApplicationState, exceptions: [ExceptionEntry],
                            activeAppOverride: Bool = false) -> Bool {
        guard let id = app.bundleIdentifier else { return false }
        return exceptions.contains { e in
            covers(e.bundleIdentifier, bundleId: id) && hideMatches(e, s, activeAppOverride: activeAppOverride)
        }
    }

    static func hideMatches(_ e: ExceptionEntry, _ s: WindowState, activeAppOverride: Bool = false) -> Bool {
        switch e.hide {
            case .none: return false
            case .always: return !activeAppOverride
            case .whenNoOpenWindow: return !activeAppOverride && s.isWindowlessApp
            case .windowTitleContains:
                guard let patterns = e.windowTitleContains, !patterns.isEmpty else { return false }
                return patterns.contains { !$0.isEmpty && s.title.contains($0) }
        }
    }

    /// Shortcuts are disabled while an app is frontmost iff a matching exception's `ignore` rule fires:
    /// `.always`, or `.whenFullscreen` while `isFullscreen` (the app's resolved fullscreen context,
    /// `ShortcutExceptionContextResolver`). nil bundle-id never matches.
    static func disablesShortcuts(_ app: ApplicationState, isFullscreen: Bool, exceptions: [ExceptionEntry]) -> Bool {
        guard let id = app.bundleIdentifier else { return false }
        return exceptions.contains { e in
            covers(e.bundleIdentifier, bundleId: id) && (e.ignore == .always || (e.ignore == .whenFullscreen && isFullscreen))
        }
    }

    /// nil bundle-id never matches.
    static func hidesDockPreview(bundleIdentifier id: String?, exceptions: [ExceptionEntry]) -> Bool {
        guard let id else { return false }
        return exceptions.contains { $0.hideDockPreview && covers($0.bundleIdentifier, bundleId: id) }
    }
}
