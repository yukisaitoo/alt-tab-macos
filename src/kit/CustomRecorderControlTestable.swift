import Cocoa
import ShortcutRecorder

class CustomRecorderControlTestable {
    /// The arrows always move the selection, so a dialog never offers to unassign them.
    static let arrowKeyIds: Set<String> = ["←", "→", "↑", "↓"]
    /// The Force-Quit chords, ⌘⌥⎋, ⌘⌥⇧⎋ and ⌘⌥⇧⌃⎋. macOS reserves them and they cannot be unbound, so AltTab refuses
    /// to assign them. ⌘⎋ (Game Overlay) is not one of them: the cghid event tap in `KeyboardEvents` intercepts Esc
    /// at HID level, before Game Overlay's hook (#5585).
    static let reservedByMacos = [
        Shortcut(code: KeyCode.escape, modifierFlags: [.command, .option], characters: nil, charactersIgnoringModifiers: nil),
        Shortcut(code: KeyCode.escape, modifierFlags: [.command, .option, .shift], characters: nil, charactersIgnoringModifiers: nil),
        Shortcut(code: KeyCode.escape, modifierFlags: [.command, .option, .shift, .control], characters: nil, charactersIgnoringModifiers: nil),
    ]

    /// The dialog loop of one recording; `true` means save it. `ask` shows the dialog for one problem and returns
    /// whether the user chose to unassign. Every round unassigns an id not unassigned before, or refuses, so the
    /// loop ends.
    static func acceptAfterUnassigning(_ candidateId: String, _ candidateShortcut: Shortcut,
                                       ask: (ShortcutAcceptance, _ canUnassign: Bool) -> Bool, unassign: (String) -> Void) -> Bool {
        var unassigned = Set<String>()
        while true {
            let acceptance = isShortcutAcceptable(candidateId, candidateShortcut)
            if acceptance == .accepted { return true }
            if acceptance == .modifiersOnlyButContainsKeycode { return false }
            let reported = unassignableId(candidateId, acceptance)
            // an id reported again after its unassign means the unassign didn't take; asking again can't help
            guard !unassigned.contains(reported ?? ""), ask(acceptance, reported != nil), let id = reported else { return false }
            unassigned.insert(id)
            unassign(id)
        }
    }

    private static func unassignableId(_ candidateId: String, _ acceptance: ShortcutAcceptance) -> String? {
        switch acceptance {
        case .conflictWithExistingShortcut(let s), .reservedByMacos(let s): return s == candidateId || arrowKeyIds.contains(s) ? nil : s
        default: return nil
        }
    }

    static func isShortcutAcceptable(_ candidateId: String, _ candidateShortcut: Shortcut) -> ShortcutAcceptance {
        if let current = recordedValue(candidateId),
           candidateShortcut.carbonKeyCode == current.carbonKeyCode && candidateShortcut.carbonModifierFlags == current.carbonModifierFlags {
            return .accepted
        }
        if candidateId == "holdShortcut" && candidateShortcut.keyCode != .none {
            return .modifiersOnlyButContainsKeycode
        }
        let newCombos = newCombinationsFromCandidate(candidateId, candidateShortcut)
        let oldCombos = oldCombinationsExcludingTargetOfCandidate(candidateId)
        let currentCombos = currentCombinations()
        if let alreadyAssigned = isAlreadyUsedByAnotherShortcut(newCombos, oldCombos, currentCombos) ?? collisionAmongNewCombinations(newCombos, currentCombos) {
            return .conflictWithExistingShortcut(shortcutAlreadyAssigned: alreadyAssigned)
        }
        if let shortcutUsingEscape = isReservedByMacos(newCombos) {
            return .reservedByMacos(shortcutUsingEscape: shortcutUsingEscape)
        }
        return .accepted
    }

