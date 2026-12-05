import Cocoa

extension CGWindowID {
    /// A synchronous WindowServer round trip.
    func title() -> String? {
        var value: AnyObject?
        CGSCopyWindowProperty(CGS_CONNECTION, self, "kCGSWindowTitle" as CFString, &value)
        return value as? String
    }
}
