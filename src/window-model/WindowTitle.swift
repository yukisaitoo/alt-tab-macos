import Foundation

/// Flattens multi-line window titles to one line where the model records them. See WindowTitleSpecs.md.
enum WindowTitle {
    /// Every scalar AppKit lays out as the start of a new line: LF, VT, FF, CR, NEL (U+0085), and the
    /// Unicode line/paragraph separators (U+2028/U+2029). `CharacterSet.newlines` is the same set, but a
    /// scalar-by-scalar `contains` on it is a bridged call per character, on a path that runs for every
    /// title of every window on every AX update.
    private static func isLineBreak(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
            case 0x0A...0x0D, 0x85, 0x2028, 0x2029: return true
            default: return false
        }
    }

    private static func isHorizontalSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar == " " || scalar == "\t"
    }

    /// Returns the argument untouched when there is nothing to flatten, which is every title of every
    /// ordinary app.
    static func singleLine(_ raw: String) -> String {
        guard raw.unicodeScalars.contains(where: isLineBreak) else { return raw }
        var out = String.UnicodeScalarView()
        out.reserveCapacity(raw.unicodeScalars.count)
        var pendingSeparator = false
        for scalar in raw.unicodeScalars {
            if isLineBreak(scalar) {
                while let last = out.last, isHorizontalSpace(last) { out.removeLast() }
                pendingSeparator = true
                continue
            }
            if pendingSeparator {
                if isHorizontalSpace(scalar) { continue }
                if !out.isEmpty { out.append(" ") }
                pendingSeparator = false
            }
            out.append(scalar)
        }
        return String(out)
    }
}
