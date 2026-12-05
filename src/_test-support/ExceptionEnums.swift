// Test-target copy of the two exception enums in MacroPreferences.swift, which isn't in the test target.
// Keep the raw values identical: they are the persisted format.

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
