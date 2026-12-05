import Cocoa
import Carbon.HIToolbox.Events
import ShortcutRecorder

class Preferences {
    private static let defaultValues: [String: Any] = [
        "focusWindowShortcut": defaultShortcut(returnKeyEquivalent()),
        "cancelShortcut": defaultShortcut("⎋"),
        "closeWindowShortcut": defaultShortcut("W"),
        "minDeminWindowShortcut": defaultShortcut("M"),
        "toggleFullscreenWindowShortcut": defaultShortcut("F"),
        "hideShowAppShortcut": defaultShortcut("H"),
        "appWindowsPanelSpaces": AppWindowsPanelSpaces.allSpaces.indexAsString,
        "dockPreviews": "true",
        "appearanceSize": AppearanceSizePreference.medium.indexAsString,
        "showOnScreen": ShowOnScreenPreference.active.indexAsString,
        "showTitles": ShowTitlesPreference.windowTitle.indexAsString,
        "shortcutStyle": ShortcutStylePreference.focusOnRelease.indexAsString,
        "startAtLogin": "true",
        "menubarIconShown": "true",
        "exceptions": defaultExceptions(),
        "captureWindowsInBackground": "true",
        "screenRecordingPermissionSkipped": "false",
        "settingsWindowShownOnFirstLaunch": "false",
        // the one switcher shortcut: hold ⌘, press ⇥
        "holdShortcut": defaultShortcut("⌘"),
        "nextWindowShortcut": defaultShortcut("⇥"),
        "appsToShow": AppsToShowPreference.all.indexAsString,
        "spacesToShow": SpacesToShowPreference.all.indexAsString,
        "screensToShow": ScreensToShowPreference.all.indexAsString,
        "showMinimizedWindows": ShowHowPreference.show.indexAsString,
        "showHiddenWindows": ShowHowPreference.show.indexAsString,
        "showFullscreenWindows": ShowHowPreference.show.indexAsString,
        "showWindowlessApps": ShowHowPreference.showAtTheEnd.indexAsString,
        "windowOrder": WindowOrderPreference.recentlyFocused.indexAsString,
        "showTabsAsWindows": GroupTabsPreference.singleWindow.indexAsString,
    ]

    static let emptyShortcut = Shortcut(code: .none, modifierFlags: [], characters: nil, charactersIgnoringModifiers: nil)
    /// A stored shortcut is a dictionary. Only `secureData` is read back; `string` is a readable copy for `defaults read`.
    private static let shortcutStorageStringField = "string"
    private static let shortcutStorageDataField = "secureData"

    // shortcuts
    static var holdShortcut: Shortcut? { CachedUserDefaults.shortcut("holdShortcut") }
    static var nextWindowShortcut: Shortcut? { CachedUserDefaults.shortcut("nextWindowShortcut") }

    // bools and JSON
    static var dockPreviews: Bool { CachedUserDefaults.bool("dockPreviews") }
    static var startAtLogin: Bool { CachedUserDefaults.bool("startAtLogin") }
    static var exceptions: [ExceptionEntry] { CachedUserDefaults.jsonArray("exceptions", ExceptionEntry.self) }
    static var captureWindowsInBackground: Bool { CachedUserDefaults.bool("captureWindowsInBackground") }
    static var screenRecordingPermissionSkipped: Bool { CachedUserDefaults.bool("screenRecordingPermissionSkipped") }
    static var settingsWindowShownOnFirstLaunch: Bool { CachedUserDefaults.bool("settingsWindowShownOnFirstLaunch") }
    static var menubarIconShown: Bool { CachedUserDefaults.bool("menubarIconShown") }