    /// The registered value as its recorder holds it. nextWindowShortcut is registered (`ControlsTab.shortcuts`)
    /// combined with the hold, while its recorder and its saved preference hold the press alone (the recorder doesn't
    /// allow the hold's modifiers, see `ControlsTab.shortcutChangedCallback`), so the hold is stripped.
    private static func recordedValue(_ id: String) -> Shortcut? {
        guard let saved = ControlsTab.shortcuts[id]?.shortcut else { return nil }
        guard id == "nextWindowShortcut" else { return saved }
        let holdModifiers = ControlsTab.shortcuts["holdShortcut"]?.shortcut.modifierFlags ?? []
        return Shortcut(code: saved.keyCode, modifierFlags: saved.modifierFlags.subtracting(holdModifiers), characters: nil, charactersIgnoringModifiers: nil)
    }

    private static func isTrigger(_ id: String) -> Bool {
        id == "holdShortcut" || id == "nextWindowShortcut"
    }

    static func newCombinationsFromCandidate(_ candidateId: String, _ candidateShortcut: Shortcut) -> [(String, Shortcut)] {
        var combos = [(String, Shortcut)]()
        for atShortcut in ControlsTab.shortcuts.values {
            guard atShortcut.id != candidateId
                      && !(atShortcut.shortcut.keyCode == .none && atShortcut.shortcut.modifierFlags == []) else { continue }
            if candidateId == "holdShortcut" {
                // combine the candidate's (new) hold modifiers with a local shortcut, which is stored raw
                if !isTrigger(atShortcut.id) {
                    combos.append((atShortcut.id, Shortcut(code: atShortcut.shortcut.keyCode, modifierFlags: [candidateShortcut.modifierFlags, atShortcut.shortcut.modifierFlags], characters: nil, charactersIgnoringModifiers: nil)))
                // nextWindowShortcut is stored COMBINED with the CURRENT (old) hold, so strip the old hold
                // before applying the candidate's new hold — otherwise changing the hold (e.g. ⌘→⌥) leaks the
                // old modifier (⌥⌘⇥ instead of ⌥⇥) and a real conflict is missed.
                } else {
                    let oldHoldModifiers = ControlsTab.shortcuts["holdShortcut"]?.shortcut.modifierFlags ?? []
                    combos.append((atShortcut.id, Shortcut(code: atShortcut.shortcut.keyCode, modifierFlags: [candidateShortcut.modifierFlags, atShortcut.shortcut.modifierFlags.subtracting(oldHoldModifiers)], characters: nil, charactersIgnoringModifiers: nil)))
                }
            // the press and every local shortcut combine with the hold
            } else if atShortcut.id == "holdShortcut" {
                combos.append((candidateId, Shortcut(code: candidateShortcut.keyCode, modifierFlags: [candidateShortcut.modifierFlags, atShortcut.shortcut.modifierFlags], characters: nil, charactersIgnoringModifiers: nil)))
            }
        }
        return combos
    }

    /// Whether `existingId`'s chords are already represented in `newCombinationsFromCandidate`,
    /// so it must be left out of the "old" combos. When the candidate is the hold or the press:
    /// the `nextWindowShortcut` always (its chord is what's being recomputed), but the
    /// `holdShortcut` only when the candidate replaces it. A press edit keeps its hold, and that
    /// hold still combines with the local shortcuts (arrows, statics), so press=→ conflicts under
    /// its own hold (`testIsShortcutAcceptable_pressConflictsWithLocalShortcutsUnderItsOwnHold`).
    static func isRecomputedInNewCombinations(_ candidateId: String, _ existingId: String) -> Bool {
        guard isTrigger(candidateId) && isTrigger(existingId) else { return false }
        return existingId == "nextWindowShortcut" || candidateId == "holdShortcut"
    }

    static func oldCombinationsExcludingTargetOfCandidate(_ candidateId: String) -> [(String, Shortcut)] {
        combinations { isRecomputedInNewCombinations(candidateId, $0) }
    }

    /// Every chord the saved configuration produces today, with no candidate edit applied. Used to
    /// tell a collision the edit introduces from one that was already there.
    static func currentCombinations() -> [(String, Shortcut)] {
        combinations { _ in false }
    }

