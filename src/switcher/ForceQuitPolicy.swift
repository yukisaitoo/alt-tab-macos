/// What the force-quit shortcut does to the selected tile's app.
enum ForceQuitPolicy {
    enum Action: Equatable {
        case nothing
        case quitNormally
        case kill
    }

    /// A held key repeats, and once the first press has killed an app the selection sits on another one, so a
    /// repeat does nothing. AltTab itself quits the normal way: a kill skips `applicationWillTerminate`, which
    /// switches the system ⌘⇥ back on when the trigger is ⌘⇥ and had replaced it.
    static func action(isARepeat: Bool, isOwnProcess: Bool) -> Action {
        guard !isARepeat else { return .nothing }
        return isOwnProcess ? .quitNormally : .kill
    }
}
