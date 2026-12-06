import Foundation

/// The one line under each app in the Exceptions list: a short name for what each active rule affects (the switcher,
/// shortcuts, Dock previews), without its condition, joined into one line. The names are short so all three fit the
/// sidebar's one truncating line.
enum ExceptionRowSummary {
    static func text(_ e: ExceptionEntry, hide: String, ignore: String, dockPreview: String) -> String {
        ((e.hide == .none ? [] : [hide]) + (e.ignore == .none ? [] : [ignore]) + (e.hideDockPreview ? [dockPreview] : []))
            .joined(separator: " • ")
    }
}
