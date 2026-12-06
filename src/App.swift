import Cocoa

class App: ExceptionGuardApplication {
    /// Held for the process lifetime. `static let` is lazy, so `init` has to touch it or App Nap is never
    /// disabled.
    private static let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
        reason: "Prevent App Nap to preserve responsiveness")
    static let bundleIdentifier = Bundle.main.bundleIdentifier!
    static let bundleURL = Bundle.main.bundleURL
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as! String
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as! String
    static let repository = "https://github.com/lwouis/alt-tab-macos"
    static let appIcon: CGImage = {
        let url = Bundle.main.url(forResource: "app", withExtension: "png")!
        let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
        return CGImageSourceCreateImageAtIndex(source, 0, nil)!
    }()

    override class var shared: App { super.shared as! App }
    private static var pendingShowSettingsWindow = false

    override init() {
        super.init()
        _ = Self.activity
        delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("Class only supports programmatic initialization")
    }

    /// Rebuilds what depends on Preferences, the screens or the system appearance.
    /// The switcher UI only exists once permissions are granted, so this bails until it is built
    /// (`TilesView.reset` traps on `TilesPanel.shared`).
    static func resetPreferencesDependentComponents() {
        AppWindowsPanel.hide()
        guard TilesPanel.shared != nil else { return }
        TilesView.reset()
    }

    private static var relaunchOnTerminate = false

    /// The replacement starts from `applicationWillTerminate`, after this process re-enables the native hotkeys:
    /// they are session-global, so a re-enable landing after the new instance's disable would leave both
    /// switchers on ⌘⇥. The capture drain in `applicationShouldTerminate` can delay that write by up to 5s.
    static func restart() {
        relaunchOnTerminate = true
        App.shared.terminate(nil)
    }

    /// Ordering the panel out makes AppKit make another of AltTab's windows key; the `SecondaryWindows` refuse
    /// key meanwhile.
    static func hideTilesPanelWithoutChangingKeyWindow() {
        SecondaryWindows.canBecomeKey = false
        TilesPanel.shared.orderOut(nil)
        SecondaryWindows.canBecomeKey = true
    }

    static func showDebugLogsWindow() {
        if DebugLogsWindow.shared == nil { _ = DebugLogsWindow() }
        showSecondaryWindow(DebugLogsWindow.shared!)
    }

    @objc static func showSettingsWindow() {
        guard Menubar.isInitialized else {
            pendingShowSettingsWindow = true
            return
        }
        if SettingsWindow.shared == nil { _ = SettingsWindow() }
        showSecondaryWindow(SettingsWindow.shared!)
    }

    /// ⌘H. AppKit disables the standard `hide:` menu item for an accessory (`LSUIElement`) app, so that item's key
    /// equivalent never fires; calling `hide` directly still hides it.
    @objc static func hideApp() {
        App.shared.hide(nil)
    }

    @objc static func showAboutWindow() {
        DismissalInput.cancel()
        App.shared.activate(ignoringOtherApps: true)
        AboutPanel.show()
    }

    static func showSecondaryWindow(_ window: NSWindow) {
        DismissalInput.cancel()
        NSScreen.updatePreferred()
        // A hidden app's windows stay off screen through `makeKeyAndOrderFront` (`SettingsWindow.close()` hides AltTab).
        if App.shared.isHidden { App.shared.unhide(nil) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        App.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        // ObjCExceptionCatcher guards a corrupt persisted frame (non-finite / out of Int32 bounds):
        // applying it throws NSInternalInconsistencyException and would abort the app.
        var restored = false
        ObjCExceptionCatcher.catching { restored = window.setFrameUsingName(window.frameAutosaveName) }
        if !restored {
            // `repositionPanel` moves the window onto the preferred screen; `center()` then gives it AppKit's
            // placement on that screen (centered horizontally, somewhat above center vertically).
            NSScreen.preferred.repositionPanel(window)
            window.center()
        }
    }

    private static func showSettingsWindowOnFirstLaunchIfNeeded() {
        guard !Preferences.settingsWindowShownOnFirstLaunch else { return }
        showSettingsWindow()
        Preferences.markSettingsWindowShownOnFirstLaunch()
    }

    static func showPermissionsWindow() {
        if PermissionsWindow.shared == nil { _ = PermissionsWindow() }
        PermissionsWindow.show()
    }

    static func checkIfShortcutsShouldBeDisabled(_ activeWindow: Window?, _ activeApp: Application?) {
        let app = activeWindow?.application ?? activeApp!
        let isFullscreen = attendedWindowIsFullscreen(app, activeWindow)
        let shortcutsShouldBeDisabled = ExceptionMatcher.disablesShortcuts(
            app.state,
            isFullscreen: isFullscreen,
            exceptions: Preferences.exceptions)
        KeyboardEvents.toggleGlobalShortcuts(shortcutsShouldBeDisabled)
        if shortcutsShouldBeDisabled && SwitcherSession.isActive {
            Switcher.hideUi()
        }
    }

    private static func attendedWindowIsFullscreen(_ app: Application, _ activeWindow: Window?) -> Bool {
        let visibleSpaces = Set(Spaces.visibleSpaces)
        return ShortcutExceptionContextResolver.isFullscreen(AttentionEngine.currentUserContext, appPid: app.pid,
            activeWindowIsFullscreen: activeWindow?.isFullscreen == true,
            windows: Windows.list.compactMap {
                guard let wid = $0.cgWindowId else { return nil }
                let observed = $0.spaceMembershipObservation.spaceIds ?? []
                let display = observed.lazy.compactMap { space in
                    Spaces.screenSpacesMap.first { $0.value.contains(space) }.map { $0.key as String }
                }.first
                return FullscreenWindowEvidence(pid: $0.application.pid, wid: wid,
                    isFullscreen: $0.isFullscreen, isOnCurrentSpace: $0.spaceIds.contains(Spaces.currentSpaceId),
                    display: display, isOnVisibleSpace: observed.contains { visibleSpaces.contains($0) })
            })
    }

    private static var didContinueAppLaunch = false

    /// Exactly once, whatever asks. A second run starts a second input-events thread while the first keeps
    /// running (the old RunLoop still retains the old taps' sources, so both threads get every event).
    static func continueAppLaunchAfterPermissionsAreGranted() {
        guard !StartupRecovery.isRecovering else {
            Logger.warning { "launch continuation ignored: startup recovery active" }
            return
        }
        guard !didContinueAppLaunch else {
            Logger.warning { "launch continuation asked for twice; ignoring" }
            return
        }
        didContinueAppLaunch = true
        Logger.info { "System permissions are granted; continuing launch" }
        BackgroundWork.start()
        // The WindowServer tap runs before the permission gate, so the apps it created by now have no AX observer:
        // `AxObserverRegistry` drops work until `start()` makes its thread. A second registration is refused.
        Applications.list.forEach { AxObserverRegistry.shared.processStarted($0.pid) }
        NSScreen.updatePreferred()
        Appearance.update()
        TilesPanel.updateMaxPossibleThumbnailSize()
        TilesPanel.updateMaxPossibleAppIconSize()
        // Discovery starts as soon as Accessibility is granted, so windows found while the permissions window
        // still waited on Screen Recording fetched their app icon at size zero, and got none
        Set(Windows.list.map { $0.application }).forEach { $0.fetchAppIcon() }
        Menubar.initialize()
        MainMenu.create()
        _ = TilesPanel()
        Spaces.refresh()
        Screens.refresh()
        ScreensEvents.observe()
        SystemAppearanceEvents.observe()
        SystemScrollerStyleEvents.observe()
        SystemKeyRepeatEvents.observe()
        InputSourceEvents.observe()
        ScreenLockEvents.observe()
        SleepWakeEvents.observe()
        Applications.initialDiscovery()
        // The one initial window inventory; later ones ride events + switcher shows. It belongs here, not in
        // the WindowServer tap: the tap is installed before the permission gate, and this needs `Spaces.refresh`
        // to have run (the sweep bails on an empty Space list). Deferred a beat so it doesn't compete with the
        // rest of launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            // Asynchronous: its windows land later, so the z-order guess can't be seeded
            // here. `Windows.reseedZOrderDuringStartup` makes it as the windows arrive.
            Applications.manuallyRefreshAllWindows()
        }
        KeyboardEvents.addEventHandlers()
        guard !StartupRecovery.isRecovering else { return }
        // Evaluate the "ignore shortcuts" exception for whatever app is already frontmost at launch:
        // no didActivateApplication fires for it, so without this an app blacklisted with ignore=.always keeps
        // AltTab's shortcut registered after an auto-update relaunch until the user switches away and back.
        if let frontmostPid = Applications.frontmostPid, let frontmostApp = Applications.findOrCreate(frontmostPid) {
            checkIfShortcutsShouldBeDisabled(frontmostApp.focusedWindow, frontmostApp)
        }
        CursorEvents.observe()
        guard !StartupRecovery.isRecovering else { return }
        // With the other taps, not with `WindowServerEvents`: it needs Accessibility (`tapCreate` returns nil
        // without it) and the input-devices runloop, neither of which exists before this point.
        WindowAttentionEvents.observe()
        PreferencesEvents.initialize()
        #if DEBUG
        BenchmarkRunner.startIfNeeded()
        #endif
        showSettingsWindowOnFirstLaunchIfNeeded()
        if pendingShowSettingsWindow {
            pendingShowSettingsWindow = false
            showSettingsWindow()
        }
        Logger.info { "Finished launching AltTab" }
    }
}

