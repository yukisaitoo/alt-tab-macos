import Cocoa

/// What one `AXTitleChanged` delivery is worth, once the element carrying it has been asked what it is.
enum AxTitleVerdict: Equatable {
    /// the window renamed itself; this is the string to record
    case apply(String)
    /// something INSIDE the window renamed itself, which says nothing about the window's own title
    case ignoreNotTheWindow
    /// the window's element answered no title at all
    case ignoreNoTitle
}

/// **Whose name is in an `AXTitleChanged`.** A delivery can name any element of the app, and its wid only
/// says which window the element sits in, so the element's role decides whether the title is the window's.
/// Why, and the bug it prevents (#6011): `AxTitleNotificationPolicySpecs.md`.
enum AxTitleNotificationPolicy {
    /// The role decides before the string does: a descendant is refused even when its title looks perfectly
    /// usable, because a plausible string from the wrong element is the harder bug to see.
    ///
    /// An EMPTY title from the window itself is applied, not ignored. The window really has no title then,
    /// and choosing what to show for that is `Window.bestEffortTitle`'s job (the WindowServer's title, then
    /// the app name), not this one's.
    static func verdict(role: String?, title: String?) -> AxTitleVerdict {
        guard role == kAXWindowRole else { return .ignoreNotTheWindow }
        guard let title else { return .ignoreNoTitle }
        return .apply(title)
    }

    /// Whether the app's pushes make a title-only read of this window redundant. A window whose AX title is
    /// empty is titled by the WindowServer alone, so a push has nothing to carry for it: Chrome web apps
    /// subscribe fine and never announce a rename (#6089).
    static func pushCoversTitle(appDeliversTitles: Bool, axTitleIsEmpty: Bool) -> Bool {
        appDeliversTitles && !axTitleIsEmpty
    }
}