    /// hold × non-hold chords over the shortcut registry, skipping the ids `isExcluded` rejects.
    private static func combinations(_ isExcluded: (String) -> Bool) -> [(String, Shortcut)] {
        var holds = [ATShortcut]()
        var nonHolds = [ATShortcut]()
        for atShortcut in ControlsTab.shortcuts.values {
            guard !isExcluded(atShortcut.id)
                      && !(atShortcut.shortcut.keyCode == .none && atShortcut.shortcut.modifierFlags == []) else { continue }
            if atShortcut.id == "holdShortcut" {
                holds.append(atShortcut)
            } else {
                nonHolds.append(atShortcut)
            }
        }
        var combos = [(String, Shortcut)]()
        for hold in holds {
            for nonHold in nonHolds {
                combos.append((nonHold.id, Shortcut(code: nonHold.shortcut.keyCode, modifierFlags: [hold.shortcut.modifierFlags, nonHold.shortcut.modifierFlags], characters: nil, charactersIgnoringModifiers: nil)))
            }
        }
        return combos
    }

    static func isReservedByMacos(_ newCombinationsFromCandidate: [(String, Shortcut)] ) -> String? {
        for r in reservedByMacos {
            for c in newCombinationsFromCandidate {
                if c.1.carbonKeyCode == r.carbonKeyCode && c.1.carbonModifierFlags == r.carbonModifierFlags {
                    return c.0
                }
            }
        }
        return nil
    }

    static func isAlreadyUsedByAnotherShortcut(_ newCombos: [(String, Shortcut)], _ oldCombos: [(String, Shortcut)], _ currentCombos: [(String, Shortcut)]) -> String? {
        for newCombo in newCombos {
            for oldCombo in oldCombos where newCombo.0 != oldCombo.0 {
                guard chordsCollide(newCombo.1, oldCombo.1) else { continue }
                // The 2 already collided before the edit, so the edit doesn't introduce that collision.
                // Reporting it blocks an unrelated change, naming a shortcut the user isn't editing and
                // can only "fix" by sacrificing it (#5455). A saved configuration is never re-validated,
                // so one written before a validation hole was plugged still carries such a pair.
                guard !currentCombos.contains(where: { $0.0 == newCombo.0 && chordsCollide($0.1, oldCombo.1) }) else { continue }
                return oldCombo.0
            }
        }
        return nil
    }

    /// Only a hold candidate has more than one new chord. A pair that already collided is skipped, as in
    /// `isAlreadyUsedByAnotherShortcut`. Sorting by id keeps the pick independent of dictionary order.
    static func collisionAmongNewCombinations(_ newCombos: [(String, Shortcut)], _ currentCombos: [(String, Shortcut)]) -> String? {
        let sorted = newCombos.sorted { $0.0 < $1.0 }
        for (i, a) in sorted.enumerated() {
            for b in sorted[(i + 1)...] where a.0 != b.0 && chordsCollide(a.1, b.1) {
                guard !currentCombos.contains(where: { c in c.0 == a.0 && currentCombos.contains { $0.0 == b.0 && chordsCollide(c.1, $0.1) } }) else { continue }
                return [a.0, b.0].min { unassignOrder($0) < unassignOrder($1) }
            }
        }
        return nil
    }

    private static func unassignOrder(_ id: String) -> (Int, String) {
        (arrowKeyIds.contains(id) ? 2 : id == "nextWindowShortcut" ? 1 : 0, id)
    }

    /// 2 chords can't coexist when they are the same key+modifiers, or when both are modifiers-only
    /// and one's modifiers contain the other's (e.g. S1: ⌥+⇧, S2: ⌘⌥+⇧, where pressing ⇧ while
    /// holding ⌘⌥ satisfies both).
    static func chordsCollide(_ a: Shortcut, _ b: Shortcut) -> Bool {
        (a.keyCode == b.keyCode && a.modifierFlags == b.modifierFlags)
            || (a.keyCode == .none && b.keyCode == .none && (a.modifierFlags.isSuperset(of: b.modifierFlags) || b.modifierFlags.isSuperset(of: a.modifierFlags)))
    }
}

enum ShortcutAcceptance: Equatable {
    case accepted
    case modifiersOnlyButContainsKeycode
    case conflictWithExistingShortcut(shortcutAlreadyAssigned: String)
    case reservedByMacos(shortcutUsingEscape: String)
}
