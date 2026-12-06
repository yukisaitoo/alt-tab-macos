import Cocoa

class NoAnimationDelegate: NSObject, CALayerDelegate {
    static let shared = NoAnimationDelegate()
    func action(for layer: CALayer, forKey event: String) -> (any CAAction)? { NSNull() }
}

func noAnimation<T: CALayer>(_ make: () -> T) -> T {
    let layer = make()
    layer.delegate = NoAnimationDelegate.shared
    return layer
}

func caTransaction(_ body: () -> Void) {
    CATransaction.begin()
    defer { CATransaction.commit() }
    CATransaction.setDisableActions(true)
    body()
}

extension NSAppearance {
    /// Whether this appearance is a dark one.
    var isDarkMode: Bool {
        bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}

extension CALayer {
    func applyShadow(_ shadow: NSShadow?) {
        guard let shadow else { shadowOpacity = 0; return }
        shadowColor = shadow.shadowColor?.cgColor
        shadowOffset = shadow.shadowOffset
        shadowRadius = shadow.shadowBlurRadius
        shadowOpacity = 1.0
    }
}

extension NSView {
    func fit() {
        addOrUpdateConstraint(widthAnchor, fittingSize.width)
        addOrUpdateConstraint(heightAnchor, fittingSize.height)
    }

    func fit(_ width: CGFloat, _ height: CGFloat) {
        addOrUpdateConstraint(widthAnchor, width)
        addOrUpdateConstraint(heightAnchor, height)
    }

    func addOrUpdateConstraint(_ anchor: NSLayoutDimension, _ constant: CGFloat) {
        if let constraint = (constraints.first { $0.firstAnchor == anchor && $0.secondAnchor == nil }) {
            constraint.constant = constant
        } else {
            anchor.constraint(equalToConstant: constant).isActive = true
        }
    }

    func addSubviews(_ views: [NSView]) {
        subviews = subviews + views
    }

    /// Run `block` with this view's appearance installed as the current one. `NSColor.cgColor`
    /// resolves a dynamic color against `NSAppearance.current`, which is NOT the view being drawn
    /// unless AppKit is inside that view's own `draw` / `updateLayer`. Any layer color assigned
    /// outside that window (from an update method, a notification handler, a timer) picks the wrong
    /// appearance and stops following dark mode.
    func withDrawingAppearance(_ block: () -> Void) {
        effectiveAppearance.performAsCurrentDrawingAppearance(block)
    }
}

extension Collection {
    subscript(safe index: Index) -> Element? {
        return indices.contains(index) ? self[index] : nil
    }
}

/// Skips the setter when the value is unchanged. Through a key path, not `inout`: an AppKit property such as
/// `isHidden` or `frame` is computed, and passing one `inout` always writes it back.
func assignIfDifferent<O: AnyObject, T: Equatable>(_ object: O, _ keyPath: ReferenceWritableKeyPath<O, T>, _ value: T) {
    if object[keyPath: keyPath] != value {
        object[keyPath: keyPath] = value
    }
}

extension DispatchQoS {
    func toQualityOfService() -> QualityOfService {
        switch self {
            case .userInteractive: return .userInteractive
            case .userInitiated: return .userInitiated
            case .utility: return .utility
            case .background: return .background
            default: return .default
        }
    }
}

extension NSImage {
    /// A template image of the SF Symbol, with `margin` of transparent room on every side.
    ///
    /// Tint at the call site via `NSImageView.contentTintColor` or by drawing into a tinted
    /// container. The image is rasterised at `pointSize`; for crisp Retina output, pass the
    /// displayed point size — AppKit handles @2x via the backing scale.
    static func fromSymbol(_ symbol: Symbols, pointSize: CGFloat, margin: CGFloat = 0) -> NSImage {
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        guard let glyph = NSImage(systemSymbolName: symbol.rawValue, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else { return NSImage() }
        let size = NSSize(width: ceil(glyph.size.width + 2 * margin), height: ceil(glyph.size.height + 2 * margin))
        let image = NSImage(size: size, flipped: false) { rect in
            glyph.draw(in: NSRect(x: (rect.width - glyph.size.width) / 2, y: (rect.height - glyph.size.height) / 2,
                width: glyph.size.width, height: glyph.size.height))
            return true
        }
        image.isTemplate = true
        return image
    }
}

extension CGImage {
    func size() -> NSSize {
        return NSSize(width: width, height: height)
    }
}

extension CVPixelBuffer {
    func size() -> NSSize {
        NSSize(
            width: CVPixelBufferGetWidth(self),
            height: CVPixelBufferGetHeight(self)
        )
    }
}

extension String {
    init(_ fourCharCode: FourCharCode) { // or `OSType`, or `UInt32`
        self = NSFileTypeForHFSTypeCode(fourCharCode).trimmingCharacters(in: CharacterSet(charactersIn: "'"))
    }
}

extension NSPanel {
    /// The chrome AltTab's two floating panels (the switcher and the per-app window panel) share.
    /// `.canJoinAllSpaces` matters because triggering AltTab before or during a Space transition
    /// otherwise only brings the panel over once the transition ends. Keeping these panels out of AltTab's
    /// own window list does not rest on the `.unknown` accessibility subrole alone: discovery skips the
    /// switcher panel by wid (`TilesPanel.windowIdSnapshot`), and attention skips untitled own surfaces
    /// (`Windows.isOwnUntitledSurface`).
    func applyFloatingPanelChrome() {
        isFloatingPanel = true
        animationBehavior = .none
        hidesOnDeactivate = false
        titleVisibility = .hidden
        backgroundColor = .clear
        collectionBehavior = .canJoinAllSpaces
        setAccessibilitySubrole(.unknown)
    }
}

extension NotificationCenter {
    /// Drop a stored observer token. Nilling the token matters as much as the removal: the
    /// re-subscribe guards elsewhere read `observer == nil` to decide whether to observe again.
    func removeObserver(_ observer: inout NSObjectProtocol?) {
        guard let token = observer else { return }
        removeObserver(token)
        observer = nil
    }
}

extension NSWindow {
    /// The chrome every secondary window shares: a title that only shows in the Window menu and in
    /// Mission Control, and a window that survives both being closed and the app deactivating.
    /// `hiddenTitlebar` is what makes the content extend under the traffic lights; the Debug window
    /// keeps a real titlebar because it is resizable.
    func applySecondaryWindowChrome(_ title: String, hiddenTitlebar: Bool = true) {
        self.title = title
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        if hiddenTitlebar {
            titleVisibility = .hidden
            titlebarAppearsTransparent = true
        }
    }

