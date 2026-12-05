import Cocoa

/// Pure decoding of WindowServer connection-notification ids. The id→meaning map was established empirically
/// on macOS 26 (registering a wide id range, then driving window lifecycle/focus/space changes) — see
/// `WsEventRoutingSpecs.md`. Holds no state; `WindowServerEvents.route` turns each into a reducer input.
enum WsEventRouting {
    /// The WindowServer notifications AltTab acts on (raw ids confirmed live).
    enum Notification: UInt32, CaseIterable {
        case windowCreated = 811
        case windowDestroyed = 804
        case windowMoved = 806
        case windowResized = 807
        case windowOrderedIn = 815
        case windowOrderedOut = 816
        case windowFocused = 808
        case windowAddedToSpace = 1325
        case windowRemovedFromSpace = 1326
        case spaceCurrentChanged = 1329
        case activeSpaceChanged = 1401
    }

    static func notification(_ raw: UInt32) -> Notification? {
        Notification(rawValue: raw)
    }
}

/// Ordered ingress buffer for the WindowServer notify proc. Move/resize reports only say "read the latest
/// geometry". A batch retains whether any report was a resize, which bypasses move-discovery backoff.
/// Focus, order, lifecycle and Space events split segments and are never coalesced or reordered.
struct WsEventIngress {
    struct Event: Equatable {
        let notification: WsEventRouting.Notification
        let w0: UInt32
        let space: UInt64
        let widInSpace: UInt32
        let at: TimeInterval
    }

    struct Drain {
        let events: [Event]
        let coalescedGeometryEvents: Int
    }

    private struct GeometryKey: Hashable {
        let segment: UInt64
        let wid: UInt32
    }

    private var events = [Event]()
    private var geometryIndexes = [GeometryKey: Int]()
    private var segment: UInt64 = 0
    private var coalescedGeometryEvents = 0

    mutating func append(_ event: Event) {
        guard event.notification == .windowMoved || event.notification == .windowResized else {
            events.append(event)
            segment &+= 1
            return
        }
        let key = GeometryKey(segment: segment, wid: event.w0)
        if let index = geometryIndexes[key] {
            let resized = events[index].notification == .windowResized || event.notification == .windowResized
            events[index] = Event(notification: resized ? .windowResized : .windowMoved, w0: event.w0,
                space: event.space, widInSpace: event.widInSpace, at: event.at)
            coalescedGeometryEvents += 1
        } else {
            geometryIndexes[key] = events.count
            events.append(event)
        }
    }

    mutating func drain() -> Drain {
        let result = Drain(events: events, coalescedGeometryEvents: coalescedGeometryEvents)
        self = WsEventIngress()
        return result
    }
}
