import Foundation

/// One row of the Exceptions list, stored as JSON under the `exceptions` key.
struct ExceptionEntry: Codable, Equatable {
    var bundleIdentifier: String
    var hide: ExceptionHidePreference
    var ignore: ExceptionIgnorePreference
    var hideDockPreview: Bool

    init(bundleIdentifier: String, hide: ExceptionHidePreference, ignore: ExceptionIgnorePreference, hideDockPreview: Bool = false) {
        self.bundleIdentifier = bundleIdentifier
        self.hide = hide
        self.ignore = ignore
        self.hideDockPreview = hideDockPreview
    }

    // An entry that fails to decode is skipped by `CachedUserDefaults.jsonArray`, and the next save from Settings
    // drops it with all its rules. So the retired window-title hide value `"3"` reads as `.none`, and a missing
    // `hideDockPreview` reads as false. Any other unknown hide value (a newer build's) still fails, so the entry is
    // skipped rather than rewritten as `.none`.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.bundleIdentifier = try c.decode(String.self, forKey: .bundleIdentifier)
        self.hide = try c.decode(String.self, forKey: .hide) == "3" ? .none : try c.decode(ExceptionHidePreference.self, forKey: .hide)
        self.ignore = try c.decode(ExceptionIgnorePreference.self, forKey: .ignore)
        self.hideDockPreview = try c.decodeIfPresent(Bool.self, forKey: .hideDockPreview) ?? false
    }
}

/// Stored by raw value in the exceptions JSON, so the raw values must not change. `"3"` is retired: older saves
/// still hold it (read as `.none` by `ExceptionEntry`), so a new case must not reuse it.
enum ExceptionHidePreference: String, CaseIterable, Codable {
    case none = "0"
    case always = "1"
    case whenNoOpenWindow = "2"
}

/// Stored by raw value in the exceptions JSON, so the raw values must not change.
enum ExceptionIgnorePreference: String, CaseIterable, Codable {
    case none = "0"
    case always = "1"
    case whenFullscreen = "2"
}