extension App: NSApplicationDelegate {
    func applicationDidFinishLaunching(_ aNotification: Notification) {
        App.shared.disableRelaunchOnLogin()
        Logger.initialize()
        MainThreadStall.observe()
        #if DEBUG
        MainThreadWatchdog.start()
        #endif
        Logger.info { "Launching AltTab \(App.version)" }
        // Create the background queues before anything that can pump the main run loop re-entrantly (the
        // WindowServer tap's discovery): `Window.init` reaches `BackgroundWork.screenshotsQueue`, an
        // implicitly-unwrapped optional, through `Application.fetchAppIcon`, and traps if it is still nil.
        // preStart only allocates queues, so it needs nothing before it.
        BackgroundWork.preStart()
        // Same reasoning as the queues above: a preference the user never changed lives only in the
        // registration domain, so reading one before `registerDefaults()` traps on the force-unwrap in
        // `CachedUserDefaults.getThenConvertOrReset`. This only touches UserDefaults + TIS (main-thread),
        // so it depends on nothing below.
        Preferences.initialize()
        // Debug and Release share a bundle id, so the Debug default is registered (never saved), and Release
        // removes the copy older Debug builds saved.
        #if DEBUG
        UserDefaults.standard.register(defaults: ["NSConstraintBasedLayoutVisualizeMutuallyExclusiveConstraints": true])
        #else
        UserDefaults.standard.removeObject(forKey: "NSConstraintBasedLayoutVisualizeMutuallyExclusiveConstraints")
        #endif
        // `NSScreen.preferred` starts from the first screen, and there is none while a login launch races the
        // display attaching.
        guard !NSScreen.screens.isEmpty else { return launchOnceAScreenAttaches() }
        launchWithAScreen()
    }