    // macro preferences
    static var appWindowsPanelSpaces: AppWindowsPanelSpaces { CachedUserDefaults.macroPref("appWindowsPanelSpaces", AppWindowsPanelSpaces.allCases) }
    static var appearanceSize: AppearanceSizePreference { CachedUserDefaults.macroPref("appearanceSize", AppearanceSizePreference.allCases) }
    static var showOnScreen: ShowOnScreenPreference { CachedUserDefaults.macroPref("showOnScreen", ShowOnScreenPreference.allCases) }
    static var showTitles: ShowTitlesPreference { CachedUserDefaults.macroPref("showTitles", ShowTitlesPreference.allCases) }
    static var appsToShow: AppsToShowPreference { CachedUserDefaults.macroPref("appsToShow", AppsToShowPreference.allCases) }
    static var spacesToShow: SpacesToShowPreference { CachedUserDefaults.macroPref("spacesToShow", SpacesToShowPreference.allCases) }
    static var screensToShow: ScreensToShowPreference { CachedUserDefaults.macroPref("screensToShow", ScreensToShowPreference.allCases) }
    static var showMinimizedWindows: ShowHowPreference { CachedUserDefaults.macroPref("showMinimizedWindows", ShowHowPreference.allCases) }
    static var showHiddenWindows: ShowHowPreference { CachedUserDefaults.macroPref("showHiddenWindows", ShowHowPreference.allCases) }
    /// Fullscreen windows can't go at the end. The switcher and Settings parse the stored value against this same
    /// list because they share one cache entry, so neither can cache a choice the other doesn't offer.
    static let showFullscreenWindowsChoices = ShowHowPreference.allCases.filter { $0 != .showAtTheEnd }
    static var showFullscreenWindows: ShowHowPreference { CachedUserDefaults.macroPref("showFullscreenWindows", showFullscreenWindowsChoices) }
    static var showWindowlessApps: ShowHowPreference { CachedUserDefaults.macroPref("showWindowlessApps", ShowHowPreference.allCases) }
    static var windowOrder: WindowOrderPreference { CachedUserDefaults.macroPref("windowOrder", WindowOrderPreference.allCases) }
    static var groupTabs: GroupTabsPreference { CachedUserDefaults.macroPref("showTabsAsWindows", GroupTabsPreference.allCases) }
    static var shortcutStyle: ShortcutStylePreference { CachedUserDefaults.macroPref("shortcutStyle", ShortcutStylePreference.allCases) }

    static func initialize() {
        registerDefaults()
    }

