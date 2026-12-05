import Foundation

/// Pure decision layer for "can AltTab persist its preferences to disk?" (#5790; rules in
/// `PreferencesPersistenceProbeSpecs.md`). `cfprefsd` brokers `UserDefaults`: it keeps values in memory and flushes
/// them to `~/Library/Preferences/<suite>.plist` on its own schedule, so a setting can look applied in-process yet
/// never reach disk and reset on the next launch. The shell (`PreferencesPersistenceCheck`) gathers the filesystem
/// facts with `FileManager`; this turns them into a verdict.
enum PreferencesPersistenceProbe {
    /// Filesystem facts about one suite's backing plist. Primitives only, so this type compiles into the
    /// `unit-tests` target alongside the kernel (no AppKit, no `FileManager`).
    struct SuiteFacts: Equatable {
        // periphery:ignore - read by the synthesized Equatable
        let suiteName: String
        /// Absolute path of the suite's plist, included verbatim in the user-facing message.
        let plistPath: String
        /// `lstat` succeeded. True for a symlink even when its target is missing (a dangling Mackup link).
        let exists: Bool
        /// The plist path ITSELF is a symbolic link (not followed).
        let isSymlink: Bool
        /// Whether we can write the file. Only meaningful — and only consulted — when `exists && !isSymlink`.
        let isWritable: Bool
    }

    enum Verdict: Equatable {
        case ok
        /// At least one suite can't persist. The arrays name the offending plist paths so the shell can give
        /// the user a tailored fix (un-sync the symlink vs. restore ownership). At least one is non-empty.
        case broken(symlinkedPaths: [String], unwritablePaths: [String])
    }

    static func verdict(_ facts: [SuiteFacts]) -> Verdict {
        var symlinked = [String]()
        var unwritable = [String]()
        for f in facts {
            guard f.exists else { continue } // absent ⇒ fail-safe OK (no file yet, or transient)
            if f.isSymlink {
                symlinked.append(f.plistPath) // symlink wins; don't also flag writability of the link
                continue
            }
            if !f.isWritable {
                unwritable.append(f.plistPath)
            }
        }
        if symlinked.isEmpty && unwritable.isEmpty {
            return .ok
        }
        return .broken(symlinkedPaths: symlinked, unwritablePaths: unwritable)
    }
}
