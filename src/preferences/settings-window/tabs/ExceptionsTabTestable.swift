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

/// What a finished edit of the editor's Bundle ID field does, given every entry's id and the edited entry's index.
enum ExceptionBundleIdEdit: Equatable {
    /// The trimmed value is empty: the field goes back to the entry's id.
    case revert
    /// Another entry already has the id: that entry gets selected, and the edited one keeps its id.
    case selectExisting(Int)
    case accept(String)

    static func resolve(_ typed: String, editing index: Int, ids: [String]) -> ExceptionBundleIdEdit {
        let id = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return .revert }
        // an unchanged id stays even when another entry shares it, so leaving the field doesn't jump away
        let unchanged = ids.indices.contains(index) && ids[index] == id
        guard !unchanged, let existing = ids.indices.first(where: { $0 != index && ids[$0] == id }) else { return .accept(id) }
        return .selectExisting(existing)
    }
}