    static func resetAll() {
        PreferencesReset.resetAll(UserDefaults.standard, domain: App.bundleIdentifier)
    }

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: defaultValues)
    }

    static func markSettingsWindowShownOnFirstLaunch() {
        set("settingsWindowShownOnFirstLaunch", "true", false)
    }

    private static func defaultShortcut(_ keyEquivalent: String) -> [String: Any] {
        shortcutStorage(shortcutFromKeyEquivalent(keyEquivalent), keyEquivalent)
    }

    static func setShortcut(_ key: String, _ shortcut: Shortcut?, _ notify: Bool = true) {
        setShortcut(key, shortcut, stringRepresentation: nil, notify)
    }

    static func setShortcut(_ key: String, _ shortcut: Shortcut?, stringRepresentation: String?, _ notify: Bool = true) {
        write(key, notify) { UserDefaults.standard.set(shortcutStorage(shortcut, stringRepresentation), forKey: key) }
    }

    static func shortcut(_ key: String) -> Shortcut? {
        CachedUserDefaults.shortcut(key)
    }

    /// Every preference but the shortcuts and the exceptions is stored as a string.
    static func set(_ key: String, _ value: String, _ notify: Bool = true) {
        write(key, notify) { UserDefaults.standard.set(value, forKey: key) }
    }

    static func setExceptions(_ entries: [ExceptionEntry]) {
        write("exceptions", true) { UserDefaults.standard.set(jsonEncode(entries), forKey: "exceptions") }
    }

    static func remove(_ key: String, _ notify: Bool = true) {
        write(key, notify) { UserDefaults.standard.removeObject(forKey: key) }
    }

    /// The setters' path: the store write, then the cache that shadows it (`CachedUserDefaults`), then the observers.
    /// Skipping the invalidation leaves readers on a stale value. Two writes bypass it: `CachedUserDefaults`'s reset
    /// of an unreadable value caches the default at once, and `resetAll` is followed by a restart.
    private static func write(_ key: String, _ notify: Bool, _ mutate: () -> Void) {
        mutate()
        CachedUserDefaults.removeFromCache(key)
        if notify {
            PreferencesEvents.preferenceChanged(key)
        }
    }

    static func returnKeyEquivalent() -> String {
        return LiteralKeyCodeTransformer.shared.transformedValue(NSNumber(value: kVK_Return)) ?? "↩"
    }

    static func defaultExceptions() -> String {
        return jsonEncode([
            ExceptionEntry(bundleIdentifier: "com.apple.finder", hide: .whenNoOpenWindow, ignore: .none),
            ExceptionEntry(bundleIdentifier: "com.apple.FaceTime", hide: .whenNoOpenWindow, ignore: .none),
            ExceptionEntry(bundleIdentifier: "com.apple.ScreenSharing", hide: .none, ignore: .whenFullscreen),
            ExceptionEntry(bundleIdentifier: "com.microsoft.rdc.macos", hide: .none, ignore: .whenFullscreen),
            ExceptionEntry(bundleIdentifier: "com.teamviewer.TeamViewer", hide: .none, ignore: .whenFullscreen),
            ExceptionEntry(bundleIdentifier: "org.virtualbox.app.VirtualBoxVM", hide: .none, ignore: .whenFullscreen),
            ExceptionEntry(bundleIdentifier: "com.parallels.", hide: .none, ignore: .whenFullscreen),
            ExceptionEntry(bundleIdentifier: "com.citrix.XenAppViewer", hide: .none, ignore: .whenFullscreen),
            ExceptionEntry(bundleIdentifier: "com.citrix.receiver.icaviewer.mac", hide: .none, ignore: .whenFullscreen),
            ExceptionEntry(bundleIdentifier: "com.nicesoftware.dcvviewer", hide: .none, ignore: .whenFullscreen),
            ExceptionEntry(bundleIdentifier: "com.vmware.fusion", hide: .none, ignore: .whenFullscreen),
            ExceptionEntry(bundleIdentifier: "com.utmapp.UTM", hide: .none, ignore: .whenFullscreen),
            ExceptionEntry(bundleIdentifier: "com.McAfee.McAfeeSafariHost", hide: .always, ignore: .none),
        ])
    }

    private static func jsonEncode<T>(_ value: T) -> String where T: Encodable {
        return String(data: try! JSONEncoder().encode(value), encoding: .utf8)!
    }

    private static func archiveShortcut(_ shortcut: Shortcut?) -> Data {
        try! NSKeyedArchiver.archivedData(withRootObject: shortcut ?? emptyShortcut, requiringSecureCoding: true)
    }

    private static func shortcutStorage(_ shortcut: Shortcut?, _ stringRepresentation: String?) -> [String: Any] {
        [
            shortcutStorageStringField: stringRepresentation ?? shortcut?.readableStringRepresentation(isASCII: true) ?? "",
            shortcutStorageDataField: archiveShortcut(shortcut),
        ]
    }

    fileprivate static func decodeShortcutStorage(_ value: Any) -> (Bool, Shortcut?) {
        guard let storage = value as? [String: Any], let data = storage[shortcutStorageDataField] as? Data else { return (false, nil) }
        return unarchiveShortcut(data)
    }

    private static func unarchiveShortcut(_ data: Data) -> (Bool, Shortcut?) {
        let shortcut: Shortcut?
        shortcut = try? NSKeyedUnarchiver.unarchivedObject(ofClass: Shortcut.self, from: data)
        guard let shortcut else { return (false, nil) }
        return (true, shortcut.keyCode == .none && shortcut.modifierFlags == [] ? nil : shortcut)
    }

    private static func shortcutFromKeyEquivalent(_ keyEquivalent: String) -> Shortcut? {
        keyEquivalent.isEmpty ? nil : Shortcut(keyEquivalent: keyEquivalent)
    }
}

/// **The cache is there because `UserDefaults` is IPC.** Every miss is a round trip to cfprefsd, and the
/// switcher reads dozens of preferences per show, so what reaches `UserDefaults` from here is what this
/// class failed to absorb.
class CachedUserDefaults {
    private static let cache = ConcurrentMap<String, Any>()
    /// Bumped by every `removeFromCache`, only under `cache`'s lock. A miss stores what it read only if nothing was
    /// invalidated since its lookup: an off-main reader (`SystemPermissions.detect` reads
    /// `screenRecordingPermissionSkipped`) racing a main-thread write would otherwise cache the old value until the
    /// next write to that key.
    private static var invalidations = 0

    static func removeFromCache(_ key: String) {
        cache.withLock {
            invalidations += 1
            $0.removeValue(forKey: key)
        }
    }

    /// The cached value, if any, and the invalidation count to hand to `store` on a miss.
    private static func lookup(_ key: String) -> (value: Any?, seen: Int) {
        cache.withLock { ($0[key], invalidations) }
    }

    private static func store(_ key: String, _ value: Any, _ seen: Int) {
        cache.withLock { if invalidations == seen { $0[key] = value } }
    }

    /// retrieve strings in the globalDomain (e.g. defaults read -g KeyRepeat)
    /// these may be nil since they don't have default values from AltTab
    ///
    /// The value is cached on the way out and served from the cache until `removeFromCache(key)`.
    /// A missing key caches `NSNull` rather than nothing, so the absent case stops being an XPC round trip
    /// to cfprefsd on every read; `cached as? String` reads that back as nil.
    static func globalString(_ key: String) -> String? {
        let (cached, seen) = lookup(key)
        if let cached { return cached as? String }
        let string = UserDefaults.standard.string(forKey: key)
        store(key, string ?? NSNull(), seen)
        return string
    }

