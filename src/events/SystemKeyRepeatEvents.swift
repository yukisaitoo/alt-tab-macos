import Cocoa

/// Drops the cached key-repeat rate and delay when the user changes them (System Settings > Keyboard, or
/// `defaults write -g`), so `KeyRepeatTimer`'s next arm reads the new values. KVO on `UserDefaults.standard` reports
/// writes another process makes to the global domain: probed on macOS 27.2 with a throwaway `-g` key, it fired on
/// each `defaults write -g` that changed the value and on `defaults delete -g`.
class SystemKeyRepeatEvents {
    private static let observer = Observer()

    static func observe() {
        ["KeyRepeat", "InitialKeyRepeat"].forEach { UserDefaults.standard.addObserver(observer, forKeyPath: $0, options: [], context: nil) }
    }

    private class Observer: NSObject {
        override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
            guard let keyPath else { return }
            Logger.debug { keyPath }
            CachedUserDefaults.removeFromCache(keyPath)
        }
    }
}
