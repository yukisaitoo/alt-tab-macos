import Foundation

/// How many tiles `TilesView.recycledViews` must hold. A tile bakes part of the switcher's appearance in when it
/// is built (the title's one-line height, measured in `Appearance.font`); later shows refresh its content and
/// frames, and only `TilesView.reset()` reapplies the rest. `Appearance` holds placeholder values (a 3pt red font)
/// until launch applies the real ones right before building the switcher UI. Windows start arriving earlier:
/// the WindowServer tap is installed ahead of the permission gate, which resumes launch asynchronously. So
/// no tile is built before the UI, and the UI's first pool covers every window already known.
enum TilePool {
    static let minimumSize = 20

    static func tilesToAdd(poolSize: Int, windowCount: Int, uiIsBuilt: Bool) -> Int {
        guard uiIsBuilt else { return 0 }
        return max(0, max(minimumSize, windowCount) - poolSize)
    }
}