    static func shortcut(_ key: String) -> Shortcut? {
        let (cached, seen) = lookup(key)
        if let cached { return cached as? Shortcut }
        guard let objectValue = UserDefaults.standard.object(forKey: key) else {
            store(key, NSNull(), seen)
            return nil
        }
        let (isValid, finalValue) = Preferences.decodeShortcutStorage(objectValue)
        if isValid {
            store(key, finalValue ?? NSNull(), seen)
            return finalValue
        }
        UserDefaults.standard.removeObject(forKey: key)
        return shortcut(key)
    }

    static func bool(_ key: String) -> Bool {
        return getThenConvertOrReset(key, { s in Bool(s) })
    }

    static func macroPref<A>(_ key: String, _ macroPreferences: [A]) -> A {
        return getThenConvertOrReset(key, { s in Int(s).flatMap { macroPreferences[safe: $0] } })
    }

    /// some UI elements (e.g. dropdown, radios) need an int. We find the right int from the MacroPreference index
    static func intFromMacroPref(_ key: String, _ macroPreferences: [MacroPreference]) -> Int {
        let macroPref = macroPref(key, macroPreferences)
        return macroPreferences.firstIndex { $0.localizedString == macroPref.localizedString } ?? 0
    }

    /// An element this build can't read (a case a newer build added, a hand edit) is skipped in memory only; the
    /// stored JSON stays as it is, so a build that knows the element still reads it. The next save of the list (an
    /// edit in Settings) writes it without the skipped elements.
    static func jsonArray<T>(_ key: String, _ type: T.Type) -> [T] where T: Decodable {
        return getThenConvertOrReset(key, { s in
            guard let decoded = try? JSONDecoder().decode(LossyDecodableArray<T>.self, from: Data(s.utf8)) else { return nil }
            if decoded.skipped > 0 {
                Logger.warning { "\(key): skipped \(decoded.skipped) unreadable entries; the stored value is kept" }
            }
            return decoded.elements
        })
    }

    /// `string(forKey:)` is nil for a stored array, dictionary or data (a `defaults write -array`), which gets the same
    /// reset as an unparseable string.
    private static func getThenConvertOrReset<T>(_ key: String, _ getterFn: (String) -> T?) -> T {
        let (cached, seen) = lookup(key)
        if let cached { return cached as! T }
        if let stringValue = UserDefaults.standard.string(forKey: key), let finalValue = getterFn(stringValue) {
            store(key, finalValue, seen)
            return finalValue
        }
        Logger.warning { "\(key): stored value is unreadable; resetting it to the default" }
        UserDefaults.standard.removeObject(forKey: key)
        let defaultStringValue = UserDefaults.standard.string(forKey: key)!
        let defaultFinalValue = getterFn(defaultStringValue)!
        store(key, defaultFinalValue, seen)
        return defaultFinalValue
    }
}

struct ExceptionEntry: Codable {
    var bundleIdentifier: String
    var hide: ExceptionHidePreference
    var ignore: ExceptionIgnorePreference
    var windowTitleContains: [String]?

    init(bundleIdentifier: String, hide: ExceptionHidePreference, ignore: ExceptionIgnorePreference, windowTitleContains: [String]? = nil) {
        self.bundleIdentifier = bundleIdentifier
        self.hide = hide
        self.ignore = ignore
        self.windowTitleContains = windowTitleContains
    }

    // Permissive decoder so we can read both the legacy single-string shape
    // (windowTitleContains: String?) and the current array shape ([String]?). Without this, a legacy
    // entry would fail to decode and be skipped by `CachedUserDefaults.jsonArray`, and the next save
    // from Settings would drop it with its patterns.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.bundleIdentifier = try c.decode(String.self, forKey: .bundleIdentifier)
        self.hide = try c.decode(ExceptionHidePreference.self, forKey: .hide)
        self.ignore = try c.decode(ExceptionIgnorePreference.self, forKey: .ignore)
        if let array = try? c.decode([String].self, forKey: .windowTitleContains) {
            self.windowTitleContains = array.isEmpty ? nil : array
        } else if let string = try? c.decode(String.self, forKey: .windowTitleContains), !string.isEmpty {
            self.windowTitleContains = [string]
        } else {
            self.windowTitleContains = nil
        }
    }
}
