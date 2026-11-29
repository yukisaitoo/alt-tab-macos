// Test-target copy of the exceptions model (`ExceptionEntry` in Preferences.swift, the two enums in
// MacroPreferences.swift); neither file is in the test target. Keep the raw values identical: they are
// the persisted format.

enum ExceptionHidePreference: String, Codable, CaseIterable {
    case none = "0"
    case always = "1"
    case whenNoOpenWindow = "2"
    case windowTitleContains = "3"
}

enum ExceptionIgnorePreference: String, Codable, CaseIterable {
    case none = "0"
    case always = "1"
    case whenFullscreen = "2"
}

struct ExceptionEntry: Codable, Equatable {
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
}
