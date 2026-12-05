import Cocoa
import Carbon.HIToolbox.Events

class CursorEvents {
    private static var eventTap: CFMachPort!
    private static var shouldBeEnabled = false
    private static var mouseDownTarget: AnyObject?
    /// true once the tap has observed a leftMouseDown since the switcher showed (reset per gesture and on
    /// each show). A drag from another app started before the switcher showed, so its down was never seen —
    /// that is how `handleLeftMouseUp` recognizes that drag's up and yields it.
    private static var sawLeftMouseDown = false
    private static var deadZoneInitialPosition: CGPoint?
    private static var isAllowedToMouseHover = true

    static func toggle(_ enabled: Bool) {
        guard enabled != shouldBeEnabled else { return }
        shouldBeEnabled = enabled
        if !enabled {
            deadZoneInitialPosition = nil
        } else {
            sawLeftMouseDown = false
        }
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: enabled)
        }
    }

    static func reEnableTapIfNeeded() {
        // nil until `observe()` created the tap; a wake while the startup-failure alert is up still lands here.
        if CGEvent.reEnableTapIfNeeded(eventTap, wanted: shouldBeEnabled) {
            Logger.warning { "mouse tap re-enabled" }
        }
    }

    static func observe() {
        let eventMask = [CGEventType.leftMouseDown, CGEventType.leftMouseUp, CGEventType.rightMouseDown, CGEventType.rightMouseUp, CGEventType.otherMouseDown, CGEventType.otherMouseUp, CGEventType.mouseMoved].reduce(CGEventMask(0), { $0 | (1 << $1.rawValue) })
        eventTap = CGEvent.createRequiredTap(control: "mouse",
            tap: .cgSessionEventTap,
            options: .defaultTap,
            eventsOfInterest: eventMask,
            callback: handleEvent,
            // Main thread: the callback reads AppKit/UI state and runs click actions. It must stay fast: an
            // active tap that stalls freezes global mouse input and gets tapDisabledByTimeout.
            runLoop: CFRunLoopGetMain())
        // `createRequiredTap` returns the tap enabled; it stays off until a show calls `toggle(true)`.
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: false) }
    }

    /// The tap stays on after the session ends, until the panel has ordered out (`App.finishHideUi`). Clicks
    /// in that gap belong to whatever is under them, so buttons pass through, except the up of a left click
    /// whose down was swallowed: the pair is swallowed whole, and the invisible tile under it acts on nothing.
    private static let handleEvent: CGEventTapCallBack = { _, type, cgEvent, _ in
        let sessionEnded = !SwitcherSession.isActive
        switch type {
            case .leftMouseDown: return sessionEnded ? Unmanaged.passUnretained(cgEvent) : handleLeftMouseDown(cgEvent)
            case .leftMouseUp: return handleLeftMouseUp(cgEvent)
            case .rightMouseDown: return sessionEnded ? Unmanaged.passUnretained(cgEvent) : handleRightMouseDown(cgEvent)
            case .rightMouseUp: return sessionEnded ? Unmanaged.passUnretained(cgEvent) : handleRightMouseUp(cgEvent)
            case .otherMouseDown: return sessionEnded ? Unmanaged.passUnretained(cgEvent) : handleOtherMouseDown(cgEvent)
            case .otherMouseUp: return sessionEnded ? Unmanaged.passUnretained(cgEvent) : handleOtherMouseUp(cgEvent)
            case .mouseMoved: return handleMouseMoved(cgEvent)
            case .tapDisabledByUserInput, .tapDisabledByTimeout:
                if shouldBeEnabled { CGEvent.tapEnable(tap: eventTap!, enable: true) }
                return Unmanaged.passUnretained(cgEvent)
            default: return Unmanaged.passUnretained(cgEvent)
        }
    }

    private static func handleLeftMouseDown(_ cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        sawLeftMouseDown = true
        if ContextMenuEvents.isMenuOpen { return Unmanaged.passUnretained(cgEvent) }
        guard isPointerInsideUi() else { return nil }
        mouseDownTarget = (findButtonUnderPointer() ?? findTileViewUnderPointer()) as AnyObject?
        return nil
    }

    private static func handleLeftMouseUp(_ cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        let sawDown = sawLeftMouseDown
        sawLeftMouseDown = false
        // #5350: swallowing a foreign drag's up leaves the file stuck on the cursor.
        if !sawDown {
            return Unmanaged.passUnretained(cgEvent)
        }
        guard SwitcherSession.isActive else {
            mouseDownTarget = nil
            return nil
        }
        if ContextMenuEvents.isMenuOpen { return Unmanaged.passUnretained(cgEvent) }
        guard isPointerInsideUi() else {
            if mouseDownTarget == nil { App.hideUi() }
            mouseDownTarget = nil
            return nil
        }
        let downTarget = mouseDownTarget
        mouseDownTarget = nil
        if let button = findButtonUnderPointer(), button === downTarget {
            button.onClick()
            return nil
        }
        if let target = findTileViewUnderPointer(), target === downTarget {
            target.mouseUpCallback()
            return nil
        }
        return nil
    }

    private static func handleRightMouseDown(_ cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        if ContextMenuEvents.isMenuOpen || isPointerInsideUi() { return Unmanaged.passUnretained(cgEvent) }
        return nil
    }

    private static func handleRightMouseUp(_ cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        if ContextMenuEvents.isMenuOpen || isPointerInsideUi() { return Unmanaged.passUnretained(cgEvent) }
        return nil
    }

    /// must stay symmetric with `handleOtherMouseUp`: we always swallow the up (it's our close-window click),
    /// so letting the down through would leave WindowServer thinking the button is still held
    private static func handleOtherMouseDown(_ cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        if ContextMenuEvents.isMenuOpen { return Unmanaged.passUnretained(cgEvent) }
        return nil
    }

    private static func handleOtherMouseUp(_ cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        if ContextMenuEvents.isMenuOpen { return Unmanaged.passUnretained(cgEvent) }
        if isPointerInsideUi(),
           cgEvent.getIntegerValueField(.mouseEventButtonNumber) == 2,
           let target = findTileViewUnderPointer(),
           let window = target.window_, !window.isWindowlessApp {
            window.close()
        }
        return nil
    }

    private static func handleMouseMoved(_ cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        if isAllowedToReactToPointerMovement(cgEvent.location) {
            TilesView.thumbnailOverView.updateHover()
        }
        return Unmanaged.passUnretained(cgEvent)
    }

    static func resetDeadzone() {
        deadZoneInitialPosition = nil
        isAllowedToMouseHover = false
    }

    private static func isAllowedToReactToPointerMovement(_ location: CGPoint) -> Bool {
        updateDeadzoneSituation(location)
        return isAllowedToMouseHover
    }

    private static func pointerLocationInWindow() -> NSPoint {
        TilesPanel.shared.mouseLocationOutsideOfEventStream
    }

    private static func isPointerInsideUi() -> Bool {
        TilesPanel.shared.contentLayoutRect.contains(pointerLocationInWindow())
    }

    private static func pointerInOverlay() -> (TileOverView, NSPoint) {
        let overlay = TilesView.thumbnailOverView
        return (overlay, overlay.convert(pointerLocationInWindow(), from: nil))
    }

    private static func findButtonUnderPointer() -> TrafficLightButton? {
        let (overlay, point) = pointerInOverlay()
        return overlay.findButton(point)
    }

    private static func findTileViewUnderPointer() -> TileView? {
        let (overlay, point) = pointerInOverlay()
        return overlay.findTarget(point)
    }

    /// After a keyboard cycle (`resetDeadzone`), hover stays off until the pointer travels 25pt, so an
    /// accidental nudge doesn't override the keyboard selection.
    private static func updateDeadzoneSituation(_ location: CGPoint) {
        guard let deadZoneInitialPosition else {
            deadZoneInitialPosition = location
            isAllowedToMouseHover = false
            return
        }
        let deltaX = location.x - deadZoneInitialPosition.x
        let deltaY = location.y - deadZoneInitialPosition.y
        if hypot(deltaX, deltaY) > 25 { isAllowedToMouseHover = true }
    }
}
