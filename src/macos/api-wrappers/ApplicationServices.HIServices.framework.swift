/// for some reason, this attribute is missing from ApplicationServices.HIServices.AXUIElement
/// returns the CGWindowID of the provided AXUIElement
/// * macOS 10.10+
@_silgen_name("_AXUIElementGetWindow") @discardableResult
func _AXUIElementGetWindow(_ axUiElement: AXUIElement, _ wid: UnsafeMutablePointer<CGWindowID>) -> AXError

/// returns an AXUIElement given a Data object. Data object should hold, in host byte order:
/// - pid (4 bytes)
/// - 0 (4 bytes)
/// - 0x636f636f "coco" (4 bytes)
/// - AXUIElementID (8 bytes)
@_silgen_name("_AXUIElementCreateWithRemoteToken") @discardableResult
func _AXUIElementCreateWithRemoteToken(_ data: CFData) -> Unmanaged<AXUIElement>?

/// for some reason, these constants are missing from ApplicationServices.HIServices.AXAttributeConstants
let kAXFullscreenAttribute = "AXFullScreen"
let kAXStatusLabelAttribute = "AXStatusLabel"

/// for some reason, these notifications are missing from ApplicationServices.HIServices.AXNotificationConstants
enum MissionControlState: String, CaseIterable {
    case showAllWindows = "AXExposeShowAllWindows"
    case showFrontWindows = "AXExposeShowFrontWindows"
    case showDesktop = "AXExposeShowDesktop"
    case inactive = "AXExposeExit"
}

/// this function from ApplicationServices.HIServices.Processes has been deprecated and removed, with no replacement
/// returns info about a given psn
/// * removed from the SDK headers in 10.9; still exported by the system, and called on every supported macOS (12.0+)
@_silgen_name("GetProcessInformation") @discardableResult
func GetProcessInformation(_ psn: UnsafeMutablePointer<ProcessSerialNumber>, _ info: UnsafeMutablePointer<ProcessInfoRec>) -> OSErr

/// this function from ApplicationServices.HIServices.Processes has been deprecated and removed, with no replacement
/// returns the psn for a given pid
/// * removed from the SDK headers in 10.9; still exported by the system, and called on every supported macOS (12.0+)
@_silgen_name("GetProcessForPID") @discardableResult
func GetProcessForPID(_ pid: pid_t, _ psn: UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus


