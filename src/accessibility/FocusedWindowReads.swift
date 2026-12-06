import Cocoa

/// The two reads of an app's focused window that the attention model asks for: after a plain activation, and
/// after AltTab's own switch. Each answer goes back through the reducer.
enum FocusedWindowReads {
    /// A plain activation names only a process. When the model has no focused-window fact for it, perform the
    /// one read that fills that hole. The answer carries the issue sequence allocated by `AttentionDriver`,
    /// and therefore loses to any app answer that overtook it.
    static func onActivation(_ pid: pid_t) {
        read(pid, key: "pid-\(pid)-activation-focus", viaActivationRead: true)
    }

    /// **AltTab's own switch is heard from the OS, never assumed.** Once the focus operation has run, ask the
    /// app where key focus actually landed. A switch inside the app that is already frontmost produces no
    /// activation, so for an app whose AX focus notifications never arrive this read is the only thing that
    /// says the user moved (`testTwoAltTabsIntoTheSameAppBothMoveTheOrder`). A focus that did not take reads
    /// back the window that kept focus, and the order stays true to the screen.
    static func afterFocusing(_ pid: pid_t, attempt: Int = 0) {
        read(pid, key: "pid-\(pid)-post-focus", viaActivationRead: false, attempt: attempt)
    }

    /// A read the 250ms cap of `AXUIElement.focusedWindow` cut short is asked again rather than answered empty
    /// (`FocusIntentPolicy.focusedWindowAnswer`).
    ///
    /// **An activation read reports on every exit**, including a refused process and a read that gives up
    /// after the retry budget: `AttentionDriver` issues no further activation read for a process while one is
    /// outstanding.
    private static func read(_ pid: pid_t, key: String, viaActivationRead: Bool, attempt: Int = 0) {
        let unanswered = { DispatchQueue.main.async { answered(pid, nil, viaActivationRead, attempt) } }
        guard Applications.findOrCreate(pid) != nil else {
            if viaActivationRead { unanswered() }
            return
        }
        AxCallScheduler.shared.schedule(key: key, pid: pid, onGiveUp: viaActivationRead ? unanswered : nil) {
            // Our own windows (e.g. Preferences) are tracked like any app's; both reads use the pid-aware
            // wrappers so an own-process query runs AppKit on main.
            let focused = try FocusIntentPolicy.focusedWindowAnswer { try AXUIElement.focusedWindow(pid: pid) }
            let wid = focused.flatMap { try? $0.cgWindowId(pid: pid) }
            DispatchQueue.main.async { answered(pid, wid, viaActivationRead, attempt) }
        }
    }

    /// The read came back. The post-focus one is the answer the pending switch was waiting for, whether or
    /// not the app named a window.
    private static func answered(_ pid: pid_t, _ wid: CGWindowID?, _ viaActivationRead: Bool, _ attempt: Int) {
        if !viaActivationRead {
            guard !readAgainIfTooEarly(pid, wid, attempt) else { return }
            FocusIntents.shared.heardBack(pid: pid)
        }
        if let wid {
            return TrackedWindowStateBridge.dispatch(.axFocusedWindowRead(pid: pid, wid: wid,
                viaActivationRead: viaActivationRead))
        }
        // A windowless app, one refusing the read, or one that never answered. The activation read reports it:
        // the model asked for that read and would otherwise keep waiting on it forever.
        guard viaActivationRead else { return }
        TrackedWindowStateBridge.dispatch(.axFocusedWindowReadFailed(pid: pid))
    }

    /// See `FocusIntentPolicy.answeredTooEarly`.
    private static func readAgainIfTooEarly(_ pid: pid_t, _ wid: CGWindowID?, _ attempt: Int) -> Bool {
        guard FocusIntents.shared.answeredTooEarly(pid: pid, wid: wid, attempt: attempt) else { return false }
        DispatchQueue.main.asyncAfter(deadline: .now() + FocusIntentPolicy.earlyAnswerRereadDelay) {
            afterFocusing(pid, attempt: attempt + 1)
        }
        return true
    }
}
