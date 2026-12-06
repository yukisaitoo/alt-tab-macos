import Foundation

/// "Reset all settings" (see `PreferencesResetSpecs.md`): wipes the preferences domain but keeps the declined Screen
/// Recording permission, so the restart doesn't ask for it again.
enum PreferencesReset {
    static let keptKeys = ["screenRecordingPermissionSkipped"]

    /// Reads the saved domain, not `object(forKey:)`, which would also return registered defaults and write them back.
    static func resetAll(_ defaults: UserDefaults, domain: String) {
        let saved = defaults.persistentDomain(forName: domain) ?? [:]
        let kept = keptKeys.compactMap { key in saved[key].map { (key, $0) } }
        defaults.removePersistentDomain(forName: domain)
        kept.forEach { defaults.set($0.1, forKey: $0.0) }
    }
}
