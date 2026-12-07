import Foundation

/// What the quit shortcut does to the selected tile's app.
enum QuitPolicy {
    enum Action: Equatable {
        case nothing
        case quitOwnProcess
        /// Beep and leave the app alone.
        case refuse
        /// An ordinary quit request, the one the app's own Quit menu item sends: the app may ask to save or to
        /// confirm, and may stay open.
        case quit
        /// The app gets no chance to save or to refuse.
        case kill
    }

    /// How long an app has to act on a quit request before another press may kill it. A choice, not a measurement.
    static let secondsBeforeAKill: TimeInterval = 1

    /// In this order:
    /// - A held key repeats, and once a press has removed an app the selection sits on another one, so a repeat
    ///   does nothing.
    /// - AltTab itself quits the normal way: a kill skips `applicationWillTerminate`, which switches the system
    ///   ⌘⇥ back on when the trigger is ⌘⇥ and had replaced it.
    /// - An app macOS restarts (`restartsAfterKill`) is refused: a kill only makes it disappear and come back.
    /// - `secondsSinceQuitRequest` is nil until this switcher session has asked this app to quit. A press
    ///   after that kills an app that is still there, unless it comes so soon that the app may still be
    ///   quitting, and saving, on its own.
    static func action(isARepeat: Bool, isOwnProcess: Bool, isRestartedByMacos: Bool,
                       secondsSinceQuitRequest: TimeInterval?) -> Action {
        guard !isARepeat else { return .nothing }
        guard !isOwnProcess else { return .quitOwnProcess }
        guard !isRestartedByMacos else { return .refuse }
        guard let waited = secondsSinceQuitRequest else { return .quit }
        return waited >= secondsBeforeAKill ? .kill : .nothing
    }

    /// Whether `job`, one launchd job file (`launchd.plist(5)`), makes launchd start `executablePath` again
    /// after a kill. launchd restarts a job's program after every exit when `KeepAlive` is true, and after
    /// every exit that isn't a clean one when `KeepAlive` is a dictionary whose `SuccessfulExit` is false; a
    /// kill is never a clean exit. Finder is such a job: killed, it is back a second later with its windows.
    /// The other `KeepAlive` conditions (`PathState`, `Crashed`) don't count.
    static func restartsAfterKill(_ job: [String: Any], executablePath: String) -> Bool {
        guard (job["Program"] as? String ?? (job["ProgramArguments"] as? [String])?.first) == executablePath else { return false }
        if let always = job["KeepAlive"] as? Bool { return always }
        return (job["KeepAlive"] as? [String: Any])?["SuccessfulExit"] as? Bool == false
    }
}