    func hideAppIfLastWindowIsClosed() {
        if (!NSApp.windows.contains { $0.isVisible && $0.className != "NSStatusBarWindow" && $0.windowNumber != windowNumber }) {
            App.shared.hide(nil)
        }
    }

    /// Safe replacement for `setFrameAutosaveName`: that call doesn't just register a name, it
    /// immediately applies the frame persisted under "NSWindow Frame <name>". A corrupt persisted
    /// frame makes that apply throw and aborts the app (seen in the field). Drop the bad
    /// value first so AppKit never sees it. Returns whether a valid saved frame is present.
    @discardableResult
    func setFrameAutosaveNameSafely(_ name: NSWindow.FrameAutosaveName) -> Bool {
        let key = "NSWindow Frame \(name)"
        let saved = UserDefaults.standard.string(forKey: key)
        let valid = saved.map { Self.isValidPersistedFrame($0) } ?? false
        if saved != nil && !valid {
            Logger.debug { "Dropping corrupt persisted frame for \(key): \(saved)" }
            UserDefaults.standard.removeObject(forKey: key)
        }
        setFrameAutosaveName(name)
        return valid
    }
}

extension CaseIterable where Self: Equatable {
    var index: Int {
        return Self.allCases.distance(from: Self.allCases.startIndex, to: Self.allCases.firstIndex(of: self)!)
    }
    var indexAsString: String {
        return String(describing: self.index)
    }
}

class ModifierFlags {
    static var current: NSEvent.ModifierFlags {
        return NSEvent.modifierFlags
    }
}

extension NSRunningApplication {
    func debugId() -> String { "(pid:\(processIdentifier) \(bundleIdentifier ?? bundleURL?.absoluteString ?? executableURL?.absoluteString ?? localizedName))" }
}

/// this changes the behavior of interpolating optional values (e.g. "\(optionalValue)")
/// default is to return a compiler warning "string interpolation produces a debug description for an optional value; did you mean to make this explicit?"
/// instead, we either print the value, or print "nil"
extension String.StringInterpolation {
    mutating func appendInterpolation<T>(_ value: T?) {
        if let value {
            appendInterpolation(value)
        } else {
            appendLiteral("nil")
        }
    }
}

extension CGEvent {
    static func createInputTap(tap: CGEventTapLocation, options: CGEventTapOptions,
                               eventsOfInterest: CGEventMask, callback: @escaping CGEventTapCallBack) -> CFMachPort? {
        return CGEvent.tapCreate(tap: tap, place: .headInsertEventTap, options: options,
            eventsOfInterest: eventsOfInterest, callback: callback, userInfo: nil)
    }

    /// A refused tap stops startup (`StartupRecovery`).
    static func createRequiredTap(control: String, tap: CGEventTapLocation, options: CGEventTapOptions, eventsOfInterest: CGEventMask,
                                   callback: @escaping CGEventTapCallBack, runLoop: CFRunLoop?) -> CFMachPort? {
        guard let port = createInputTap(tap: tap, options: options,
            eventsOfInterest: eventsOfInterest, callback: callback) else {
            StartupRecovery.failed(control)
            return nil
        }
        CFRunLoopAddSource(runLoop, CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        return port
    }

    /// macOS disables taps on sleep and on a callback timeout. Put one back in the stream if we
    /// still want it on. Returns whether it re-enabled, so each caller logs its own wording.
    static func reEnableTapIfNeeded(_ port: CFMachPort?, wanted: Bool) -> Bool {
        guard let port, wanted, CFMachPortIsValid(port), !CGEvent.tapIsEnabled(tap: port) else { return false }
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }
}