    private func launchWithAScreen() {
        // The WindowServer event tap is CGS-only (needs no Accessibility, no Preferences, no model), so
        // install it before the permission gate. The skeleton is then available immediately and
        // independent of whether the user has granted AX.
        WindowServerEvents.observe()
        AXUIElement.setGlobalTimeout()
        SystemPermissions.ensurePermissionsAreGranted()
    }

    private func launchOnceAScreenAttaches() {
        Logger.warning { "no screen at launch; waiting for one" }
        var observer: NSObjectProtocol?
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard !NSScreen.screens.isEmpty, let token = observer else { return }
            NotificationCenter.default.removeObserver(token)
            observer = nil
            self?.launchWithAScreen()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        App.showSettingsWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        // symbolic hotkeys state persist after the app is quit; we restore this shortcut before quitting
        setNativeCommandTabEnabled(true)
        guard App.relaunchOnTerminate else { return }
        // -n opens a new instance rather than reopening this one; bundlePath picks this copy when several
        // AltTab versions are installed
        Process.launchedProcess(launchPath: "/usr/bin/open", arguments: ["-n", Bundle.main.bundlePath])
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Logger.info { "" }
        makeSureAllCapturesAreFinished()
        return .terminateNow
    }
}

/// Whether `SettingsWindow`, `PermissionsWindow` and `DebugLogsWindow` may take key focus. Only flipped while the
/// switcher's panel is ordered out (`App.hideTilesPanelWithoutChangingKeyWindow`): one of them taking key focus
/// there would steal it from the app the user is switching to.
enum SecondaryWindows {
    static var canBecomeKey = true
}
